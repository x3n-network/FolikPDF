import PDFKit
import UIKit
import ImageIO

nonisolated struct PageOverlay: Sendable {
    enum Kind: Sendable { case none, text, image }
    enum Failure: LocalizedError {
        case cover, protected, image, empty, geometry, range
        var errorDescription: String? {
            switch self {
            case .cover: "Include a page after the cover or turn off Skip cover."
            case .protected: "Use an unencrypted PDF that allows copying, printing and editing."
            case .image: "Choose a readable image up to 25 MB."
            case .empty: "Add a watermark, header, footer or page numbers."
            case .geometry: "Couldn’t preserve the page layout. No copy was exported."
            case .range: "Enter valid pages, like 1-3, 5. Select up to 200 pages or leave blank for all."
            }
        }
    }

    var kind = Kind.text
    var text = "DRAFT"
    var image: Data?
    var rotation = -35.0
    var opacity = 0.25
    var header = ""
    var footer = ""
    var numbered = false
    var range = ""
    enum Format: String, CaseIterable, Sendable {
        case digits = "1", page = "Page 1", total = "Page 1 of 12"
    }
    enum Position: String, CaseIterable, Sendable {
        case topLeft = "Top left", topCenter = "Top center", topRight = "Top right"
        case bottomLeft = "Bottom left", bottomCenter = "Bottom center", bottomRight = "Bottom right"

        var top: Bool { self == .topLeft || self == .topCenter || self == .topRight }
    }
    enum Ink: String, CaseIterable, Sendable {
        case black, gray, blue, red, white
        var color: UIColor {
            switch self {
            case .black: .black
            case .gray: .darkGray
            case .blue: .blue
            case .red: .red
            case .white: .white
            }
        }
    }
    var skipCover = false
    var start: Int?
    var format = Format.total
    var position = Position.bottomCenter
    var numberSize = 12
    var ink = Ink.black

    func number(at index: Int, selected: IndexSet, count: Int) -> String {
        guard numbered, selected.contains(index), !(skipCover && index == 0) else { return "" }
        var value = index + 1
        var last = count
        if start != nil || skipCover {
            let first = min(9999, max(1, start ?? 1))
            let cover = skipCover && selected.contains(0) ? 1 : 0
            value = first + selected.count(in: 0..<index) - cover
            last = first + selected.count - cover - 1
        }
        switch format {
        case .digits: return "\(value)"
        case .page: return "Page \(value)"
        case .total: return "Page \(value) of \(last)"
        }
    }

    static func permitted(_ doc: PDFDocument) -> Bool {
        !doc.isLocked && !doc.isEncrypted && doc.allowsCopying && doc.allowsPrinting && doc.allowsDocumentChanges
    }

    func selection(count: Int) throws -> IndexSet {
        guard count > 0 else { throw Failure.geometry }
        let trim = CharacterSet.whitespacesAndNewlines
        if kind == .image && image == nil { throw Failure.image }
        if kind == .text && text.trimmingCharacters(in: trim).isEmpty { throw Failure.empty }
        if kind == .none && !numbered && (header + footer).trimmingCharacters(in: trim).isEmpty { throw Failure.empty }
        var pages = IndexSet(integersIn: 0..<count)
        if !range.trimmingCharacters(in: trim).isEmpty {
            guard let indices = try? PDFImageExporter.parseRange(range, pageCount: count) else { throw Failure.range }
            pages = IndexSet(indices)
        }
        if numbered && skipCover && pages.last == 0 { throw Failure.cover }
        return pages
    }

    private func logo() throws -> UIImage? {
        guard kind == .image else { return nil }
        guard let image, image.count <= 25_000_000,
              let source = CGImageSourceCreateWithData(image as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2048
              ] as CFDictionary) else { throw Failure.image }
        return UIImage(cgImage: thumbnail)
    }

    // Work exclusively on a private snapshot. Never rewrite or rotate the reader's pages.
    func export(_ bytes: Data, name: String) throws -> URL {
        guard let source = PDFDocument(data: bytes), Self.permitted(source) else { throw Failure.protected }
        let selected = try selection(count: source.pageCount)
        let logo = try logo()
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: nil, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        do {
            defer { context.closePDF() }
            for index in 0..<source.pageCount {
                try Task.checkCancellation()
                try autoreleasepool {
                    guard let page = source.page(at: index), let ref = page.pageRef else { throw Failure.geometry }
                    var boxes = [String: NSData]()
                    for (key, box) in Self.boxes {
                        var rect = ref.getBoxRect(box)
                        guard !rect.isEmpty, !rect.isInfinite, rect.width.isFinite, rect.height.isFinite else { throw Failure.geometry }
                        boxes[key as String] = NSData(bytes: &rect, length: MemoryLayout<CGRect>.size)
                    }
                    context.beginPDFPage(boxes as CFDictionary)
                    defer { context.endPDFPage() }
                    // PDFPage.draw produces upright, zero-origin output. Map that back into raw PDF space.
                    func upright(_ box: CGPDFBox) -> CGRect {
                        let size = ref.getBoxRect(box).size
                        return CGRect(origin: .zero, size: page.rotation % 180 == 0 ? size : CGSize(width: size.height, height: size.width))
                    }
                    context.saveGState()
                    context.concatenate(ref.getDrawingTransform(.mediaBox, rect: upright(.mediaBox), rotate: 0, preserveAspectRatio: true).inverted())
                    page.draw(with: .mediaBox, to: context)
                    context.restoreGState()
                    if selected.contains(index) {
                        let crop = upright(.cropBox)
                        context.concatenate(ref.getDrawingTransform(.cropBox, rect: crop, rotate: 0, preserveAspectRatio: true).inverted())
                        context.translateBy(x: 0, y: crop.height)
                        context.scaleBy(x: 1, y: -1)
                        draw(in: crop, context: context, logo: logo, number: number(at: index, selected: selected, count: source.pageCount))
                    }
                }
            }
        }
        guard let copy = PDFDocument(data: data as Data), copy.pageCount == source.pageCount else { throw Failure.geometry }
        for index in 0..<copy.pageCount {
            guard let page = copy.page(at: index), let original = source.page(at: index) else { throw Failure.geometry }
            page.rotation = original.rotation
        }
        try Task.checkCancellation()
        let folder = try DocumentExporter.makeExportDirectory(in: DocumentExporter.exportRoot)
        let url = folder.appendingPathComponent(String(name.replacingOccurrences(of: "/", with: "-").prefix(40)) + " - Marked Copy.pdf")
        do {
            guard copy.write(to: url), let reopened = PDFDocument(url: url), reopened.pageCount == source.pageCount else { throw Failure.geometry }
            for index in 0..<source.pageCount {
                try Task.checkCancellation()
                guard let a = source.page(at: index)?.pageRef, let b = reopened.page(at: index)?.pageRef,
                      a.rotationAngle == b.rotationAngle,
                      Self.boxes.allSatisfy({ a.getBoxRect($0.1) == b.getBoxRect($0.1) }) else { throw Failure.geometry }
            }
            return url
        } catch {
            DocumentExporter.removeExport(at: url)
            throw error
        }
    }

    private static var boxes: [(CFString, CGPDFBox)] {
        [(kCGPDFContextMediaBox, .mediaBox), (kCGPDFContextCropBox, .cropBox), (kCGPDFContextTrimBox, .trimBox),
         (kCGPDFContextBleedBox, .bleedBox), (kCGPDFContextArtBox, .artBox)]
    }

    func livePreview(page: PDFPage, number: String) throws -> UIImage {
        let size = page.bounds(for: .cropBox).size
        let crop = CGRect(origin: .zero, size: page.rotation % 180 == 0 ? size : CGSize(width: size.height, height: size.width))
        guard !crop.isEmpty, crop.width.isFinite, crop.height.isFinite else { throw Failure.geometry }
        let scale = 900 / max(crop.width, crop.height)
        let style = UIGraphicsImageRendererFormat()
        style.scale = 1
        let logo = try logo()
        return UIGraphicsImageRenderer(size: CGSize(width: max(1, crop.width * scale), height: max(1, crop.height * scale)), format: style).image { renderer in
            let context = renderer.cgContext
            context.scaleBy(x: scale, y: scale)
            context.setFillColor(UIColor.white.cgColor)
            context.fill(crop)
            context.saveGState()
            context.translateBy(x: 0, y: crop.height)
            context.scaleBy(x: 1, y: -1)
            page.draw(with: .cropBox, to: context)
            context.restoreGState()
            draw(in: crop, context: context, logo: logo, number: number)
        }
    }

    private func draw(in rect: CGRect, context: CGContext, logo: UIImage?, number: String) {
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }
        context.clip(to: rect)
        func label(_ string: String, mark: Bool = false) -> NSAttributedString {
            NSAttributedString(string: string, attributes: [
                .font: UIFont.boldSystemFont(ofSize: mark ? 72 : 12),
                .foregroundColor: mark ? UIColor(red: 0.12, green: 0.27, blue: 0.65, alpha: 1) : UIColor.black
            ])
        }
        if kind != .none {
            let stamp = label(text, mark: true)
            let size = logo?.size ?? stamp.size()
            let angle = CGFloat(rotation * .pi / 180)
            let box = CGRect(origin: .zero, size: size).applying(CGAffineTransform(rotationAngle: angle))
            let scale = min(rect.width * 0.78 / max(1, box.width), rect.height * 0.64 / max(1, box.height))
            context.saveGState()
            context.translateBy(x: rect.midX, y: rect.midY)
            context.rotate(by: angle)
            context.scaleBy(x: scale, y: scale)
            let origin = CGPoint(x: -size.width / 2, y: -size.height / 2)
            if let logo {
                logo.draw(at: origin, blendMode: .normal, alpha: opacity)
            } else {
                context.setAlpha(opacity)
                stamp.draw(at: origin)
            }
            context.restoreGState()
        }
        let margin = min(24, rect.height * 0.06)
        for (string, top) in [(header, true), (footer, false)] where !string.isEmpty {
            let y = top ? margin : rect.height - margin
            let line = label(string)
            let size = line.size()
            let scale = min(1, rect.width * 0.9 / max(1, size.width), margin / max(1, size.height))
            context.saveGState()
            context.translateBy(x: rect.midX, y: y)
            context.scaleBy(x: scale, y: scale)
            line.draw(at: CGPoint(x: -size.width / 2, y: -size.height / 2))
            context.restoreGState()
        }

        guard !number.isEmpty else { return }
        let line = NSAttributedString(string: number, attributes: [
            .font: UIFont.boldSystemFont(ofSize: CGFloat(numberSize)), .foregroundColor: ink.color
        ])
        let size = line.size()
        let scale = min(1, rect.width * 0.9 / size.width, rect.height * 0.12 / size.height)
        let width = size.width * scale
        let x: CGFloat = switch position {
        case .topLeft, .bottomLeft: rect.width * 0.05
        case .topRight, .bottomRight: rect.width * 0.95 - width
        default: rect.midX - width / 2
        }
        let height = size.height * scale
        let offset = (position.top ? header : footer).isEmpty ? max(margin, height * 0.65) : margin * 1.7 + height / 2
        context.translateBy(x: x, y: (position.top ? offset : rect.height - offset) - height / 2)
        context.scaleBy(x: scale, y: scale)
        line.draw(at: .zero)
    }
}
