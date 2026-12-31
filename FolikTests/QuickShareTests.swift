import XCTest
import PDFKit
import UIKit
@testable import Folik

@MainActor
final class QuickShareTests: XCTestCase {
    private func fixture() -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 600)).pdfData { context in
            for text in ["Private first", "Public second"] {
                context.beginPage()
                (text as NSString).draw(at: CGPoint(x: 30, y: 60), withAttributes: [.font: UIFont.systemFont(ofSize: 18)])
            }
        }
    }

    func testPreviewBytesAndCancelledHandoff() throws {
        var data = fixture()
        data.append(Data(repeating: 32, count: 600_000))
        XCTAssertEqual(PDFCompression.targetKilobytes.map { $0 * 1000 }, [100_000, 250_000, 500_000])
        for kb in PDFCompression.targetKilobytes {
            let preview = try PDFCompression.target(data, bytes: kb * 1000)
            XCTAssertLessThan(preview.data.count, data.count)
            XCTAssertThrowsError(try PDFCompression.stageShare(preview, named: "../invalid"))
            let url = try PDFCompression.stageShare(preview, named: "Result.pdf")
            defer { DocumentExporter.removeExport(at: url) }
            XCTAssertEqual(url.lastPathComponent, "Result.pdf")
            XCTAssertEqual(try Data(contentsOf: url), preview.data)
            XCTAssertEqual(PDFDocument(url: url)?.pageCount, 2)
            let coordinator = ActivityView(urls: [url], removeAfterSharing: true).makeCoordinator()
            coordinator.finish(completed: false)
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path))
        }
    }

    func testCurrentPageIgnoresPriorRangeAndFlattens() async throws {
        let data = fixture()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let session = DocumentSession(item: LibraryDocument(url: url, pageCount: 2, fileSize: Int64(data.count), modifiedAt: Date()))
        let options = PDFShareOptions(name: "Extract", range: "1").currentPage(index: 1)
        for mode in [DocumentExportMode.flattened, .borderless] {
            let output = try await session.prepareShare(mode: mode, options: options)
            defer { DocumentExporter.removeExport(at: output) }
            let pdf = try XCTUnwrap(PDFDocument(url: output))
            XCTAssertEqual(output.lastPathComponent, "Extract.pdf")
            XCTAssertEqual(pdf.pageCount, 1)
            XCTAssertTrue(pdf.string?.contains("Public second") == true)
            XCTAssertFalse(pdf.string?.contains("Private first") == true)
            XCTAssertEqual(pdf.page(at: 0)?.annotations.count, 0)
        }
        XCTAssertEqual(try Data(contentsOf: url), data)
    }
}
