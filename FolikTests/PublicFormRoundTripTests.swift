import XCTest
import UIKit
import PDFKit
@testable import Folik

// Optional offline QA. Stage public blank forms in the test host's Caches/FolikPublicForms.
// Work on disposable copies; never modify the source or submit a form.
@MainActor
final class PublicFormRoundTripTests: XCTestCase {
    private func input(_ file: String) throws -> Data {
        let url = URL.cachesDirectory.appendingPathComponent("FolikPublicForms/\(file).pdf")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path), "Missing optional QA fixture: \(file)")
        return try Data(contentsOf: url)
    }

    private func check(_ file: String, pages: Int) async throws {
        let original = try input(file)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        try original.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let session = DocumentSession(item: LibraryDocument(url: url, pageCount: pages, fileSize: Int64(original.count), modifiedAt: Date()))
        XCTAssertEqual(session.document?.pageCount, pages)
        print("Public form: \(file), widgets: \(session.formFields.count), locked: \(session.isLocked), encrypted: \(session.document?.isEncrypted == true), notice: \(session.formCompatibilityNotice ?? "none")")
        if session.document?.isEncrypted == true || session.isLocked || !session.canFillForms {
            XCTAssertEqual(try Data(contentsOf: url), original)
            return
        }
        let field = try XCTUnwrap(session.formFields.first { $0.kind == .text && $0.isEditable && !$0.annotation.isPasswordField && !$0.isFilled })
        XCTAssertTrue(session.setFillFieldValue(fieldID: field.id, value: "7"))
        if session.canFormatFillField(field) {
            XCTAssertTrue(session.formatFillField(field.id, points: 10, fixed: true))
        }
        let saved = await session.saveForSharing()
        XCTAssertTrue(saved)
        let reopened = DocumentSession(item: session.item)
        XCTAssertEqual(reopened.pageCount, pages)
        let match = try XCTUnwrap(reopened.formFields.first { $0.logicalID == field.logicalID && $0.value == "7" })
        if session.canFormatFillField(field) { XCTAssertEqual(match.annotation.font?.pointSize, 10) }
        XCTAssertEqual(try input(file), original)
        let copy = XCTAttachment(data: try Data(contentsOf: url), uniformTypeIdentifier: "com.adobe.pdf")
        copy.name = file + "-filled.pdf"; copy.lifetime = .keepAlways; add(copy)
    }

    func testRealSizing() async throws {
        let forms: [(String, Int, [(Int, String, Int, Bool)])] = [
            ("fw9", 6, [(0,"Ada Example",12,true),(1,"Example Design Studio",12,false),(4,"7",10,true)]),
            ("f1040", 2, [(0,"01/01",10,true),(4,"7",12,false),(5,"9",9,true)]),
            ("cms1490s-english",18,[(0,"Ada Example",14,true),(3,"123 Example Avenue",14,false),(5,"NY",12,true),(6,"12345",12,false)])
        ]
        for (file, pages, samples) in forms {
            let data = try input(file)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
            try data.write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            let session = DocumentSession(item: LibraryDocument(url: url, pageCount: pages, fileSize: Int64(data.count), modifiedAt: Date()))
            let fields = session.formFields.filter { $0.annotation.widgetFieldType == .text }
            for (index, text, size, fixed) in samples {
                let field = try XCTUnwrap(fields.dropFirst(index).first)
                XCTAssertTrue(session.setFillFieldValue(fieldID: field.id, value: text))
                XCTAssertTrue(session.formatFillField(field.id, points: size, alignment: text.count < 4 ? .center : .left, fixed: fixed))
            }
            let saved = await session.saveForSharing()
            XCTAssertTrue(saved)
            let reopened = DocumentSession(item: session.item)
            for (index, text, size, fixed) in samples {
                let field = try XCTUnwrap(reopened.formFields.first { $0.logicalID == fields[index].logicalID })
                XCTAssertEqual(field.value, text)
                let actual = try XCTUnwrap(field.annotation.font?.pointSize)
                print("SIZE",file,text,size,actual,field.annotation.bounds)
                if fixed { XCTAssertEqual(actual, CGFloat(size)) }
                else { XCTAssertLessThanOrEqual(actual, CGFloat(size)); XCTAssertGreaterThanOrEqual(actual, 8) }
            }
            let copy = XCTAttachment(data: try Data(contentsOf: url), uniformTypeIdentifier: "com.adobe.pdf")
            copy.name = file + "-size.pdf"; copy.lifetime = .keepAlways; add(copy)
        }
    }

    func testCleanW9() async throws {
        let source = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        let data = try input("fw9")
        try data.write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let session = DocumentSession(item: LibraryDocument(url: source, pageCount: 6, fileSize: Int64(data.count), modifiedAt: Date()))
        let field = try XCTUnwrap(session.formFields.first { $0.kind == .text && $0.isEditable && !$0.annotation.isPasswordField })
        XCTAssertTrue(session.setFillFieldValue(fieldID: field.id, value: "Morgan Sample"))
        let export = try await session.prepareShare(mode: .borderless)
        defer { DocumentExporter.removeExport(at: export) }
        let reopened = try XCTUnwrap(PDFDocument(url: export))
        XCTAssertEqual(reopened.pageCount, 6)
        XCTAssertTrue(reopened.page(at: 0)?.string?.contains("Morgan Sample") == true)
    }

    func testW9() async throws { try await check("fw9", pages: 6) }
    func test1040() async throws { try await check("f1040", pages: 2) }
    func testMedicareClaim() async throws { try await check("cms1490s-english", pages: 18) }
    func testApplication() async throws { try await check("application", pages: 7) }
    func testRasterW9() async throws {
        let data = try input("scan")
        let fields = try await FormFieldSuggestionEngine.suggestions(in: data)
        print("Raster W9: \(fields.count) suggestions")
        XCTAssertFalse(fields.isEmpty)
        XCTAssertTrue(fields.contains { $0.kind == .text })
    }
}
