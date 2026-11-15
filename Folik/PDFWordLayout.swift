import Foundation
import PDFKit
import UIKit

/// Offline, bounded reconstruction. Coordinates are points in the rotated crop box.
nonisolated enum PDFWordLayout {
    private static let namespaces = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" xmlns:v=\"urn:schemas-microsoft-com:vml\" xmlns:o=\"urn:schemas-microsoft-com:office:office\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:pic=\"http://schemas.openxmlformats.org/drawingml/2006/picture\""

    static func convert(_ pdf: PDFDocument, mode: WordExportMode, recognizeScans: Bool,
                        progress: @Sendable (Int, Int) async -> Void) async throws -> WordExportResult {
        var xml = Data()
        func append(_ value: String) throws {
            try Task.checkCancellation()
            guard value.utf8.count <= PDFWordExporter.maximumXMLBytes - xml.count else { throw PDFWordExportError.tooLarge }
            xml.append(contentsOf: value.utf8)
        }
        try append("<?xml version=\"1.0\" encoding=\"UTF-8\"?><w:document \(namespaces)><w:body>")
        var images: [(String, Data)] = []
        var imageBytes = 0
        var textBytes = 0
        var recognized = 0
        var empty = 0
        var preview = ""
        var shapeID = 0
        var imageWarnings = Set<String>()
        for index in 0..<pdf.pageCount {
            try Task.checkCancellation()
            guard let page = pdf.page(at: index), let ref = page.pageRef else { throw PDFProcessingError.invalid }
            let bounds = try PDFProcessing.bounds(ref)
            // One tiny anchor paragraph per page, with section properties on the same
            // paragraph, avoids an extra break paragraph spilling onto a blank page.
            var content = ""
            do {
                let text = page.string ?? ""
                guard text.utf8.count <= PDFWordExporter.maximumTextBytes - textBytes else { throw PDFWordExportError.tooLarge }
                textBytes += text.utf8.count
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, recognizeScans {
                    let image = try autoreleasepool { try appearanceBitmap(page) }
                    let lines = try await ScannedPDFWriter.recognizeText(in: image).sorted {
                        if abs($0.normalizedBounds.midY - $1.normalizedBounds.midY) > 0.005 { return $0.normalizedBounds.midY > $1.normalizedBounds.midY }
                        return $0.normalizedBounds.minX < $1.normalizedBounds.minX
                    }
                    if !lines.isEmpty { recognized += 1 }
                    for line in lines {
                        try Task.checkCancellation()
                        guard line.text.utf8.count <= PDFWordExporter.maximumTextBytes - textBytes else { throw PDFWordExportError.tooLarge }
                        textBytes += line.text.utf8.count
                        let r = line.normalizedBounds
                        let rect = CGRect(x: r.minX * bounds.width, y: (1 - r.maxY) * bounds.height,
                                          width: r.width * bounds.width, height: r.height * bounds.height)
                        shapeID += 1
                        let run = try textRun(line.text, attributes: [.font: UIFont.systemFont(ofSize: max(6, rect.height * 0.85))])
                        try addBox(run, rect: rect, id: shapeID, to: &content, usedXML: xml.count)
                        if preview.count < 4000 { preview += String((line.text + "\n").prefix(4000 - preview.count)) }
                    }
                } else if let attributed = page.attributedString {
                    let transform = ref.getDrawingTransform(.cropBox, rect: bounds, rotate: 0, preserveAspectRatio: true)
                    let rotation = ((page.rotation % 360) + 360) % 360
                    // PDFKit's line selections can join two columns across a gutter.
                    // All ranges here index the PAGE's attributed string (UTF-16),
                    // never a line-local string or a search result for repeated text.
                    let source = attributed.string as NSString
                    var cursor = 0
                    while cursor < source.length {
                        try Task.checkCancellation()
                        let remaining = NSRange(location: cursor, length: source.length - cursor)
                        let start = source.rangeOfCharacter(from: .whitespacesAndNewlines.inverted, options: [], range: remaining)
                        guard start.location != NSNotFound else { break }
                        let separator = source.rangeOfCharacter(from: .whitespacesAndNewlines, options: [],
                                                               range: NSRange(location: start.location, length: source.length - start.location))
                        let end = separator.location == NSNotFound ? source.length : separator.location
                        let wordRange = NSRange(location: start.location, length: end - start.location)
                        // Keep horizontal whitespace once for text readers, but do not
                        // let synthetic gutter spaces enlarge a word's geometry.
                        cursor = end
                        while cursor < source.length {
                            try Task.checkCancellation()
                            let character = source.substring(with: NSRange(location: cursor, length: 1))
                            guard character.rangeOfCharacter(from: .whitespaces) != nil else { break }
                            cursor += 1
                        }
                        let textRange = NSRange(location: start.location, length: cursor - start.location)
                        guard let selection = page.selection(for: wordRange) else { continue }
                        let original = selection.bounds(for: page)
                        let transformed = original.applying(transform)
                        guard !original.isEmpty, !original.isNull,
                              !transformed.intersection(bounds).isEmpty,
                              !transformed.intersection(bounds).isNull else { continue }
                        var runs = ""
                        var offset = textRange.location
                        while offset < NSMaxRange(textRange) {
                            try Task.checkCancellation()
                            var effective = NSRange()
                            let attributes = attributed.attributes(at: offset, effectiveRange: &effective)
                            let range = NSIntersectionRange(effective, textRange)
                            let run = try textRun(attributed.attributedSubstring(from: range).string, attributes: attributes)
                            guard run.utf8.count <= PDFWordExporter.maximumXMLBytes - xml.count - content.utf8.count - runs.utf8.count else { throw PDFWordExportError.tooLarge }
                            runs += run
                            offset = NSMaxRange(range)
                        }
                        // Rotate the shape around the transformed center, not its
                        // already-rotated bounding box: a 90° box must not wrap into
                        // a narrow column a few characters wide.
                        let rect = CGRect(x: transformed.midX - original.width / 2,
                                          y: bounds.height - transformed.midY - original.height / 2,
                                          width: original.width, height: original.height)
                        shapeID += 1
                        try addBox(runs, rect: rect, rotation: rotation, id: shapeID, to: &content, usedXML: xml.count)
                    }
                    if preview.count < 4000 { preview += String((text + "\n").prefix(4000 - preview.count)) }
                }
            }
            let hasEditableText = !content.isEmpty
            let extraction = try autoreleasepool { try PDFWordImages.extract(page) }
            imageWarnings.formUnion(extraction.warnings)
            for image in extraction.images {
                try Task.checkCancellation()
                // A scan is not a reconstructed graphic. Keep OCR editable without
                // overlaying the original page photograph over recovered words.
                guard [image.bounds.minX, image.bounds.minY, image.bounds.width, image.bounds.height].allSatisfy(\.isFinite),
                      image.bounds.width > 0, image.bounds.height > 0,
                      image.bounds.minX >= -1, image.bounds.minY >= -1,
                      image.bounds.maxX <= bounds.width + 1, image.bounds.maxY <= bounds.height + 1 else { throw PDFProcessingError.invalid }
                if hasEditableText, image.bounds.width * image.bounds.height >= bounds.width * bounds.height * 0.8 {
                    imageWarnings.insert("A near-full-page scan image was omitted to avoid duplicating or obscuring editable text, including existing OCR layers. Full-page raster graphics are not reconstructed as separate content; individual images within scans may be missing.")
                    continue
                }
                guard image.data.count <= PDFWordExporter.maximumOutputBytes - imageBytes else { throw PDFWordExportError.tooLarge }
                imageBytes += image.data.count
                let id = images.count + 1
                images.append(("image\(id).png", image.data))
                let anchor = imageAnchor(id, bounds: image.bounds)
                guard anchor.utf8.count <= PDFWordExporter.maximumXMLBytes - xml.count - content.utf8.count else { throw PDFWordExportError.tooLarge }
                content += anchor
            }
            if content.isEmpty { empty += 1 }
            let section = sectionXML(bounds.size, nextPage: index < pdf.pageCount - 1)
            let properties = "<w:spacing w:before=\"0\" w:after=\"0\" w:line=\"1\" w:lineRule=\"exact\"/><w:rPr><w:sz w:val=\"2\"/><w:szCs w:val=\"2\"/></w:rPr>"
            if index < pdf.pageCount - 1 {
                try append("<w:p><w:pPr>\(properties)\(section)</w:pPr>\(content)</w:p>")
            } else {
                try append("<w:p><w:pPr>\(properties)</w:pPr>\(content)</w:p>\(section)")
            }
            await progress(index + 1, pdf.pageCount)
            try Task.checkCancellation()
        }
        if empty == pdf.pageCount, images.isEmpty { throw PDFWordExportError.noText }
        try append("</w:body></w:document>")
        let output = try PDFWordExporter.package(document: xml, images: images)
        var warnings: [String]
        do {
            warnings = ["Editable layout uses positioned text boxes with recovered fonts, sizes and colors. Supported individual raster images are embedded as separate Word objects. Vector graphics and unsupported image transforms are not reconstructed; tables become positioned text, not editable tables. Forms and annotations are not reconstructed.",
                        "Reading order, fonts, line positions and spacing may differ. PDFKit font substitution can lose original bold/italic traits; private or variable embedded fonts are unsupported. Missing fonts are substituted; rotated text and complex typography may differ. Review every page against the PDF."]
            if recognized > 0 { warnings.append("On-device OCR recovered text on \(recognized) pages. Recognition can make mistakes; review every recognized page.") }
            if empty > 0 { warnings.append("\(empty) source pages had no recoverable text and remain empty in the Word copy.") }
        }
        warnings.append(contentsOf: imageWarnings.sorted())
        try Task.checkCancellation()
        return WordExportResult(data: output, pageCount: pdf.pageCount, recognizedPageCount: recognized, warnings: warnings, textPreview: String(preview.prefix(4000)))
    }

    /// Draw raw PDF and visible annotation overlays in the SAME crop/rotation transform.
    /// PDFProcessing.bitmap alone omits annotations. Never draw them a second time
    /// through PDFPage.draw, which would duplicate translucent highlights.
    static func appearanceBitmap(_ page: PDFPage) throws -> CGImage {
        try Task.checkCancellation()
        guard let ref = page.pageRef else { throw PDFProcessingError.invalid }
        let bounds = try PDFProcessing.bounds(ref)
        let scale = min(200 / 72.0, 3500 / max(bounds.width, bounds.height))
        let width = max(1, Int(ceil(bounds.width * scale)))
        let height = max(1, Int(ceil(bounds.height * scale)))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw PDFProcessingError.invalid }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: CGFloat(width) / bounds.width, y: CGFloat(height) / bounds.height)
        context.clip(to: bounds)
        context.concatenate(ref.getDrawingTransform(.cropBox, rect: bounds, rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(ref)
        for annotation in page.annotations where annotation.shouldDisplay {
            try Task.checkCancellation()
            context.saveGState()
            annotation.draw(with: .cropBox, in: context)
            context.restoreGState()
        }
        try Task.checkCancellation()
        guard let image = context.makeImage() else { throw PDFProcessingError.invalid }
        return image
    }

    private static func escaped(_ value: String) throws -> String {
        try PDFWordExporter.cleanText(value).replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func textRun(_ text: String, attributes: [NSAttributedString.Key: Any]) throws -> String {
        let font = attributes[.font] as? UIFont ?? UIFont.systemFont(ofSize: 12)
        let size = max(2, min(3276, Int((font.pointSize * 2).rounded())))
        let traits = font.fontDescriptor.symbolicTraits
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 1
        (attributes[.foregroundColor] as? UIColor ?? .black).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let color = String(format: "%02X%02X%02X", Int((max(0, min(1, red)) * 255).rounded()), Int((max(0, min(1, green)) * 255).rounded()), Int((max(0, min(1, blue)) * 255).rounded()))
        let name = try escaped(font.familyName)
        let bold = traits.contains(.traitBold) ? "<w:b/>" : ""
        let italic = traits.contains(.traitItalic) ? "<w:i/>" : ""
        let value = try escaped(text).replacingOccurrences(of: "\t", with: "</w:t><w:tab/><w:t xml:space=\"preserve\">")
            .replacingOccurrences(of: "\n", with: "</w:t><w:br/><w:t xml:space=\"preserve\">")
        return "<w:r><w:rPr><w:rFonts w:ascii=\"\(name)\" w:hAnsi=\"\(name)\" w:eastAsia=\"\(name)\"/><w:sz w:val=\"\(size)\"/><w:color w:val=\"\(color)\"/>\(bold)\(italic)</w:rPr><w:t xml:space=\"preserve\">\(value)</w:t></w:r>"
    }

    private static func addBox(_ runs: String, rect: CGRect, rotation: Int = 0, id: Int, to content: inout String, usedXML: Int) throws {
        try Task.checkCancellation()
        guard id <= 19_000, [rect.minX, rect.minY, rect.width, rect.height].allSatisfy(\.isFinite) else { throw PDFWordExportError.tooLarge }
        // Metric substitution padding is symmetric so rotation preserves the center.
        // Do not wrap trailing spaces or substituted glyphs onto additional lines.
        // Quarter turns use the textbox's vertical flow rather than shape rotation:
        // Word readers may rotate a VML outline without rotating its text.
        let quarterTurn = rotation == 90 || rotation == 270
        let positioned = quarterTurn
            ? CGRect(x: rect.midX - rect.height / 2, y: rect.midY - rect.width / 2, width: rect.height, height: rect.width)
            : rect
        let flow = rotation == 90 ? ";layout-flow:vertical" : (rotation == 270 ? ";layout-flow:vertical;mso-layout-flow-alt:bottom-to-top" : "")
        let style = "position:absolute;margin-left:\(number(positioned.minX - 2))pt;margin-top:\(number(positioned.minY - 2))pt;width:\(number(positioned.width + 4))pt;height:\(number(positioned.height + 4))pt;rotation:\(quarterTurn ? 0 : rotation);mso-position-horizontal-relative:page;mso-position-vertical-relative:page;mso-wrap-style:none"
        let box = "<w:r><w:rPr><w:sz w:val=\"2\"/><w:szCs w:val=\"2\"/></w:rPr><w:pict><v:rect id=\"line\(id)\" style=\"\(style)\" filled=\"f\" stroked=\"f\"><v:textbox inset=\"0,0,0,0\" style=\"mso-wrap-style:none\(flow)\"><w:txbxContent><w:p><w:pPr><w:spacing w:before=\"0\" w:after=\"0\"/></w:pPr>\(runs)</w:p></w:txbxContent></v:textbox></v:rect></w:pict></w:r>"
        guard box.utf8.count <= PDFWordExporter.maximumXMLBytes - usedXML - content.utf8.count else { throw PDFWordExportError.tooLarge }
        content += box
    }

    private static func number(_ value: CGFloat) -> String { String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), Double(value)) }

    private static func sectionXML(_ size: CGSize, nextPage: Bool) -> String {
        "<w:sectPr>\(nextPage ? "<w:type w:val=\"nextPage\"/>" : "")<w:pgSz w:w=\"\(Int((size.width * 20).rounded()))\" w:h=\"\(Int((size.height * 20).rounded()))\"/><w:pgMar w:top=\"0\" w:right=\"0\" w:bottom=\"0\" w:left=\"0\" w:header=\"0\" w:footer=\"0\" w:gutter=\"0\"/></w:sectPr>"
    }

    private static func imageAnchor(_ id: Int, bounds: CGRect) -> String {
        let width = Int((bounds.width * 12700).rounded()), height = Int((bounds.height * 12700).rounded())
        let x = Int((bounds.minX * 12700).rounded()), y = Int((bounds.minY * 12700).rounded())
        return """
        <w:r><w:drawing><wp:anchor distT="0" distB="0" distL="0" distR="0" simplePos="0" relativeHeight="0" behindDoc="1" locked="1" layoutInCell="0" allowOverlap="1"><wp:simplePos x="0" y="0"/><wp:positionH relativeFrom="page"><wp:posOffset>\(x)</wp:posOffset></wp:positionH><wp:positionV relativeFrom="page"><wp:posOffset>\(y)</wp:posOffset></wp:positionV><wp:extent cx="\(width)" cy="\(height)"/><wp:wrapNone/><wp:docPr id="\(id)" name="Source image \(id)"/><wp:cNvGraphicFramePr><a:graphicFrameLocks noChangeAspect="1"/></wp:cNvGraphicFramePr><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic><pic:nvPicPr><pic:cNvPr id="\(id)" name="image\(id).png"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="image\(id)"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(width)" cy="\(height)"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:anchor></w:drawing></w:r>
        """
    }
}
