import CryptoKit
import ImageIO
import PDFKit
import UIKit
import XCTest
@testable import Folik

@MainActor
final class PDFImageExporterTests: XCTestCase {
    func testDimensionsAndBudget() throws {
        let letter = CGSize(width: 612, height: 792)
        let standard = try PDFImageExporter.dimensions(letter, size: .standard)
        XCTAssertEqual(standard.width, 1275)
        XCTAssertEqual(standard.height, 1650)
        XCTAssertFalse(standard.scaledDown)
        let high = try PDFImageExporter.dimensions(letter, size: .high)
        XCTAssertEqual(high.width, 2550)
        XCTAssertEqual(high.height, 3300)
        let long = try PDFImageExporter.dimensions(CGSize(width: 8_000, height: 250), size: .high)
        XCTAssertEqual(long.width, 4096)
        XCTAssertTrue(long.scaledDown)
        let square = try PDFImageExporter.dimensions(CGSize(width: 4_000, height: 4_000), size: .high)
        XCTAssertLessThanOrEqual(square.width * square.height, 12_000_000)
        XCTAssertTrue(square.scaledDown)
    }

    func testNamesAndRanges() throws {
        XCTAssertEqual(PDFImageExporter.filename("../A:B? ", page: 1, pageCount: 12, format: .png), "-A-B- - Page 01.png")
        XCTAssertEqual(PDFImageExporter.filename("...", page: 12, pageCount: 100, format: .jpeg), "Document - Page 012.jpg")
        XCTAssertEqual(try PDFImageExporter.parseRange("5, 1-3, 2, 8 - 9", pageCount: 10), [0, 1, 2, 4, 7, 8])
        for bad in ["", "1,", "0", "11", "4-2", "1--3", "+1", "1.0"] {
            XCTAssertThrowsError(try PDFImageExporter.parseRange(bad, pageCount: 10)) {
                XCTAssertEqual($0 as? PDFImageExportError, .range)
            }
        }
        XCTAssertEqual(try PDFImageExporter.parseRange("1-200", pageCount: 500).count, 200)
        for over in ["1-201", "1-200, 301"] {
            XCTAssertThrowsError(try PDFImageExporter.parseRange(over, pageCount: 500)) {
                XCTAssertEqual($0 as? PDFImageExportError, .pageLimit)
            }
        }
    }

    func testFileSignaturesCleanupAndSourceHash() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let exports = root.appendingPathComponent("Exports")
        let source = root.appendingPathComponent("Fixture.pdf")
        try fixture().write(to: source)
        let original = SHA256.hash(data: try Data(contentsOf: source))
        let document = try PDFImageExporter.open(Data(contentsOf: source))
        let png = try await export(document, format: .png, root: exports)
        XCTAssertEqual(png.urls.map(\.lastPathComponent), ["Fixture - Page 1.png", "Fixture - Page 2.png"])
        let pngBytes = try png.urls.map { try Data(contentsOf: $0) }
        XCTAssertTrue(pngBytes.allSatisfy { $0.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) })
        XCTAssertEqual(png.bytes, Int64(pngBytes.reduce(0) { $0 + $1.count }))
        let jpeg = try await export(document, format: .jpeg, root: exports)
        XCTAssertTrue(try Data(contentsOf: jpeg.urls[0]).starts(with: [255, 216]))
        DocumentExporter.removeExport(at: png.urls[0], root: exports)
        XCTAssertFalse(FileManager.default.fileExists(atPath: png.urls[1].path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: jpeg.urls[0].path))
        DocumentExporter.cleanupExpired(in: exports, now: Date().addingTimeInterval(25 * 3600))
        XCTAssertFalse(FileManager.default.fileExists(atPath: jpeg.urls[0].path))
        XCTAssertEqual(SHA256.hash(data: try Data(contentsOf: source)), original)
    }

    func testCancellationRemovesPartialExport() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let document = try PDFImageExporter.open(fixture())
        let worker = Task {
            try await export(document, format: .png, root: root) { page, _ in
                if page == 2 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do {
            _ = try await worker.value
            XCTFail("Export did not cancel")
        } catch is CancellationError { }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
    }

    func testCropRotationAndWhiteBackground() throws {
        let document = try PDFImageExporter.open(fixture())
        let page = try XCTUnwrap(document.page(at: 0))
        page.setBounds(CGRect(x: 24, y: 24, width: 144, height: 108), for: .cropBox)
        for (angle, x, y) in [(0, 50, 50), (90, 174, 50), (180, 249, 174), (270, 50, 249)] {
            page.rotation = angle
            let (image, _) = try PDFImageExporter.render(page, size: .standard)
            XCTAssertEqual(image.width, angle % 180 == 0 ? 300 : 225)
            XCTAssertEqual(image.height, angle % 180 == 0 ? 225 : 300)
            let marker = try rgb(image, x: x, y: y)
            XCTAssertGreaterThan(marker[0], 230, "Rotation \(angle)")
            XCTAssertLessThan(marker[1], 30, "Rotation \(angle)")
            XCTAssertEqual(try rgb(image, x: image.width / 2, y: image.height / 2), [255, 255, 255])
        }
    }

    func testRenderedHighlightAndFilledWidgetChangePixelsIndependently() throws {
        let document = try PDFImageExporter.open(fixture())
        let page = try XCTUnwrap(document.page(at: 0))
        let field = PDFAnnotation(bounds: CGRect(x: 35, y: 20, width: 150, height: 27), forType: .widget, withProperties: nil)
        field.widgetFieldType = .text
        field.fieldName = "Fixture name"
        field.font = .systemFont(ofSize: 18)
        field.fontColor = .black
        field.backgroundColor = .white
        field.widgetStringValue = ""
        page.addAnnotation(field)
        let blank = try PDFImageExporter.render(page, size: .standard).0
        field.widgetStringValue = "Visible test value"
        let filledDocument = try PDFImageExporter.open(XCTUnwrap(document.dataRepresentation()))
        let filledPage = try XCTUnwrap(filledDocument.page(at: 0))
        let filled = try PDFImageExporter.render(filledPage, size: .standard).0
        XCTAssertGreaterThan(try pixelDifference(blank, filled, rect: CGRect(x: 73, y: 278, width: 310, height: 54)), 100)
        let highlight = PDFAnnotation(bounds: CGRect(x: 80, y: 80, width: 70, height: 18), forType: .highlight, withProperties: nil)
        highlight.color = .yellow
        filledPage.addAnnotation(highlight)
        let highlighted = try PDFImageExporter.render(filledPage, size: .standard).0
        XCTAssertGreaterThan(try pixelDifference(filled, highlighted, rect: CGRect(x: 166, y: 169, width: 146, height: 40)), 100)
    }

    func testLockedDocumentMustBeUnlockedFirst() throws {
        let document = try PDFImageExporter.open(fixture())
        let data = try XCTUnwrap(document.dataRepresentation(options: [
            PDFDocumentWriteOption.userPasswordOption: "local-fixture-password",
            PDFDocumentWriteOption.ownerPasswordOption: "local-fixture-owner"
        ]))
        XCTAssertThrowsError(try PDFImageExporter.open(data)) { XCTAssertEqual($0 as? PDFImageExportError, .locked) }
        let unlocked = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertTrue(unlocked.unlock(withPassword: "local-fixture-password"))
        XCTAssertNoThrow(try PDFImageExporter.render(XCTUnwrap(unlocked.page(at: 0)), size: .standard))
    }

    private func fixture() -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 216, height: 180)).pdfData { context in
            for _ in 0..<2 {
                context.beginPage()
                UIColor.red.setFill()
                context.fill(CGRect(x: 42, y: 62, width: 12, height: 12))
                UIColor.blue.setFill()
                context.fill(CGRect(x: 2, y: 2, width: 15, height: 15))
            }
        }
    }

    private func makeRoot() -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func export(_ document: PDFDocument, format: PDFImageFormat, root: URL,
                        progress: @escaping @MainActor @Sendable (Int, Int) -> Void = { _, _ in }) async throws -> PDFImageExporter.Result {
        try await PDFImageExporter.export(name: "Fixture", pageCount: document.pageCount, indices: [0, 1], format: format,
                                         size: .standard, quality: .high, root: root, renderPage: { index, size in
            try PDFImageExporter.render(XCTUnwrap(document.page(at: index)), size: size)
        }, progress: progress)
    }

    private func rgb(_ image: CGImage, x: Int, y: Int) throws -> [UInt8] {
        Array(try pixels(image, rect: CGRect(x: x, y: y, width: 1, height: 1)).prefix(3))
    }

    private func pixelDifference(_ first: CGImage, _ second: CGImage, rect: CGRect) throws -> Int {
        zip(try pixels(first, rect: rect), try pixels(second, rect: rect)).filter { abs(Int($0.0) - Int($0.1)) > 30 }.count
    }

    private func pixels(_ image: CGImage, rect: CGRect) throws -> [UInt8] {
        let cropped = try XCTUnwrap(image.cropping(to: rect))
        let width = cropped.width, height = cropped.height
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))
        return Array(UnsafeBufferPointer(start: try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self), count: width * height * 4))
    }
}
