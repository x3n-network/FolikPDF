import XCTest
import PDFKit
@testable import Folik

@MainActor
final class ExternalCopyTests: XCTestCase {
    // Optional blank PDFs staged alongside PublicFormRoundTripTests. No network or submissions.
    func testExternalExports() async throws {
        let root = URL.cachesDirectory.appendingPathComponent("FolikPublicForms")
        let names = ["fw9", "f1040", "cms1490s-english", "jobs", "county", "lease", "scan"]
        try XCTSkipUnless(names.allSatisfy { FileManager.default.fileExists(atPath: root.appendingPathComponent($0 + ".pdf").path) }, "Stage external export fixtures")
        for name in names {
            let original = root.appendingPathComponent(name + ".pdf")
            let data = try Data(contentsOf: original)
            let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
            try data.write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            let count = try XCTUnwrap(PDFDocument(data: data)?.pageCount)
            let session = DocumentSession(item: LibraryDocument(url: url, pageCount: count, fileSize: Int64(data.count), modifiedAt: Date()))
            let doc = try XCTUnwrap(session.document)
            let index: Int
            let bounds: CGRect
            let answer = "Robin"
            if let field = session.formFields.first(where: { $0.kind == .text && $0.isEditable && !$0.isFilled && !$0.annotation.isPasswordField && $0.annotation.bounds.width > 110 && ($0.annotation.maximumLength == 0 || $0.annotation.maximumLength >= answer.count) }) {
                index = field.pageIndex
                bounds = field.annotation.bounds
                XCTAssertTrue(session.setFillFieldValue(fieldID: field.id, value: answer), name)
            } else {
                let found = try await FormFieldSuggestionEngine.suggestions(in: data)
                let field = try XCTUnwrap(found.first { $0.kind == .text && $0.bounds.width > 100 }, name)
                index = field.pageIndex
                bounds = field.bounds
                XCTAssertTrue(session.applyTapFill(found, answers: [field.id: .text(answer)], source: doc), name)
            }
            print("PROBE", name, doc.pageCount, session.formFields.count, index + 1, bounds, doc.page(at: index)!.bounds(for: .cropBox))
            for mode in [DocumentExportMode.editable, .flattened, .borderless] {
                let output = try await session.prepareShare(mode: mode, options: .init(name: name + "-" + mode.rawValue))
                defer { DocumentExporter.removeExport(at: output) }
                let bytes = try Data(contentsOf: output)
                try bytes.write(to: root.appendingPathComponent(output.lastPathComponent))
                let reopened = try XCTUnwrap(PDFDocument(data: bytes))
                XCTAssertEqual(reopened.pageCount, doc.pageCount, name)
                let page = try XCTUnwrap(reopened.page(at: index))
                if mode == .editable {
                    XCTAssertTrue(page.annotations.contains { $0.widgetStringValue == answer || $0.contents == answer }, name)
                } else {
                    XCTAssertTrue(page.annotations.isEmpty, name)
                    XCTAssertTrue(page.string?.contains(answer) == true, name + mode.rawValue)
                }
            }
            let single = try await session.prepareShare(mode: .borderless, options: .init(name: name + "-single", range: String(index + 1)))
            defer { DocumentExporter.removeExport(at: single) }
            let subset = try XCTUnwrap(PDFDocument(url: single))
            XCTAssertEqual(subset.pageCount, 1)
            XCTAssertTrue(subset.string?.contains(answer) == true, name)
            XCTAssertEqual(try Data(contentsOf: original), data)
        }
    }
}
