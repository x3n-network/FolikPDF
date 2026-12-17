import Foundation
import PDFKit
import Vision

nonisolated struct FormFieldSuggestion: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let pageIndex: Int
    var kind: FormFieldPlacementKind
    var label: String
    var bounds: CGRect
    let reason: String
    var tapTextSize: Int?
    var tapInk: Ink?
    var tapAlignment: Alignment?

    enum Ink: String, Codable, CaseIterable, Sendable {
        case black = "Black", blue = "Blue", navy = "Dark blue"
    }

    enum Alignment: String, Codable, CaseIterable, Sendable {
        case left = "Left", center = "Center", right = "Right"
    }

    init(
        id: UUID = UUID(),
        pageIndex: Int,
        kind: FormFieldPlacementKind,
        label: String,
        bounds: CGRect,
        reason: String
    ) {
        self.id = id
        self.pageIndex = pageIndex
        self.kind = kind
        self.label = label
        self.bounds = bounds
        self.reason = reason
    }
}

nonisolated enum FormFieldSuggestionEngine {
    static let maximumSuggestions = 200

    static func suggestions(in data: Data) async throws -> [FormFieldSuggestion] {
        let worker = Task.detached(priority: .userInitiated) { () throws -> [FormFieldSuggestion] in
            let document = try PDFProcessing.document(data)
            var suggestions: [FormFieldSuggestion] = []

            for pageIndex in 0..<document.pageCount {
                try Task.checkCancellation()
                guard let page = document.page(at: pageIndex), let pageRef = page.pageRef else {
                    throw PDFProcessingError.invalid
                }
                // The bitmap is display-oriented; never place upright annotations in a rotated coordinate space.
                guard page.rotation % 360 == 0 else { continue }
                let image = try PDFProcessing.bitmap(pageRef, dpi: 120)
                async let recognizedLines = ScannedPDFWriter.recognizeText(in: image)
                let normalizedRectangles = try detectedRectangles(in: image)
                let lines = try await recognizedLines
                try Task.checkCancellation()

                let pageBounds = page.bounds(for: .cropBox)
                let marks = printedMarks(image, page: pageBounds)
                let rectangles = marks.boxes + normalizedRectangles.map { pageRect($0, in: pageBounds) }
                    .filter { $0.width <= 42 && $0.height <= 42 }
                let existingWidgets = page.annotations
                    .filter { $0.shouldDisplay || $0.type?.lowercased() == "widget" }
                    .map(\.bounds)
                suggestions.append(contentsOf: inferSuggestions(
                    pageIndex: pageIndex,
                    pageBounds: pageBounds,
                    lines: lines,
                    rectangleBounds: rectangles,
                    rules: marks.rules, emptyBoxes: marks.boxes, existingWidgetBounds: existingWidgets + marks.occupied
                ))
                if suggestions.count >= maximumSuggestions {
                    return Array(suggestions.prefix(maximumSuggestions))
                }
            }
            return suggestions
        }
        return try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
    }

    static func inferSuggestions(
        pageIndex: Int,
        pageBounds: CGRect,
        lines: [ScannedPDFWriter.RecognizedLine],
        rectangleBounds: [CGRect],
        rules: [CGRect] = [],
        emptyBoxes: [CGRect] = [],
        existingWidgetBounds: [CGRect] = []
    ) -> [FormFieldSuggestion] {
        let pageLines = lines.compactMap { line -> (text: String, bounds: CGRect)? in
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanedLabel(text).isEmpty else { return nil }
            return (text, pageRect(line.normalizedBounds, in: pageBounds))
        }
        var candidates: [FormFieldSuggestion] = []

        for rectangle in rectangleBounds {
            let bounds = rectangle.standardized.intersection(pageBounds)
            guard isUsable(bounds),
                  !substantiallyOverlaps(bounds, any: existingWidgetBounds) else { continue }
            let aspect = bounds.width / max(1, bounds.height)
            let kind: FormFieldPlacementKind
            if (0.72...1.38).contains(aspect), (8...42).contains(bounds.width), (8...42).contains(bounds.height) {
                kind = .checkbox
            } else if aspect >= 2, (14...78).contains(bounds.height), bounds.width >= 64 {
                kind = bounds.height >= 58 ? .multilineText : .text
            } else {
                continue
            }
            // Vision can include the empty square in the OCR line (e.g. “• Agree”).
            let merged = pageLines.first { kind == .checkbox && abs($0.bounds.minX - bounds.minX) < 4 &&
                abs($0.bounds.midY - bounds.midY) < 5 && $0.bounds.maxX > bounds.maxX + 10 }
            // At small sizes a capital D can also have a clear interior.
            if kind == .checkbox, min(bounds.width, bounds.height) < 10,
               let merged, merged.text.first?.isLetter == true { continue }
            guard emptyBoxes.contains(rectangle) || !substantiallyOverlaps(bounds, any: pageLines.map(\.bounds)) else { continue }
            let nearby = merged ?? nearestLabel(to: bounds, kind: kind, lines: pageLines)
            if kind == .checkbox, nearby == nil, !emptyBoxes.contains(rectangle) || bounds.width < 15 { continue }
            let label = nearby.map { cleanedLabel($0.text) } ?? (kind == .checkbox ? "Checkbox" : "Field")
            let inferredKind = kind == .checkbox ? kind : inferredKind(for: label, fallback: kind)
            appendIfDistinct(FormFieldSuggestion(
                pageIndex: pageIndex,
                kind: inferredKind,
                label: label,
                bounds: bounds,
                reason: kind == .checkbox ? "Detected checkbox" : "Detected box"
            ), to: &candidates, existingWidgetBounds: existingWidgetBounds)
        }

        // Prefer the measured span, not the standard field width inferred from a label.
        for rule in rules {
            let captions = pageLines.filter {
                (-2...6).contains(rule.minY - $0.bounds.maxY) &&
                $0.bounds.minX >= rule.minX - 5 && $0.bounds.minX < rule.maxX - 20 && isLikelyFieldLabel($0.text)
            }.sorted { $0.bounds.minX < $1.bounds.minX }
            let left = pageLines.filter {
                (-2...14).contains($0.bounds.midY - rule.maxY) &&
                (-16...(isLikelyFieldLabel($0.text) ? 85 : 32)).contains(rule.minX - $0.bounds.maxX)
            }.max { $0.bounds.maxX < $1.bounds.maxX }
            let labels = captions.isEmpty ? [left].compactMap { $0 } : captions
            for (index, line) in labels.enumerated() {
                let label = cleanedLabel(line.text)
                let kind = inferredKind(for: label, fallback: .text)
                let x = captions.isEmpty ? max(rule.minX, line.bounds.maxX + 1) : (index == 0 ? rule.minX : line.bounds.minX)
                var end = index + 1 < labels.count ? labels[index + 1].bounds.minX - 4 : rule.maxX
                // OCR frequently includes several points of underline in the next label.
                for next in pageLines where abs(next.bounds.midY - rule.maxY) < 12 &&
                    abs(next.bounds.minX - end) <= 12 {
                    end = min(end, next.bounds.minX - 1)
                }
                var bounds = CGRect(x: x, y: rule.maxY, width: end - x, height: kind == .signature ? 36 : 22)
                guard end - x >= 24 else { continue }
                for other in pageLines where bounds.insetBy(dx: 2, dy: 2).intersects(other.bounds) {
                    bounds.size.height = min(bounds.height, other.bounds.minY - bounds.minY - 1)
                }
                guard bounds.size.height >= 12, pageBounds.contains(bounds) else { continue }
                appendIfDistinct(FormFieldSuggestion(pageIndex: pageIndex, kind: kind, label: label,
                    bounds: bounds, reason: "Writing line"), to: &candidates, existingWidgetBounds: existingWidgetBounds)
            }
        }

        for line in pageLines where isLikelyFieldLabel(line.text) {
            guard !rules.contains(where: {
                $0.width > 60 && $0.minX <= line.bounds.midX && $0.maxX >= line.bounds.midX &&
                (0...36).contains(line.bounds.minY - $0.maxY)
            }), !rules.contains(where: {
                abs($0.minY - line.bounds.maxY) < 7 && line.bounds.midX >= $0.minX && line.bounds.midX <= $0.maxX
            }), rules.isEmpty || isLikelyFieldLabel(cleanedLabel(line.text)) else { continue }
            let kind = inferredKind(for: line.text, fallback: .text)
            guard let bounds = proposedBounds(for: kind, after: line.bounds, in: pageBounds) else { continue }
            let label = cleanedLabel(line.text)
            guard !rules.contains(where: { bounds.intersects($0) }),
                  !pageLines.contains(where: { bounds.intersects($0.bounds) }) else { continue }
            guard !candidates.contains(where: {
                $0.label.localizedCaseInsensitiveCompare(label) == .orderedSame &&
                $0.bounds.insetBy(dx: -36, dy: -36).intersects(bounds)
            }) else { continue }
            appendIfDistinct(FormFieldSuggestion(
                pageIndex: pageIndex,
                kind: kind,
                label: label,
                bounds: bounds,
                reason: "Recognized label"
            ), to: &candidates, existingWidgetBounds: existingWidgetBounds)
        }

        return candidates
            .sorted {
                if abs($0.bounds.midY - $1.bounds.midY) > 4 { return $0.bounds.midY > $1.bounds.midY }
                return $0.bounds.minX < $1.bounds.minX
            }
            .prefix(maximumSuggestions)
            .map { $0 }
    }

    // PDFProcessing.bitmap supplies 8-bit RGBX rows, top first. Pair horizontal edges
    // only when both sides are present; a pair of writing lines is not a box.
    private static func printedMarks(_ image: CGImage, page: CGRect) -> (rules: [CGRect], boxes: [CGRect], occupied: [CGRect]) {
        guard image.bitsPerPixel == 32, let data = image.dataProvider?.data,
              let pixels = CFDataGetBytePtr(data) else { return ([], [], []) }
        let sx = page.width / CGFloat(image.width), sy = page.height / CGFloat(image.height)
        func dark(_ x: Int, _ y: Int) -> Bool {
            let index = y * image.bytesPerRow + 4 * x
            return Int(pixels[index]) + Int(pixels[index+1]) + Int(pixels[index+2]) < 655
        }
        var runs: [CGRect] = []
        for y in 0..<image.height {
            if Task.isCancelled { return ([], [], []) }
            var start = 0
            for x in 0...image.width where x == image.width || !dark(x, y) {
                // Bridge the tiny breaks between adjacent printed underscores.
                if x < image.width - 2, x - start >= 3, dark(x + 1, y) || dark(x + 2, y) { continue }
                if CGFloat(x - start) * sx >= 8 {
                    let row = CGRect(x: start, y: y, width: x - start, height: 1)
                    if let index = runs.indices.suffix(24).last(where: {
                        runs[$0].maxY == row.minY && abs(runs[$0].minX - row.minX) < 3 && abs(runs[$0].maxX - row.maxX) < 3
                    }) { runs[index] = runs[index].union(row) }
                    else if runs.count < 2000 { runs.append(row) }
                }
                start = x + 1
            }
        }
        func convert(_ rect: CGRect) -> CGRect {
            CGRect(x: page.minX + rect.minX * sx, y: page.maxY - rect.maxY * sy,
                   width: rect.width * sx, height: rect.height * sy)
        }
        var boxes: [CGRect] = [], rules: [CGRect] = [], filled: [CGRect] = []
        var paired = Set<Int>()
        for (index, top) in runs.enumerated() where top.height * sy <= 3 {
            for j in runs.indices.dropFirst(index + 1) {
                let bottom = runs[j]
                if (bottom.minY - top.minY) * sy > 110 { break }
                guard (bottom.minY - top.minY) * sy > 6.5, abs(top.minX - bottom.minX) <= 3,
                      abs(top.maxX - bottom.maxX) <= 3 else { continue }
                guard bottom.minY > top.maxY else { continue }
                let rows = Int(top.maxY)..<Int(bottom.minY)
                let sides = rows.filter { y in
                    (max(0, Int(top.minX) - 2)...min(image.width - 1, Int(top.minX) + 3)).contains { dark($0, y) } &&
                    (max(0, Int(top.maxX) - 4)...min(image.width - 1, Int(top.maxX) + 1)).contains { dark($0, y) }
                }
                guard sides.count * 5 >= rows.count * 4 else { continue }
                // Continuous vertical dividers split a row into independent cells.
                var edges = [Int(top.minX)]
                for x in Int(top.minX)..<Int(top.maxX) where x - edges.last! > 5 {
                    if rows.filter({ dark(x, $0) }).count * 5 >= rows.count * 4 { edges.append(x) }
                }
                if Int(top.maxX) - edges.last! <= 5 { edges.removeLast() }
                edges.append(Int(top.maxX))
                for (left, right) in zip(edges, edges.dropFirst()) {
                    let box = CGRect(x: CGFloat(left), y: top.minY, width: CGFloat(right - left), height: bottom.maxY - top.minY)
                    let inset = max(2, min(Int(ceil(3.25 / sx)), Int(min(box.width, box.height) * 0.32)))
                    guard box.width > CGFloat(inset * 2), box.height > CGFloat(inset * 2) else { continue }
                    let interior = box.insetBy(dx: CGFloat(inset), dy: CGFloat(inset))
                    let occupied = (Int(interior.minY)..<Int(interior.maxY)).contains { y in
                        (Int(interior.minX)..<Int(interior.maxX)).contains { dark($0, y) }
                    }
                    if occupied { filled.append(convert(box)) } else { boxes.append(convert(box)) }
                }
                paired.formUnion([index, j])
                break
            }
            let rect = convert(top)
            if !paired.contains(index), rect.width >= 32, rect.width < page.width * 0.95 { rules.append(rect) }
        }
        return (rules, boxes, filled)
    }

    private static func detectedRectangles(in image: CGImage) throws -> [CGRect] {
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 100
        request.minimumAspectRatio = 0.05
        request.maximumAspectRatio = 1
        request.minimumSize = 0.005
        request.minimumConfidence = 0.3
        request.quadratureTolerance = 30
        let handler = VNImageRequestHandler(cgImage: image)
        try handler.perform([request])
        return (request.results ?? []).map(\.boundingBox)
    }

    private static func pageRect(_ normalized: CGRect, in pageBounds: CGRect) -> CGRect {
        CGRect(
            x: pageBounds.minX + normalized.minX * pageBounds.width,
            y: pageBounds.minY + normalized.minY * pageBounds.height,
            width: normalized.width * pageBounds.width,
            height: normalized.height * pageBounds.height
        ).standardized
    }

    private static func nearestLabel(
        to fieldBounds: CGRect,
        kind: FormFieldPlacementKind,
        lines: [(text: String, bounds: CGRect)]
    ) -> (text: String, bounds: CGRect)? {
        lines.compactMap { line -> (line: (text: String, bounds: CGRect), score: CGFloat)? in
            let verticalDistance = abs(line.bounds.midY - fieldBounds.midY)
            if kind == .checkbox {
                let gap = line.bounds.minX - fieldBounds.maxX
                guard gap >= -4, gap <= 220, verticalDistance <= max(18, fieldBounds.height) else { return nil }
                return (line, gap + verticalDistance * 2)
            }
            let leftGap = fieldBounds.minX - line.bounds.maxX
            if leftGap >= -4, leftGap <= 180, verticalDistance <= max(20, fieldBounds.height) {
                return (line, leftGap + verticalDistance * 2)
            }
            let aboveGap = line.bounds.minY - fieldBounds.maxY
            let horizontalDistance = abs(line.bounds.minX - fieldBounds.minX)
            guard aboveGap >= -4, aboveGap <= 54, horizontalDistance <= 80 else { return nil }
            return (line, aboveGap + horizontalDistance)
        }
        .min(by: { $0.score < $1.score })?
        .line
    }

    private static func proposedBounds(
        for kind: FormFieldPlacementKind,
        after labelBounds: CGRect,
        in pageBounds: CGRect
    ) -> CGRect? {
        let margin: CGFloat = 24
        let desired = kind.defaultSize
        let rightStart = labelBounds.maxX + 10
        let rightWidth = min(desired.width, pageBounds.maxX - margin - rightStart)
        let proposed: CGRect
        if rightWidth >= min(90, desired.width) {
            proposed = CGRect(
                x: rightStart,
                y: labelBounds.midY - desired.height / 2,
                width: rightWidth,
                height: desired.height
            )
        } else {
            let belowY = labelBounds.minY - desired.height - 8
            let width = min(desired.width, pageBounds.maxX - margin - labelBounds.minX)
            guard belowY >= pageBounds.minY + margin, width >= min(90, desired.width) else { return nil }
            proposed = CGRect(x: labelBounds.minX, y: belowY, width: width, height: desired.height)
        }
        return proposed.intersection(pageBounds.insetBy(dx: margin, dy: margin)).standardized
    }

    private static func inferredKind(
        for label: String,
        fallback: FormFieldPlacementKind
    ) -> FormFieldPlacementKind {
        let normalized = label.localizedLowercase
        if normalized.contains("signature") || normalized.contains("sign here") { return .signature }
        if normalized.range(of: #"\bdate\b"#, options: .regularExpression) != nil { return .date }
        if normalized.contains("comments") || normalized.contains("description") || normalized.contains("explain") || normalized.contains("notes") {
            return .multilineText
        }
        return fallback
    }

    private static func isLikelyFieldLabel(_ label: String) -> Bool {
        let normalized = label.localizedLowercase
        guard label.count <= 80, label.split(whereSeparator: \.isWhitespace).count <= 9 else { return false }
        if label.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix(":") { return true }
        let keywords = [
            "name", "address", "email", "phone", "telephone", "date", "signature",
            "initials", "city", "state", "zip", "postal", "company", "title",
            "comments", "description", "notes", "account", "number"
        ]
        return keywords.contains { keyword in
            normalized.range(of: "\\b\(NSRegularExpression.escapedPattern(for: keyword))\\b", options: .regularExpression) != nil
        }
    }

    private static func cleanedLabel(_ source: String) -> String {
        let withoutBlank = source.replacingOccurrences(
            of: #"[_\.]{2,}"#,
            with: "",
            options: .regularExpression
        )
        let trimmed = withoutBlank
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(80))
    }

    private static func appendIfDistinct(
        _ candidate: FormFieldSuggestion,
        to candidates: inout [FormFieldSuggestion],
        existingWidgetBounds: [CGRect]
    ) {
        guard isUsable(candidate.bounds),
              !substantiallyOverlaps(candidate.bounds, any: existingWidgetBounds),
              !substantiallyOverlaps(candidate.bounds, any: candidates.map(\.bounds)) else { return }
        candidates.append(candidate)
    }

    private static func substantiallyOverlaps(_ bounds: CGRect, any others: [CGRect]) -> Bool {
        others.contains { other in
            let intersection = bounds.intersection(other)
            guard !intersection.isNull else { return false }
            let smallerArea = min(bounds.width * bounds.height, other.width * other.height)
            return smallerArea > 0 && intersection.width * intersection.height / smallerArea > 0.45
        }
    }

    private static func isUsable(_ bounds: CGRect) -> Bool {
        bounds.width.isFinite && bounds.height.isFinite && bounds.width >= 8 && bounds.height >= 8
    }
}
