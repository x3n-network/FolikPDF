import XCTest
import PDFKit
import UIKit
import Vision
@testable import Folik

@MainActor
final class StampExportTests: XCTestCase {
    func testStampCopies() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let page = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 540))
        try page.writePDF(to: url) { ctx in
            ctx.beginPage()
            ("Stamp checks   /   FolikPDF" as NSString).draw(at: CGPoint(x: 40, y: 20), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 18)])
            UIColor(red: 0.91, green: 0.95, blue: 1, alpha: 1).setFill()
            ctx.cgContext.fill(CGRect(x: 28, y: 60, width: 556, height: 204))
        }
        let session = DocumentSession(item: LibraryDocument(url: url, pageCount: 1, fileSize: Int64(try Data(contentsOf: url).count), modifiedAt: Date()))
        let now = Date()
        let labels = ["Paid", "Received", "Client copy", "Checked by finance"]
        func position(_ i: Int) -> CGPoint { CGPoint(x: i % 2 == 0 ? 165 : 447, y: 430 - 104 * (i / 2)) }
        for (i, name) in labels.enumerated() {
            session.beginLabelStamp(name, date: i == 3 ? now : nil)
            session.placeAnnotation(pageIndex: 0, point: position(i))
        }
        for (i, stamp) in AnnotationStamp.allCases.enumerated() {
            session.beginStampPlacement(stamp)
            session.placeAnnotation(pageIndex: 0, point: position(i + labels.count))
        }
        let saved = await session.saveForSharing()
        XCTAssertTrue(saved)
        for mode in [DocumentExportMode.editable, .flattened] {
            let copy = try DocumentExporter.export(sourceURL: url, mode: mode)
            defer { DocumentExporter.removeExport(at: copy) }
            let data = try Data(contentsOf: copy)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "com.adobe.pdf")
            attachment.name = "Stamps-\(mode)"; attachment.lifetime = .keepAlways; add(attachment)
            let pdf = try XCTUnwrap(PDFDocument(data: data))
            let sheet = try XCTUnwrap(pdf.page(at: 0))
            let thumbnail = XCTAttachment(image: sheet.thumbnail(of: CGSize(width: 612, height: 540), for: .mediaBox))
            thumbnail.name = "PDFKit-\(mode)"; thumbnail.lifetime = .keepAlways; add(thumbnail)
            // Read pixels, not PDF metadata: placeholder crosses also have valid names.
            let pixels = try XCTUnwrap(sheet.thumbnail(of: CGSize(width: 1224, height: 1080), for: .mediaBox).cgImage)
            let request = VNRecognizeTextRequest()
            request.usesLanguageCorrection = false
            try VNImageRequestHandler(cgImage: pixels).perform([request])
            let words = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ").uppercased()
            for stamp in AnnotationStamp.allCases {
                XCTAssertTrue(words.contains(stamp.title.uppercased()), "Missing \(stamp) in \(mode): \(words)")
            }
            if mode == .editable {
                XCTAssertEqual(sheet.annotations.count, labels.count + AnnotationStamp.allCases.count)
                for mark in sheet.annotations {
                    XCTAssertEqual(mark.userName, "Folik Stamp")
                    XCTAssertTrue(mark.paths?.contains { $0.bounds.width > mark.bounds.width * 0.8 && $0.bounds.height > 24 } == true, "Missing stamp frame")
                }
                for (i, label) in labels.enumerated() {
                    let text = label.uppercased() + (i == 3 ? " · " + now.formatted(date: .numeric, time: .omitted) : "")
                    XCTAssertTrue(sheet.annotations.contains { $0.contents == text && $0.bounds.contains(position(i)) })
                }
            } else { XCTAssertTrue(sheet.annotations.isEmpty) }
        }
    }
}
