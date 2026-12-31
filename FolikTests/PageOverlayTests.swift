import PDFKit
import XCTest
@testable import Folik

final class PageOverlayTests: XCTestCase {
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

    func testReopenSelectedTextAndGeometry() throws {
        let bytes = try fixture()
        let source = try XCTUnwrap(PDFDocument(data: bytes))
        var options = PageOverlay()
        options.header = "Review"
        options.footer = "Private"
        options.numbered = true
        options.rotation = 0
        options.range = "1-2, 4"
        let url = try options.export(bytes, name: "Source")
        defer { DocumentExporter.removeExport(at: url) }
        let copy = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(copy.pageCount, 4)
        for i in 0..<4 {
            let original = try XCTUnwrap(source.page(at: i))
            let page = try XCTUnwrap(copy.page(at: i))
            XCTAssertEqual(page.rotation, i * 90)
            for box in [PDFDisplayBox.cropBox, .mediaBox, .trimBox, .bleedBox, .artBox] {
                XCTAssertEqual(page.bounds(for: box), original.bounds(for: box))
            }
            let text = try XCTUnwrap(page.string)
            XCTAssertTrue(text.contains("Source\(i)"), text)
            for label in ["DRAFT", "Review", "Private", "Page \(i + 1) of 4"] {
                XCTAssertEqual(text.contains(label), i != 2, text)
            }
            XCTAssertFalse(original.string?.contains("Review") == true)
        }
        let attachment = XCTAttachment(contentsOfFile: url)
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testImageRotationAndOpacityInReopenedPixels() throws {
        let logo = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 20)).pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 20))
        }
        var options = PageOverlay()
        options.kind = .image
        options.image = logo
        options.opacity = 0.5
        options.rotation = 90
        let url = try options.export(fixture(), name: "Test")
        defer { DocumentExporter.removeExport(at: url) }
        let copy = try XCTUnwrap(PDFDocument(url: url))
        for i in 0..<4 {
            let ref = try XCTUnwrap(copy.page(at: i)?.pageRef)
            let width = i.isMultiple(of: 2) ? 320 : 420
            let height = 740 - width
            let canvas = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let rect = CGRect(x: 0, y: 0, width: width, height: height)
            canvas.setFillColor(UIColor.white.cgColor)
            canvas.fill(rect)
            canvas.concatenate(ref.getDrawingTransform(.cropBox, rect: rect, rotate: 0, preserveAspectRatio: true))
            canvas.drawPDFPage(ref)
            let pixels = try XCTUnwrap(canvas.data).assumingMemoryBound(to: UInt8.self)
            let center = (height / 2 * width + width / 2) * 4
            XCTAssertGreaterThan(pixels[center], 240)
            XCTAssertEqual(Int(pixels[center + 50 * width * 4 + 1]), 128, accuracy: 6)
            XCTAssertEqual(pixels[center + 50 * 4 + 1], 255)
        }
    }

    func testRejectsInvalidRangesMissingImageAndProtectedDocument() throws {
        let bytes = try fixture()
        var options = PageOverlay()
        for range in ["0", "2-1", "5", "1,"] {
            options.range = range
            XCTAssertThrowsError(try options.export(bytes, name: "Bad"))
        }
        options.range = ""
        options.kind = .image
        XCTAssertThrowsError(try options.export(bytes, name: "Bad"))
        let doc = try XCTUnwrap(PDFDocument(data: bytes))
        let protected = try XCTUnwrap(doc.dataRepresentation(options: [PDFDocumentWriteOption.userPasswordOption: "test-only", PDFDocumentWriteOption.ownerPasswordOption: "owner-only"]))
        XCTAssertThrowsError(try PageOverlay().export(protected, name: "Bad"))
        let opened = try XCTUnwrap(PDFDocument(data: protected))
        XCTAssertTrue(opened.unlock(withPassword: "test-only"))
        XCTAssertFalse(PageOverlay.permitted(opened))
    }
}
