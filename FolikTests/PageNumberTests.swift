import PDFKit
import XCTest
@testable import Folik

final class PageNumberTests: XCTestCase {
    private func fixture() throws -> Data {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 360, height: 480))
        let doc = try XCTUnwrap(PDFDocument(data: renderer.pdfData { context in
            for i in 0..<4 {
                context.beginPage()
                ("Source\(i)" as NSString).draw(at: CGPoint(x: 60, y: 80), withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
            }
        }))
        for i in 0..<4 {
            let page = try XCTUnwrap(doc.page(at: i))
            page.setBounds(CGRect(x: -10, y: 5, width: 380 + i * 10, height: 490), for: .mediaBox)
            page.setBounds(CGRect(x: 20, y: 30, width: 320, height: 420), for: .cropBox)
            page.rotation = i * 90
        }
        return try XCTUnwrap(doc.dataRepresentation())
    }

    func testFormatsAndCoverOnlySelection() throws {
        var options = PageOverlay()
        options.kind = .none
        options.numbered = true
        options.skipCover = true
        options.range = "1"
        XCTAssertThrowsError(try options.selection(count: 4))
        options.range = "1-2, 4"
        let selected = try options.selection(count: 4)
        XCTAssertEqual(options.number(at: 1, selected: selected, count: 4), "Page 1 of 2")
        options.start = 7
        XCTAssertEqual(options.number(at: 3, selected: selected, count: 4), "Page 8 of 8")
        options.format = .page
        XCTAssertEqual(options.number(at: 1, selected: selected, count: 4), "Page 7")
        options.format = .digits
        XCTAssertEqual(options.number(at: 3, selected: selected, count: 4), "8")
    }

    @MainActor func testNumberedLibraryCopyPreservesSourceAndRendersTopRight() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("Original.pdf")
        let bytes = try fixture()
        try bytes.write(to: source)
        let library = DocumentLibrary(documentsDirectory: folder)
        var options = PageOverlay()
        options.kind = .none
        options.numbered = true
        options.skipCover = true
        options.start = 7
        options.position = .topRight
        options.numberSize = 20
        options.ink = .red
        options.range = "1-2, 4"
        let url = try options.export(bytes, name: "Original")
        defer { DocumentExporter.removeExport(at: url) }
        let results = await library.importDocuments(at: [url])
        let saved = try XCTUnwrap(results.first?.url)
        XCTAssertNotEqual(saved, source)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        let copy = try XCTUnwrap(PDFDocument(url: saved))
        XCTAssertEqual(copy.pageCount, 4)
        for i in 0..<4 {
            let page = try XCTUnwrap(copy.page(at: i))
            let text = try XCTUnwrap(page.string)
            XCTAssertTrue(text.contains("Source\(i)"))
            guard i == 1 || i == 3 else {
                XCTAssertFalse(text.contains("Page"))
                continue
            }
            XCTAssertTrue(text.contains(i == 1 ? "Page 7 of 8" : "Page 8 of 8"), text)
            let ref = try XCTUnwrap(page.pageRef)
            let width = 420, height = 320
            let canvas = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let rect = CGRect(x: 0, y: 0, width: width, height: height)
            canvas.setFillColor(UIColor.white.cgColor)
            canvas.fill(rect)
            canvas.concatenate(ref.getDrawingTransform(.cropBox, rect: rect, rotate: 0, preserveAspectRatio: true))
            canvas.drawPDFPage(ref)
            let pixels = try XCTUnwrap(canvas.data).assumingMemoryBound(to: UInt8.self)
            var red = [Int]()
            for p in 0..<(width * height) where pixels[p * 4] > 180 && pixels[p * 4 + 1] < 80 {
                red.append(p)
            }
            XCTAssertGreaterThan(red.count, 180)
            XCTAssertTrue(red.allSatisfy { $0 % width > 260 && $0 / width < 50 })
        }
    }
}
