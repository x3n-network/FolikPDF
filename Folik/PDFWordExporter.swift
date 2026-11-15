import Foundation
import PDFKit
import zlib

nonisolated enum WordExportMode: String, CaseIterable, Sendable {
    case editableLayout, plainText

    var title: String {
        switch self {
        case .editableLayout: "Editable layout"
        case .plainText: "Plain text"
        }
    }
}

nonisolated struct WordExportResult: Sendable {
    let data: Data
    /// Source PDF pages, not a promise of Word's reflowed page count.
    let pageCount: Int
    let recognizedPageCount: Int
    let warnings: [String]
    let textPreview: String
}

nonisolated enum PDFWordExportError: LocalizedError, Equatable {
    case noText, tooLarge

    var errorDescription: String? {
        switch self {
        case .noText:
            "No editable text could be recovered. Enable scan recognition, try a clearer scan, or use a PDF with selectable text."
        case .tooLarge:
            "This PDF contains too much text or complexity for Word export. Export a smaller selection of pages (up to 2 MB of text, 8 MB of XML, and 25 MB of Word data)."
        }
    }
}

/// Best-effort editable text/layout recovery. All work stays on-device;
/// no source metadata, scripts, external relationships or attachments are copied.
nonisolated enum PDFWordExporter {
    static let maximumTextBytes = 2 * 1024 * 1024
    static let maximumXMLBytes = 8 * 1024 * 1024
    static let maximumOutputBytes = 25 * 1024 * 1024

    @concurrent static func convert(
        _ data: Data,
        mode: WordExportMode = .plainText,
        recognizeScans: Bool = true,
        progress: @Sendable (Int, Int) async -> Void = { _, _ in }
    ) async throws -> WordExportResult {
        let pdf = try PDFProcessing.document(data)
        // Validate even searchable pages, and reject an invalid later page before OCR.
        for index in 0..<pdf.pageCount {
            try Task.checkCancellation()
            guard let ref = pdf.page(at: index)?.pageRef else { throw PDFProcessingError.invalid }
            _ = try PDFProcessing.bounds(ref)
        }
        if mode != .plainText {
            return try await PDFWordLayout.convert(pdf, mode: mode, recognizeScans: recognizeScans, progress: progress)
        }
        var pages: [String] = []
        var textBytes = 0
        var recognized = 0
        var empty = 0
        for index in 0..<pdf.pageCount {
            try Task.checkCancellation()
            guard let page = pdf.page(at: index), let ref = page.pageRef else { throw PDFProcessingError.invalid }
            var text = autoreleasepool { page.string ?? "" }
            guard text.utf8.count <= maximumTextBytes - textBytes else { throw PDFWordExportError.tooLarge }
            text = try cleanText(text)
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, recognizeScans {
                try Task.checkCancellation()
                let image = try PDFProcessing.bitmap(ref)
                let lines = try await ScannedPDFWriter.recognizeText(in: image)
                try Task.checkCancellation()
                // Vision bounds have their origin at bottom-left. Keep simple top-to-bottom
                // reading order; multicolumn/table semantics cannot be inferred reliably.
                let ordered = lines.sorted {
                    if $0.normalizedBounds.midY != $1.normalizedBounds.midY {
                        return $0.normalizedBounds.midY > $1.normalizedBounds.midY
                    }
                    return $0.normalizedBounds.minX < $1.normalizedBounds.minX
                }
                var recovered = ""
                for line in ordered {
                    try Task.checkCancellation()
                    guard recovered.utf8.count + line.text.utf8.count + 1 <= maximumTextBytes - textBytes else {
                        throw PDFWordExportError.tooLarge
                    }
                    recovered += line.text + "\n"
                }
                text = try cleanText(recovered)
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { recognized += 1 }
            }
            guard text.utf8.count <= maximumTextBytes - textBytes else { throw PDFWordExportError.tooLarge }
            textBytes += text.utf8.count
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { empty += 1 }
            pages.append(text)
            await progress(index + 1, pdf.pageCount)
            try Task.checkCancellation()
        }
        guard empty < pdf.pageCount else { throw PDFWordExportError.noText }
        let xml = try documentXML(pages: pages)
        let output = try package(document: xml)
        var warnings = [
            "Text recovery only: images, tables, original layout, forms, and annotations are not preserved. Table text may appear as ordinary paragraphs; form answers and annotation text may be omitted.",
            "Reading order, line breaks, and spacing may differ from the PDF. Fonts and styling are replaced with editable plain text. Source page breaks are included, but Word may reflow content onto additional pages. Review against the original before sharing."
        ]
        if recognized > 0 { warnings.append("On-device OCR recovered text on \(recognized) pages. Recognition can make mistakes; review every recognized page.") }
        if empty > 0 {
            warnings.append("\(empty) source pages had no recoverable text and remain empty in the Word copy.\(recognizeScans ? "" : " Enable scan recognition to try recovering scanned text.")")
        }
        let preview = String(pages.joined(separator: "\n\n").prefix(4000))
        try Task.checkCancellation()
        return WordExportResult(data: output, pageCount: pdf.pageCount, recognizedPageCount: recognized,
                                warnings: warnings, textPreview: preview)
    }

    /// Removes only scalars forbidden by XML 1.0; preserves Unicode and whitespace.
    static func cleanText(_ text: String) throws -> String {
        var result = ""
        result.reserveCapacity(min(text.utf8.count, maximumTextBytes))
        for (index, scalar) in text.unicodeScalars.enumerated() {
            if index.isMultiple(of: 4096) { try Task.checkCancellation() }
            switch scalar.value {
            case 0x9, 0xA, 0xD, 0x20...0xD7FF, 0xE000...0xFFFD, 0x10000...0x10FFFF:
                result.unicodeScalars.append(scalar)
            default: continue
            }
        }
        return result.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    /// Kept separate from PDF extraction so XML safety and expansion limits are testable.
    static func documentXML(pages: [String]) throws -> Data {
        var output = Data()
        func append(_ text: String) throws {
            try Task.checkCancellation()
            guard text.utf8.count <= maximumXMLBytes - output.count else { throw PDFWordExportError.tooLarge }
            output.append(contentsOf: text.utf8)
        }
        try append("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body>")
        var textBytes = 0
        var paragraphCount = 0
        var estimatedNodes = 3
        for (index, raw) in pages.enumerated() {
            guard raw.utf8.count <= maximumTextBytes - textBytes else { throw PDFWordExportError.tooLarge }
            textBytes += raw.utf8.count
            if index > 0 {
                estimatedNodes += 3
                try append("<w:p><w:r><w:br w:type=\"page\"/></w:r></w:p>")
            }
            let text = try cleanText(raw)
            for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                paragraphCount += 1
                // Also stays within the existing Office reader's node/block limits.
                estimatedNodes += 4
                guard paragraphCount <= 19_000, estimatedNodes <= 95_000 else { throw PDFWordExportError.tooLarge }
                try append("<w:p><w:r><w:t xml:space=\"preserve\">")
                var escaped = ""
                for (offset, scalar) in line.unicodeScalars.enumerated() {
                    if offset.isMultiple(of: 4096) { try Task.checkCancellation() }
                    switch scalar {
                    case "&": escaped += "&amp;"
                    case "<": escaped += "&lt;"
                    case ">": escaped += "&gt;"
                    // Tabs are explicit WordprocessingML, not viewer-dependent XML whitespace.
                    case "\t":
                        estimatedNodes += 3
                        guard estimatedNodes <= 95_000 else { throw PDFWordExportError.tooLarge }
                        escaped += "</w:t><w:tab/><w:t xml:space=\"preserve\">"
                    default: escaped.unicodeScalars.append(scalar)
                    }
                    guard escaped.utf8.count <= maximumXMLBytes - output.count else { throw PDFWordExportError.tooLarge }
                }
                try append(escaped)
                try append("</w:t></w:r></w:p>")
            }
        }
        try append("<w:sectPr><w:pgSz w:w=\"12240\" w:h=\"15840\"/><w:pgMar w:top=\"1440\" w:right=\"1440\" w:bottom=\"1440\" w:left=\"1440\"/></w:sectPr></w:body></w:document>")
        return output
    }

    static func package(document: Data, images: [(String, Data)] = []) throws -> Data {
        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>
        """
        let relationships = """
        <?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>
        """
        var parts = [("[Content_Types].xml", Data(contentTypes.utf8)), ("_rels/.rels", Data(relationships.utf8)), ("word/document.xml", document)]
        if !images.isEmpty {
            let entries = images.enumerated().map { index, image in
                "<Relationship Id=\"image\(index + 1)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"media/\(image.0)\"/>"
            }.joined()
            parts.append(("word/_rels/document.xml.rels", Data(("<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" + entries + "</Relationships>").utf8)))
            var names = Set<String>()
            for (name, payload) in images {
                guard name.hasSuffix(".png"), name.utf8.count < 100,
                      name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }),
                      !name.contains(".."), names.insert(name).inserted else { throw PDFProcessingError.invalid }
                parts.append(("word/media/" + name, payload))
            }
        }
        guard parts.count <= 4096,
              parts.reduce(0, { $0 + $1.1.count }) <= maximumOutputBytes,
              parts.filter({ $0.0.hasSuffix(".xml") || $0.0.hasSuffix(".rels") }).reduce(0, { $0 + $1.1.count }) <= maximumXMLBytes else {
            throw PDFWordExportError.tooLarge
        }
        var output = Data()
        var directory = Data()
        // Every integer is explicitly little-endian; classic stored ZIP, no descriptors.
        func integer<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
            var value = value.littleEndian
            withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
        }
        for (name, payload) in parts {
            try Task.checkCancellation()
            let path = Data(name.utf8)
            let offset = UInt32(output.count)
            var checksum: uLong = 0
            // Bound cancellation latency during CRC and payload copying as well as extraction.
            for start in stride(from: 0, to: payload.count, by: 65536) {
                try Task.checkCancellation()
                let chunk = payload.subdata(in: start..<min(start + 65536, payload.count))
                checksum = chunk.withUnsafeBytes { crc32(checksum, $0.bindMemory(to: Bytef.self).baseAddress, uInt(chunk.count)) }
            }
            integer(UInt32(0x04034b50), to: &output)
            for value in [UInt16(20), 0x0800, 0, 0, 0x0021] { integer(value, to: &output) }
            integer(UInt32(checksum), to: &output)
            integer(UInt32(payload.count), to: &output); integer(UInt32(payload.count), to: &output)
            integer(UInt16(path.count), to: &output); integer(UInt16(0), to: &output)
            output.append(path)
            for start in stride(from: 0, to: payload.count, by: 65536) {
                try Task.checkCancellation()
                output.append(payload.subdata(in: start..<min(start + 65536, payload.count)))
            }
            integer(UInt32(0x02014b50), to: &directory)
            for value in [UInt16(20), 20, 0x0800, 0, 0, 0x0021] { integer(value, to: &directory) }
            integer(UInt32(checksum), to: &directory)
            integer(UInt32(payload.count), to: &directory); integer(UInt32(payload.count), to: &directory)
            integer(UInt16(path.count), to: &directory)
            for _ in 0..<4 { integer(UInt16(0), to: &directory) }
            integer(UInt32(0), to: &directory); integer(offset, to: &directory)
            directory.append(path)
            guard output.count + directory.count + 22 <= maximumOutputBytes else { throw PDFWordExportError.tooLarge }
        }
        let directoryOffset = UInt32(output.count)
        output.append(directory)
        integer(UInt32(0x06054b50), to: &output)
        integer(UInt16(0), to: &output); integer(UInt16(0), to: &output)
        integer(UInt16(parts.count), to: &output); integer(UInt16(parts.count), to: &output)
        integer(UInt32(directory.count), to: &output); integer(directoryOffset, to: &output)
        integer(UInt16(0), to: &output)
        try Task.checkCancellation()
        return output
    }
}
