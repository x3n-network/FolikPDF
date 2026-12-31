import Foundation
import PDFKit

nonisolated enum PDFCompressionPreset: String, CaseIterable, Identifiable, Sendable {
    case originalResolution = "Keep Resolution"
    case screen = "Screen Optimized"
    case smaller = "Smaller File"
    var id: Self { self }
    var detail: String {
        switch self {
        case .originalResolution: "Re-encode images as JPEG without requesting downsampling."
        case .screen: "Downsample images for screen viewing."
        case .smaller: "Downsample images and use JPEG encoding. Best for sharing image-heavy PDFs."
        }
    }
}

nonisolated enum PDFCompression {
    static let targetKilobytes = [100, 250, 500]

    static func stageShare(_ preview: OfficePreview, named name: String) throws -> URL {
        guard let filename = try PDFShareOptions(name: name).filename() else { throw PDFConversionError.invalidName }
        let directory = try DocumentExporter.makeExportDirectory(in: DocumentExporter.exportRoot)
        let url = directory.appendingPathComponent(filename)
        do {
            try preview.data.write(to: url, options: .atomic)
            return url
        } catch {
            DocumentExporter.removeExport(at: url)
            throw error
        }
    }

    static func target(_ data: Data, bytes: Int) throws -> OfficePreview {
        guard bytes > 0 else { throw PDFProcessingError.invalid }
        let pages = try PDFProcessing.document(data).pageCount
        if data.count <= bytes {
            return OfficePreview(data: data, warnings: [], pageCount: pages,
                recoveryNotice: "No image changes were needed.", previewTitle: "Original PDF",
                resultSummary: "Already within target · \(data.count.formatted()) bytes")
        }
        // Always start from the source, never recompress a lossy result.
        var best: OfficePreview?
        for quality in PDFCompressionPreset.allCases {
            try Task.checkCancellation()
            let result = try autoreleasepool { try compress(data, preset: quality) }
            if result.data.count < (best?.data.count ?? Int.max) { best = result }
            if result.data.count <= bytes { break }
        }
        guard var output = best else { throw PDFProcessingError.invalid }
        let status = output.data.count <= bytes ? "Target reached" : "Target not reached"
        output.resultSummary = "\(status) · \(output.data.count.formatted()) bytes · limit \(bytes.formatted())\n" + (output.resultSummary ?? "")
        if output.data.count > bytes {
            output.recoveryNotice = "The smallest result still exceeds the limit. Try a larger limit or split the PDF."
        }
        return output
    }

    static func compress(_ data: Data, preset: PDFCompressionPreset) throws -> OfficePreview {
        let pdf = try PDFProcessing.document(data)
        let options: [PDFDocumentWriteOption: Any] = [
            .saveImagesAsJPEGOption: preset != .screen,
            .optimizeImagesForScreenOption: preset != .originalResolution
        ]
        guard let candidate = pdf.dataRepresentation(options: options) else { throw PDFProcessingError.invalid }
        try Task.checkCancellation()
        // Never present a larger file as successful compression.
        let output = candidate.count < data.count ? candidate : data
        guard let verified = PDFDocument(data: output), verified.pageCount == pdf.pageCount else { throw PDFProcessingError.invalid }
        let before = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
        let after = ByteCountFormatter.string(fromByteCount: Int64(output.count), countStyle: .file)
        let percent = Int((1 - Double(output.count) / Double(data.count)) * 100)
        let notice = output.count < data.count ? "\(before) → \(after) · \(percent == 0 ? "<1" : String(percent))% smaller" : "\(before) → \(after) · Already optimized; original bytes retained."
        return OfficePreview(data: output, warnings: ["\(preset.rawValue): \(preset.detail)", "Image quality may change. Text and annotations are not intentionally flattened. Review the new copy before saving."], pageCount: verified.pageCount,
                             recoveryNotice: "Review image quality before saving. Your source PDF stays unchanged.",
                             previewTitle: "Compressed Copy", notesTitle: "Compression details", resultSummary: notice)
    }
}
