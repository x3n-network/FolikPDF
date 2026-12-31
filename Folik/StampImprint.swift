import PDFKit
import UIKit

/// A single portable ink annotation. The frame and lettering share the same
/// local coordinates so moving, resizing and undo keep the imprint together.
@MainActor
enum StampImprint {
    static func make(_ label: String, preset: AnnotationStamp?, bounds: CGRect) -> PDFAnnotation {
        let mark = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        mark.userName = "Folik Stamp"
        mark.contents = label
        switch label {
        case "PAID", "APPROVED": mark.color = UIColor(red: 0.02, green: 0.43, blue: 0.31, alpha: 1)
        case "CONFIDENTIAL": mark.color = UIColor(red: 0.76, green: 0.12, blue: 0.16, alpha: 1)
        case "FINAL": mark.color = UIColor(red: 0.34, green: 0.19, blue: 0.59, alpha: 1)
        default: mark.color = preset?.color ?? FolikTheme.annotationBlue
        }
        let border = PDFBorder()
        border.lineWidth = 0.85
        mark.border = border
        let width = bounds.width - 10
        let height = bounds.height - 21
        let transform = CGAffineTransform(translationX: bounds.width / 2, y: bounds.height / 2)
            .rotated(by: 0.075)
        func stroke(_ points: [CGPoint]) {
            guard let first = points.first else { return }
            let path = UIBezierPath()
            path.move(to: first.applying(transform))
            for point in points.dropFirst() { path.addLine(to: point.applying(transform)) }
            mark.add(path)
        }
        for inset: CGFloat in [0, 0.65, 1.3, 3.6] {
            let x = width / 2 - inset, y = height / 2 - inset
            let cut: CGFloat = 2
            stroke([CGPoint(x: -x + cut, y: y), CGPoint(x: x - cut, y: y),
                    CGPoint(x: x, y: y - cut), CGPoint(x: x, y: -y + cut),
                    CGPoint(x: x - cut, y: -y), CGPoint(x: -x + cut, y: -y),
                    CGPoint(x: -x, y: -y + cut), CGPoint(x: -x, y: y - cut),
                    CGPoint(x: -x + cut, y: y)])
        }
        // Scan a bounded glyph mask into short vector strokes. No font or
        // external appearance resource is required in the recipient's viewer.
        let w = Int((width - 18) * 2), h = Int((height - 10) * 2)
        guard w > 0, h > 0, let mask = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let pixels = mask.data?.assumingMemoryBound(to: UInt8.self) else { return mark }
        mask.translateBy(x: CGFloat(w)/2, y: CGFloat(h)/2)
        mask.scaleBy(x: 2, y: -2)
        UIGraphicsPushContext(mask)
        let parts = label.components(separatedBy: " · ")
        let rows = parts.count == 2 ? parts : [label]
        for (i, text) in rows.enumerated() {
            let pt: CGFloat = rows.count == 1 ? 26 : (i == 0 ? 17 : 12)
            let font = UIFont(name: "AvenirNextCondensed-Heavy", size: pt) ?? UIFont.boldSystemFont(ofSize: pt)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .kern: 1.3, .foregroundColor: UIColor.white]
            let size = (text as NSString).size(withAttributes: attrs)
            mask.saveGState()
            if rows.count == 2 { mask.translateBy(x: 0, y: i == 0 ? -7 : 9) }
            let scale = min(1, CGFloat(w) / (2 * max(1, size.width)))
            mask.scaleBy(x: scale, y: scale)
            (text as NSString).draw(at: CGPoint(x: -size.width/2, y: -size.height/2), withAttributes: attrs)
            mask.restoreGState()
        }
        UIGraphicsPopContext()
        for y in 0..<h {
            var start: Int?
            for x in 0...w {
                if x < w && pixels[y*w+x] > 125 {
                    if start == nil { start = x }
                } else if let left = start {
                    let line = (CGFloat(h)/2 - CGFloat(y) - 0.5) / 2
                    stroke([CGPoint(x: CGFloat(left)/2 - CGFloat(w)/4 + 0.2, y: line),
                            CGPoint(x: CGFloat(x)/2 - CGFloat(w)/4 - 0.2, y: line)])
                    start = nil
                }
            }
        }
        return mark
    }
}
