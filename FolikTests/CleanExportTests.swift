import PDFKit
import XCTest
@testable import Folik

@MainActor
final class CleanExportTests: XCTestCase {
    func testPageSubsetAndName() throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Original.pdf")
        let bytes = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400)).pdfData { ctx in
            for label in ["First", "Private", "Last"] {
                ctx.beginPage()
                (label as NSString).draw(at: CGPoint(x: 20, y: 50), withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
            }
        }
        try bytes.write(to: source)
        let options = PDFShareOptions(name: "Client.PDF", range: "3, 1, 3")
        XCTAssertEqual(try options.previewIndex(current: 2, count: 3), 1)
        XCTAssertEqual(try options.previewIndex(current: 1, count: 3), 0)
        XCTAssertEqual(try PDFShareOptions().previewIndex(current: 2, count: 3), 2)
        for mode in [DocumentExportMode.flattened, .borderless] {
            let url = try DocumentExporter.export(sourceURL: source, mode: mode, options: options, root: root)
            XCTAssertEqual(url.lastPathComponent, "Client.pdf")
            let doc = try XCTUnwrap(PDFDocument(url: url))
            XCTAssertEqual(doc.pageCount, 2)
            XCTAssertTrue(doc.page(at: 0)?.string?.contains("First") == true)
            XCTAssertTrue(doc.page(at: 1)?.string?.contains("Last") == true)
            XCTAssertFalse(doc.string?.contains("Private") == true)
        }
        XCTAssertThrowsError(try DocumentExporter.export(sourceURL: source, mode: .editable, options: options, root: root))
        XCTAssertThrowsError(try PDFShareOptions(name: "../escape").filename())
        XCTAssertThrowsError(try PDFShareOptions(range: "4").pages(count: 3))
        let editable = try DocumentExporter.export(sourceURL: source, mode: .editable, options: .init(name: "Draft"), root: root)
        XCTAssertEqual(editable.lastPathComponent, "Draft.pdf")
        XCTAssertEqual(try Data(contentsOf: editable), bytes)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testImportedField() throws {
        let doc = PDFDocument()
        let page = PDFPage()
        doc.insert(page, at: 0)
        let field = PDFAnnotation(bounds: CGRect(x: 50, y: 200, width: 200, height: 32), forType: .widget, withProperties: nil)
        field.widgetFieldType = .text
        field.fieldName = "Customer"
        let appearance = PDFAppearanceCharacteristics()
        appearance.backgroundColor = .cyan
        appearance.borderColor = .blue
        field.setValue(appearance, forAnnotationKey: .widgetAppearanceDictionary)
        let border = PDFBorder()
        border.lineWidth = 2
        field.border = border
        field.font = .systemFont(ofSize: 14)
        page.addAnnotation(field)
        field.widgetStringValue = "WO1234"
        try verify(doc, field: field)
    }

    func testAllTemplateFields() throws {
        for template in FormTemplate.allCases {
            let source = try XCTUnwrap(template.url)
            let doc = try XCTUnwrap(PDFDocument(url: source))
            let page = try XCTUnwrap(doc.page(at: 0))
            let clean = try DocumentExporter.export(sourceURL: source, mode: .borderless)
            defer { DocumentExporter.removeExport(at: clean) }
            for field in page.annotations where field.widgetFieldType == .text {
                XCTAssertEqual(try marks(clean, in: field.bounds), 0, "\(template): \(field.fieldName ?? "")")
            }
        }
    }

    func testWorkOrder() throws {
        let doc = try XCTUnwrap(PDFDocument(data: FormTemplate.workOrder.data()))
        let page = try XCTUnwrap(doc.page(at: 0))
        let field = try XCTUnwrap(page.annotations.first { $0.fieldName == "Work order number" })
        field.widgetStringValue = "WO1234"
        try verify(doc, field: field)
    }

    private func verify(_ doc: PDFDocument, field: PDFAnnotation) throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("sample.pdf")
        XCTAssertTrue(doc.write(to: source))
        let bytes = try Data(contentsOf: source)
        let regular = try DocumentExporter.export(sourceURL: source, mode: .flattened, root: root)
        let clean = try DocumentExporter.export(sourceURL: source, mode: .borderless, root: root)
        let flattened = try XCTUnwrap(PDFDocument(url: clean))
        XCTAssertTrue(flattened.page(at: 0)?.string?.contains("WO1234") == true)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        XCTAssertGreaterThan(try marks(regular, in: field.bounds.suffixHalf), 100)
        XCTAssertEqual(try marks(clean, in: field.bounds.suffixHalf), 0)
        XCTAssertGreaterThan(try marks(clean, in: field.bounds.insetBy(dx: 2, dy: 3)), 25)
    }

    private func marks(_ url: URL, in rect: CGRect) throws -> Int {
        let pdf = try XCTUnwrap(CGPDFDocument(url as CFURL))
        let page = try XCTUnwrap(pdf.page(at: 1))
        let width = Int(rect.width * 2), height = Int(rect.height * 2)
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        try bytes.withUnsafeMutableBytes { buffer in
            let ctx = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.scaleBy(x: 2, y: 2)
            ctx.translateBy(x: -rect.minX, y: -rect.minY)
            ctx.drawPDFPage(page)
        }
        return stride(from: 0, to: bytes.count, by: 4).filter { bytes[$0] < 249 }.count
    }
}

private extension CGRect {
    var suffixHalf: CGRect { CGRect(x: midX, y: minY, width: width / 2, height: height) }
}
