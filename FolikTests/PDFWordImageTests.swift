import Foundation
import CoreGraphics
import PDFKit
import ImageIO
import Testing
import zlib
#if canImport(UIKit)
import UIKit
#endif
#if !FOLIK_IMAGE_STANDALONE
@testable import Folik
#endif

nonisolated struct PDFWordImageTests {
    @Test func separateImagesExcludeTextAndGeometry() throws {
        let page = try fixture()
        #expect(page.string?.contains("Editable text") == true)
        let result = try PDFWordImages.extract(page)
        #expect(result.warnings.isEmpty)
        #expect(result.images.count == 2)
        let first = try #require(result.images.first)
        expectRect(first.bounds, CGRect(x: 40, y: 200, width: 60, height: 40))
        let pixels = try pixels(first.data)
        #expect(pixels.width == 2 && pixels.height == 2)
        #expect(pixels.bytes == [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 0, 255])
        let second = try #require(result.images.last)
        expectRect(second.bounds, CGRect(x: 180, y: 60, width: 30, height: 50))
        let gray = try self.pixels(second.data)
        #expect(gray.bytes[0] == 64 && gray.bytes[1] == 64 && gray.bytes[2] == 64)
    }

    @Test func croppedAndQuarterTurnedPage() throws {
        let page = try fixture(rotation: 90, crop: "[20 30 260 280]")
        let result = try PDFWordImages.extract(page)
        #expect(result.warnings.isEmpty)
        #expect(result.images.count == 2)
        let first = try #require(result.images.first)
        // Crop-relative original (20,30)-(80,70), rotated clockwise on a 250 x 240 page.
        expectRect(first.bounds, CGRect(x: 30, y: 20, width: 40, height: 60))
        let p = try pixels(first.data)
        #expect(p.width == 2 && p.height == 2)
        #expect(p.bytes == [0, 0, 255, 255, 255, 0, 0, 255, 255, 255, 0, 255, 0, 255, 0, 255])
    }

    @Test func formsMatricesResourcesAndRepeatedPlacements() throws {
        let page = try fixture(content: "q 1 0 0 1 10 20 cm /Fm Do Q q 1 0 0 1 110 120 cm /Fm Do Q", form: "q 20 0 0 10 3 4 cm /Im Do Q", formMatrix: "[2 0 0 2 5 6]")
        let result = try PDFWordImages.extract(page)
        #expect(result.warnings.isEmpty)
        #expect(result.images.count == 2)
        expectRect(try #require(result.images.first).bounds, CGRect(x: 21, y: 246, width: 40, height: 20))
        expectRect(try #require(result.images.last).bounds, CGRect(x: 121, y: 146, width: 40, height: 20))
    }

    @Test func unsupportedContentWarnsRatherThanLies() throws {
        let skewed = try PDFWordImages.extract(fixture(content: "q 60 10 0 40 40 60 cm /Im Do Q"))
        #expect(skewed.images.isEmpty)
        #expect(skewed.warnings.contains { $0.contains("transform") })
        let masked = try PDFWordImages.extract(fixture(imageExtra: "/SMask 6 0 R"))
        #expect(masked.images.count == 1)
        #expect(masked.warnings.contains { $0.contains("Masked") })
        let color = try PDFWordImages.extract(fixture(rgbColor: "/DeviceCMYK"))
        #expect(color.images.count == 1)
        #expect(color.warnings.contains { $0.contains("color space") })
        let clipped = try PDFWordImages.extract(fixture(content: "q 0 0 10 10 re W n 60 0 0 40 40 60 cm /Im Do Q"))
        #expect(clipped.images.isEmpty)
        #expect(clipped.warnings.contains { $0.contains("clipping") })
    }

    @Test func cyclicFormAndResourceLimits() throws {
        let cycle = try PDFWordImages.extract(fixture(content: "/Fm Do", form: "/Fm Do"))
        #expect(cycle.images.isEmpty)
        #expect(cycle.warnings.contains { $0.contains("Cyclic") })
        let crowded = try PDFWordImages.extract(fixture(content: String(repeating: "q 1 0 0 1 10 10 cm /Im Do Q\n", count: 205)))
        #expect(crowded.images.count == 200)
        #expect(crowded.warnings.contains { $0.contains("count limit") })
        let stacked = try PDFWordImages.extract(fixture(content: String(repeating: "q\n", count: 66)))
        #expect(stacked.images.isEmpty)
        #expect(stacked.warnings.contains { $0.contains("stack limit") })
        let operators = try PDFWordImages.extract(fixture(content: String(repeating: "0 0 m\n", count: 100_002)))
        #expect(operators.warnings.contains { $0.contains("operator limit") })
        let large = try PDFWordImages.extract(fixture(imageWidth: 16_000_001))
        #expect(large.images.count == 1)
        #expect(large.warnings.contains { $0.contains("dimensions") })
    }

    @Test func cancelledExtractionThrows() async throws {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try PDFWordImages.extract(fixture())
        }
        do {
            _ = try await task.value
            Issue.record("Cancelled extraction returned images instead of throwing")
        } catch is CancellationError {
            // Expected, including when cancellation occurs before any image operators.
        }
    }

    @Test func jpegObjectIsDecodedAsIndependentPNG() throws {
        let provider = try #require(CGDataProvider(data: Data([250, 10, 20, 250, 10, 20, 250, 10, 20, 250, 10, 20]) as CFData))
        let image = try #require(CGImage(width: 2, height: 2, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: 6,
                                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: [], provider: provider, decode: nil,
                                        shouldInterpolate: false, intent: .defaultIntent))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 1] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        let result = try PDFWordImages.extract(fixture(rgbData: data as Data, filter: "/DCTDecode"))
        #expect(result.images.count == 2)
        #expect(result.warnings.isEmpty)
        let decoded = try pixels(try #require(result.images.first).data)
        #expect(decoded.bytes[0] > 230 && decoded.bytes[1] < 30 && decoded.bytes[2] < 40)
    }

    @Test func provenPageClipAndNeutralGraphicsStateAreSafe() throws {
        let draw = "60 0 0 40 40 60 cm /Im Do"
        for clip in ["0 0 300 300 re W n", "0 300 300 -300 re W* n", "0 0 300 300 re h W n"] {
            let result = try PDFWordImages.extract(fixture(content: "q \(clip) /GS gs \(draw) Q", graphicsState: "/Type /ExtGState /ca 1 /CA 1.0 /BM /Normal /SMask /None /AIS false"))
            #expect(result.images.count == 1)
            #expect(result.warnings.isEmpty)
            expectRect(try #require(result.images.first).bounds, CGRect(x: 40, y: 200, width: 60, height: 40))
        }
        for state in ["/ca 0.5", "/CA 0.2", "/BM /Multiply", "/SMask << /S /Alpha >>", "/TR /Identity", "/Unexpected true", "/ca /Bad"] {
            let result = try PDFWordImages.extract(fixture(content: "q /GS gs \(draw) Q", graphicsState: state))
            #expect(result.images.isEmpty)
            #expect(result.warnings.contains { $0.contains("graphics state") })
        }
        let restored = try PDFWordImages.extract(fixture(content: "q /GS gs Q q \(draw) Q", graphicsState: "/ca 0.5"))
        #expect(restored.images.count == 1)
        let sticky = try PDFWordImages.extract(fixture(content: "/GS gs /Missing gs \(draw)", graphicsState: "/ca 0.5"))
        #expect(sticky.images.isEmpty)
    }

    @Test func unsupportedClipsCannotMasqueradeAsPageRectangles() throws {
        for path in ["0 0 300 300 re 40 60 10 10 re", "0 0 m 300 0 l 300 300 l 0 300 l h", "0 0 300 300 re 0 0 m", "0 0 10 10 re", "0 0 300 300 re q 0 0 m Q"] {
            let result = try PDFWordImages.extract(fixture(content: "q \(path) W n 60 0 0 40 40 60 cm /Im Do Q"))
            #expect(result.images.isEmpty)
            #expect(result.warnings.contains { $0.contains("clipping") })
        }
        let textClip = try PDFWordImages.extract(fixture(content: "BT 7 Tr ET 60 0 0 40 40 60 cm /Im Do"))
        #expect(textClip.images.isEmpty)
        #expect(textClip.warnings.contains { $0.contains("text clipping") })
        // Painting consumes the previous path; it must not contaminate the later proven page clip.
        let consumed = try PDFWordImages.extract(fixture(content: "0 0 m 10 10 l S 0 0 300 300 re W n 60 0 0 40 40 60 cm /Im Do"))
        #expect(consumed.images.count == 1)
        #expect(consumed.warnings.isEmpty)
    }

    #if canImport(UIKit)
    @MainActor @Test func uiKitSavedPDFKeepsSeparateOpaqueRaster() throws {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 1
        let graphic = UIGraphicsImageRenderer(size: CGSize(width: 180, height: 90), format: format).image { canvas in
            UIColor.blue.setFill(); canvas.fill(CGRect(x: 0, y: 0, width: 180, height: 90))
            UIColor.yellow.setFill(); canvas.fill(CGRect(x: 25, y: 20, width: 70, height: 40))
        }
        let source = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { context in
            context.beginPage()
            ("Editable text" as NSString).draw(at: CGPoint(x: 48, y: 70), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 26)])
            context.cgContext.setAlpha(1)
            context.cgContext.setBlendMode(.normal)
            graphic.draw(in: CGRect(x: 50, y: 240, width: 180, height: 90))
        }
        let document = try #require(PDFDocument(data: source))
        let page = try #require(document.page(at: 0))
        let annotation = PDFAnnotation(bounds: CGRect(x: 280, y: 370, width: 110, height: 70), forType: .square, withProperties: nil)
        annotation.color = .green; annotation.interiorColor = .green
        page.addAnnotation(annotation)
        let saved = try #require(document.dataRepresentation())
        try assertUIKitRaster(try #require(PDFDocument(data: saved)?.page(at: 0)))
    }
    #endif

    #if FOLIK_IMAGE_STANDALONE
    @Test func capturedUIKitPDFKeepsSeparateRaster() throws {
        let path = try #require(ProcessInfo.processInfo.environment["FOLIK_UIKIT_PDF"])
        let document = try #require(PDFDocument(url: URL(fileURLWithPath: path)))
        try assertUIKitRaster(try #require(document.page(at: 0)))
    }
    #endif

    private func assertUIKitRaster(_ page: PDFPage) throws {
        #expect(page.string?.contains("heading") == true || page.string?.contains("Editable text") == true)
        let result = try PDFWordImages.extract(page)
        #expect(result.warnings.isEmpty)
        #expect(result.images.count == 1)
        let image = try #require(result.images.first)
        expectRect(image.bounds, CGRect(x: 50, y: 240, width: 180, height: 90))
        let p = try pixels(image.data)
        #expect(p.width >= 180 && p.width <= 540 && p.height >= 90 && p.height <= 270)
        #expect(p.bytes[0] < 10 && p.bytes[1] < 10 && p.bytes[2] > 245 && p.bytes[3] == 255)
        #expect(stride(from: 0, to: p.bytes.count, by: 4).contains { p.bytes[$0] > 245 && p.bytes[$0 + 1] > 245 && p.bytes[$0 + 2] < 10 })
    }

    private func expectRect(_ actual: CGRect, _ expected: CGRect) {
        #expect(abs(actual.minX - expected.minX) < 0.01)
        #expect(abs(actual.minY - expected.minY) < 0.01)
        #expect(abs(actual.width - expected.width) < 0.01)
        #expect(abs(actual.height - expected.height) < 0.01)
    }

    private func pixels(_ data: Data) throws -> (width: Int, height: Int, bytes: [UInt8]) {
        #expect(Array(data.prefix(8)) == [137, 80, 78, 71, 13, 10, 26, 10])
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        try bytes.withUnsafeMutableBytes { storage in
            let context = try #require(CGContext(data: storage.baseAddress, width: image.width, height: image.height,
                                                bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return (image.width, image.height, bytes)
    }

    /// A real xref-based PDF with separate XObjects, selectable text and unrelated colored vector geometry.
    private func fixture(rotation: Int = 0, crop: String = "[0 0 300 300]",
                         content: String = "BT /F1 12 Tf 20 270 Td (Editable text) Tj ET 1 0 1 rg 100 100 50 50 re f q 60 0 0 40 40 60 cm /Im Do Q q 30 0 0 50 180 190 cm /Gray Do Q",
                         form: String? = nil, formMatrix: String = "[1 0 0 1 0 0]",
                         imageExtra: String = "", rgbColor: String = "/DeviceRGB", imageWidth: Int = 2,
                         rgbData: Data? = nil, filter: String = "/FlateDecode", graphicsState: String = "") throws -> PDFPage {
        func stream(_ dictionary: String, _ data: Data) -> Data {
            Data("<< \(dictionary) /Length \(data.count) >>\nstream\n".utf8) + data + Data("\nendstream".utf8)
        }
        func deflate(_ input: Data) throws -> Data {
            var output = Data(count: Int(compressBound(uLong(input.count))))
            var size = uLongf(output.count)
            let status = output.withUnsafeMutableBytes { destination in
                input.withUnsafeBytes { source in
                    compress2(destination.bindMemory(to: UInt8.self).baseAddress!, &size,
                              source.bindMemory(to: UInt8.self).baseAddress!, uLong(input.count), Z_BEST_SPEED)
                }
            }
            #expect(status == Z_OK)
            output.count = Int(size)
            return output
        }
        let rgb = try rgbData ?? deflate(Data([255, 0, 0, 0, 255, 0, 0, 0, 255, 255, 255, 0]))
        var objects = [
            Data("<< /Type /Catalog /Pages 2 0 R >>".utf8),
            Data("<< /Type /Pages /Kids [3 0 R] /Count 1 >>".utf8),
            Data("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /CropBox \(crop) /Rotate \(rotation) /Resources << /XObject << /Im 5 0 R /Gray 6 0 R /Fm 8 0 R >> /Font << /F1 7 0 R >> /ExtGState << /GS << \(graphicsState) >> >> >> /Contents 4 0 R >>".utf8),
            stream("", Data(content.utf8)),
            stream("/Type /XObject /Subtype /Image /Width \(imageWidth) /Height 2 /BitsPerComponent 8 /ColorSpace \(rgbColor) /Filter \(filter) \(imageExtra)", rgb),
            stream("/Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceGray", Data([64])),
            Data("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>".utf8)
        ]
        if let form {
            objects.append(stream("/Type /XObject /Subtype /Form /BBox [0 0 100 100] /Matrix \(formMatrix) /Resources << /XObject << /Im 5 0 R /Fm 8 0 R >> >>", Data(form.utf8)))
        }
        var pdf = Data("%PDF-1.7\n".utf8)
        var offsets = [0]
        for (index, object) in objects.enumerated() {
            offsets.append(pdf.count)
            pdf.append(Data("\(index + 1) 0 obj\n".utf8))
            pdf.append(object)
            pdf.append(Data("\nendobj\n".utf8))
        }
        let start = pdf.count
        pdf.append(Data("xref\n0 \(objects.count + 1)\n0000000000 65535 f \n".utf8))
        for offset in offsets.dropFirst() { pdf.append(Data(String(format: "%010d 00000 n \n", offset).utf8)) }
        pdf.append(Data("trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(start)\n%%EOF\n".utf8))
        let document = try #require(PDFDocument(data: pdf))
        return try #require(document.page(at: 0))
    }
}

#if FOLIK_IMAGE_STANDALONE
@main struct PDFWordImageStandalone {
    static func main() async {
        let status: CInt = await Testing.__swiftPMEntryPoint()
        exit(status)
    }
}
#endif
