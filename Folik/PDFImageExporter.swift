import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

nonisolated enum PDFImageExportError: LocalizedError, Equatable {
    case locked, range, pageLimit, write

    var errorDescription: String? {
        switch self {
        case .locked: "Open and unlock this PDF before exporting images."
        case .range: "Enter valid page numbers or ranges, like 1-3, 5."
        case .pageLimit: "Export up to 200 pages at a time. Choose Selected pages to export in batches."
        case .write: "Couldn’t prepare the images. Check available storage and try again."
        }
    }
}

nonisolated enum PDFImageFormat: String, CaseIterable, Identifiable, Sendable {
    case png = "PNG", jpeg = "JPEG"
    var id: Self { self }
    var fileExtension: String { self == .png ? "png" : "jpg" }
    var type: UTType { self == .png ? .png : .jpeg }
}

nonisolated enum PDFImageSize: String, CaseIterable, Identifiable, Sendable {
    case standard = "Standard (150 dpi)", high = "High (300 dpi)"
    var id: Self { self }
    var dpi: CGFloat { self == .standard ? 150 : 300 }
}

nonisolated enum PDFJPEGQuality: String, CaseIterable, Identifiable, Sendable {
    case standard = "Standard", high = "High"
    var id: Self { self }
    var value: Double { self == .standard ? 0.85 : 0.95 }
}

nonisolated enum PDFImageExporter {
    static let maximumPages = 200
    static let maximumSide: CGFloat = 4096
    static let maximumPixels: CGFloat = 12_000_000

    struct Result: Sendable {
        let urls: [URL]
        let bytes: Int64
        let scaledDown: Bool
        let preview: CGImage
    }

    static func parseRange(_ text: String, pageCount: Int) throws -> [Int] {
        guard text.utf8.count <= 4096 else { throw PDFImageExportError.range }
        var pages = Set<Int>()
        for component in text.split(separator: ",", omittingEmptySubsequences: false) {
            let parts = component.split(separator: "-", omittingEmptySubsequences: false)
            func number(_ part: Substring) -> Int? {
                let token = part.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !token.isEmpty, token.utf8.allSatisfy({ (48...57).contains($0) }),
                      let value = Int(token), (1...max(1, pageCount)).contains(value), value <= pageCount else { return nil }
                return value
            }
            guard (1...2).contains(parts.count), let start = parts.first.flatMap(number),
                  let end = parts.last.flatMap(number), start <= end else { throw PDFImageExportError.range }
            guard end - start < maximumPages else { throw PDFImageExportError.pageLimit }
            pages.formUnion((start - 1)..<end)
            guard pages.count <= maximumPages else { throw PDFImageExportError.pageLimit }
        }
        guard !pages.isEmpty else { throw PDFImageExportError.range }
        return pages.sorted()
    }

    static func filename(_ name: String, page: Int, pageCount: Int, format: PDFImageFormat) -> String {
        let invalid = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:*?\"<>|"))
        let safe = String(name.unicodeScalars.prefix(48).map { invalid.contains($0) ? "-" : String($0) }.joined())
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        let number = String(page)
        let padded = String(repeating: "0", count: max(0, String(pageCount).count - number.count)) + number
        return "\(safe.isEmpty ? "Document" : safe) - Page \(padded).\(format.fileExtension)"
    }

    static func dimensions(_ points: CGSize, size: PDFImageSize) throws -> (width: Int, height: Int, scaledDown: Bool) {
        guard points.width.isFinite, points.height.isFinite, points.width > 0, points.height > 0 else {
            throw PDFProcessingError.invalid
        }
        let requestedScale = size.dpi / 72
        let scale = min(requestedScale, maximumSide / max(points.width, points.height),
                        sqrt(maximumPixels) / sqrt(points.width) / sqrt(points.height))
        func pixels(_ length: CGFloat) -> Int {
            max(1, Int(min(maximumSide, (length * scale).rounded(.down))))
        }
        return (pixels(points.width), pixels(points.height), scale < requestedScale)
    }

    @MainActor static func open(_ data: Data) throws -> PDFDocument {
        guard let document = PDFDocument(data: data) else { throw PDFProcessingError.invalid }
        guard !document.isLocked else { throw PDFImageExportError.locked }
        guard document.pageCount > 0 else { throw PDFProcessingError.invalid }
        return document
    }

    static func render(_ page: PDFPage, size: PDFImageSize) throws -> (CGImage, Bool) {
        let crop = page.bounds(for: .cropBox)
        let points = page.rotation % 180 != 0 ? CGSize(width: crop.height, height: crop.width) : crop.size
        let pixels = try dimensions(points, size: size)
        guard let context = CGContext(data: nil, width: pixels.width, height: pixels.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw PDFImageExportError.write }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height))
        context.scaleBy(x: CGFloat(pixels.width) / points.width, y: CGFloat(pixels.height) / points.height)
        // PDFKit applies the crop offset and rotation and draws visible annotation appearances.
        page.draw(with: .cropBox, to: context)
        guard let image = context.makeImage() else { throw PDFImageExportError.write }
        return (image, pixels.scaledDown)
    }

    static func export(name: String, pageCount: Int, indices: [Int], format: PDFImageFormat,
                       size: PDFImageSize, quality: PDFJPEGQuality, root: URL = DocumentExporter.exportRoot,
                       renderPage: @escaping @MainActor @Sendable (Int, PDFImageSize) throws -> (CGImage, Bool),
                       progress: @escaping @MainActor @Sendable (Int, Int) -> Void) async throws -> Result {
        guard indices.count <= maximumPages else { throw PDFImageExportError.pageLimit }
        let pages = Set(indices).sorted()
        guard let first = pages.first, let last = pages.last, first >= 0, last < pageCount else { throw PDFImageExportError.range }
        try Task.checkCancellation()
        let directory = try DocumentExporter.makeExportDirectory(in: root)
        func destination(_ index: Int) -> URL {
            directory.appendingPathComponent(filename(name, page: index + 1, pageCount: pageCount, format: format))
        }
        do {
            var urls: [URL] = []
            var bytes: Int64 = 0
            var scaledDown = false
            for (offset, index) in pages.enumerated() {
                try Task.checkCancellation()
                await progress(offset + 1, pages.count)
                try Task.checkCancellation()
                let url = destination(index)
                let (image, scaled) = try await renderPage(index, size)
                try Task.checkCancellation()
                bytes += try autoreleasepool {
                    guard let output = CGImageDestinationCreateWithURL(url as CFURL, format.type.identifier as CFString, 1, nil) else {
                        throw PDFImageExportError.write
                    }
                    let options = format == .jpeg ? [kCGImageDestinationLossyCompressionQuality: quality.value] as CFDictionary : nil
                    CGImageDestinationAddImage(output, image, options)
                    guard CGImageDestinationFinalize(output) else { throw PDFImageExportError.write }
                    return Int64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
                }
                urls.append(url)
                scaledDown = scaledDown || scaled
            }
            try Task.checkCancellation()
            let preview = try autoreleasepool {
                guard let source = CGImageSourceCreateWithURL(destination(first) as CFURL, nil),
                      let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceThumbnailMaxPixelSize: 800
                      ] as CFDictionary) else { throw PDFImageExportError.write }
                return preview
            }
            return Result(urls: urls, bytes: bytes, scaledDown: scaledDown, preview: preview)
        } catch {
            DocumentExporter.removeExport(at: destination(first), root: root)
            throw error
        }
    }
}
