import CoreGraphics
import Foundation
import PDFKit
import UIKit

enum DocumentExportMode: String, Sendable {
    case original
    case editable
    case flattened
    case borderless

    nonisolated var fileSuffix: String {
        switch self {
        case .original: ""
        case .editable: ""
        case .flattened: " - Flattened Copy"
        case .borderless: " - Clean Copy"
        }
    }
}

nonisolated struct PDFShareOptions: Sendable {
    var name = ""
    var range = ""

    func filename() throws -> String? {
        guard !name.isEmpty else { return nil }
        let filename = try PDFConverter.fileName(name)
        guard filename.utf8.count <= 255 else { throw PDFConversionError.invalidName }
        return filename
    }

    func pages(count: Int) throws -> [Int]? {
        guard !range.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return try PDFImageExporter.parseRange(range, pageCount: count)
    }

    func previewIndex(current: Int, count: Int) throws -> Int {
        if let pages = try pages(count: count) { return pages.firstIndex(of: current) ?? 0 }
        return (0..<count).contains(current) ? current : 0
    }
}

enum DocumentExporter {
    nonisolated static var exportRoot: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Folik Exports", isDirectory: true)
    }

    nonisolated static func export(sourceURL: URL, mode: DocumentExportMode, options: PDFShareOptions = .init(), root: URL = exportRoot) throws -> URL {
        try Task.checkCancellation()
        guard mode != .original else { return sourceURL }
        guard mode != .editable || options.range.isEmpty else { throw PDFImageExportError.range }
        let filename = try options.filename() ?? (sourceURL.deletingPathExtension().lastPathComponent + mode.fileSuffix + ".pdf")
        let manager = FileManager.default
        let directory = try makeExportDirectory(in: root)
        let destination = directory.appendingPathComponent(filename)
        do {
            switch mode {
            case .original: return sourceURL
            case .editable: try manager.copyItem(at: sourceURL, to: destination)
            case .flattened, .borderless:
                try flatten(sourceURL: sourceURL, to: destination, hideBorders: mode == .borderless, options: options)
            }
            try Task.checkCancellation()
            return destination
        } catch {
            try? manager.removeItem(at: directory)
            throw error
        }
    }

    nonisolated static func makeExportDirectory(in root: URL) throws -> URL {
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        return directory
    }

    nonisolated static func removeExportAfterHandoff(at url: URL) {
        Task.detached {
            // Give receiving apps a grace period after the system reports completion.
            try? await Task.sleep(for: .seconds(60))
            removeExport(at: url)
        }
    }

    nonisolated static func removeExport(at url: URL, root: URL = exportRoot) {
        let directory = url.deletingLastPathComponent().standardizedFileURL
        guard UUID(uuidString: directory.lastPathComponent) != nil,
              directory.deletingLastPathComponent() == root.standardizedFileURL,
              (try? directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else { return }
        try? FileManager.default.removeItem(at: directory)
    }

    /// Called once at launch; current-process shares have not been created yet.
    nonisolated static func cleanupExpired(in root: URL = exportRoot, now: Date = Date()) {
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        guard let urls = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys)) else { return }
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: keys), values.isSymbolicLink != true,
                  let modified = values.contentModificationDate, now.timeIntervalSince(modified) > 24 * 60 * 60 else { continue }
            let ownedDirectory = values.isDirectory == true && UUID(uuidString: url.lastPathComponent) != nil
            let legacyExport = values.isRegularFile == true && url.pathExtension.lowercased() == "pdf"
            if ownedDirectory || legacyExport { try? manager.removeItem(at: url) }
        }
    }

    // The bundled masters also print the field rectangles in the page stream.
    // Only cover those exact rectangles on an unchanged master page.
    nonisolated private static func templateBoxes(_ page: PDFPage) -> [CGRect] {
        guard page.annotations.contains(where: { $0.widgetFieldType == .text }),
              page.string?.contains("FOLIK / FORM TEMPLATES") == true,
              let content = pageContent(page) else { return [] }
        for template in FormTemplate.allCases {
            guard let url = template.url, let doc = PDFDocument(url: url),
                  let master = doc.page(at: 0), pageContent(master) == content else { continue }
            return master.annotations.filter { $0.widgetFieldType == .text }.map(\.bounds)
        }
        return []
    }

    nonisolated private static func pageContent(_ page: PDFPage) -> Data? {
        var stream: CGPDFStreamRef?
        var format = CGPDFDataFormat.raw
        guard let dictionary = page.pageRef?.dictionary,
              CGPDFDictionaryGetStream(dictionary, "Contents", &stream), let stream,
              let data = CGPDFStreamCopyData(stream, &format) else { return nil }
        return data as Data
    }

    nonisolated private static func flatten(sourceURL: URL, to destinationURL: URL, hideBorders: Bool, options: PDFShareOptions) throws {
        guard let document = PDFDocument(url: sourceURL), document.pageCount > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        guard let consumer = CGDataConsumer(url: destinationURL as CFURL) else {
            throw CocoaError(.fileWriteUnknown)
        }
        guard let context = CGContext(consumer: consumer, mediaBox: nil, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { context.closePDF() }

        let selected = try options.pages(count: document.pageCount)
        for index in 0..<(selected?.count ?? document.pageCount) {
            let pageIndex = selected?[index] ?? index
            try Task.checkCancellation()
            guard let page = document.page(at: pageIndex) else { throw CocoaError(.fileReadCorruptFile) }
            let boxes = hideBorders ? templateBoxes(page) : []
            if hideBorders {
                // Only the private export document changes. Leave checkbox, radio and
                // signature appearances intact; their outlines can convey meaning.
                for field in page.annotations where field.type == "Widget" && field.widgetFieldType == .text {
                    guard !field.isPasswordField, field.shouldDisplay else { continue }
                    // Don't discard custom appearances without a backing text value
                    // or restyle fields that already have no decoration.
                    if field.hasAppearanceStream && !boxes.contains(field.bounds) {
                        let style = field.value(forAnnotationKey: .widgetAppearanceDictionary)
                        guard field.widgetStringValue != nil,
                              style != nil || (field.border?.lineWidth ?? 0) > 0 else { continue }
                    }
                    field.removeValue(forAnnotationKey: .appearanceDictionary)
                    field.removeValue(forAnnotationKey: .widgetAppearanceDictionary)
                    let border = PDFBorder()
                    border.lineWidth = 0
                    field.border = border
                    field.backgroundColor = .clear
                    field.color = .clear
                }
            }
            let crop = page.bounds(for: .cropBox)
            let rotated = page.rotation % 180 != 0
            var outputBounds = CGRect(origin: .zero, size: rotated
                ? CGSize(width: crop.height, height: crop.width) : crop.size)
            let boundsData = NSData(bytes: &outputBounds, length: MemoryLayout<CGRect>.size)
            context.beginPDFPage([kCGPDFContextMediaBox as String: boundsData] as CFDictionary)
            // PDFPage applies crop offsets and rotation, and draws visible annotations once.
            if boxes.isEmpty { page.draw(with: .cropBox, to: context) }
            if let pageRef = page.pageRef {
                context.saveGState()
                context.concatenate(pageRef.getDrawingTransform(
                    .cropBox,
                    rect: outputBounds,
                    rotate: 0,
                    preserveAspectRatio: true
                ))
                if !boxes.isEmpty {
                    // Remove printed decoration before drawing answers, ink and signatures.
                    context.drawPDFPage(pageRef)
                    context.setFillColor(UIColor.white.cgColor)
                    for box in boxes { context.fill(box.insetBy(dx: -1, dy: -1)) }
                    for annotation in page.annotations where annotation.shouldDisplay {
                        context.saveGState()
                        annotation.draw(with: .cropBox, in: context)
                        context.restoreGState()
                    }
                }
                context.setStrokeColor(UIColor.systemBlue.cgColor)
                for annotation in page.annotations where
                    annotation.type == "Widget"
                    && annotation.contents == "Folik form field"
                    && annotation.widgetFieldType == .button
                    && annotation.widgetControlType == .checkBoxControl {
                    context.setLineWidth(max(annotation.border?.lineWidth ?? 0, 1.5))
                    context.stroke(annotation.bounds.insetBy(dx: 0.75, dy: 0.75))
                }
                context.restoreGState()
            }
            context.endPDFPage()
        }
    }

}
