import Foundation
import PDFKit
import Testing
import UIKit
@testable import Folik

@MainActor
struct PDFWordExportTests {
    private func pdf(_ pages: [String], bounds: CGRect = CGRect(x: 0, y: 0, width: 612, height: 792)) -> Data {
        UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            for text in pages {
                context.beginPage()
                (text as NSString).draw(in: CGRect(x: 40, y: 60, width: 530, height: 680),
                                       withAttributes: [.font: UIFont.systemFont(ofSize: 20), .foregroundColor: UIColor.black])
            }
        }
    }

    private func rasterPDF(_ text: String) -> Data {
        let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let image = UIGraphicsImageRenderer(size: bounds.size).image { context in
            UIColor.white.setFill(); context.fill(bounds)
            (text as NSString).draw(in: CGRect(x: 50, y: 80, width: 510, height: 500),
                                   withAttributes: [.font: UIFont.systemFont(ofSize: 32), .foregroundColor: UIColor.black])
        }
        return UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            context.beginPage(); image.draw(in: bounds)
        }
    }

    @Test func editableDOCXPreservesTextUnicodePageBreaksAndSource() async throws {
        let source = pdf(["First <tag> & \"quotes\" — café Ελληνικά 日本語", "Second page marker"])
        let original = source
        let log = WordExportProgress()
        let result = try await PDFWordExporter.convert(source, recognizeScans: false) { completed, total in
            await log.record(completed, total)
        }
        #expect(source == original)
        #expect(result.pageCount == 2)
        #expect(result.recognizedPageCount == 0)
        #expect(result.data.count <= PDFWordExporter.maximumOutputBytes)
        #expect(result.textPreview.contains("café"))
        #expect(result.textPreview.contains("Second page marker"))
        for term in ["images", "tables", "layout", "forms", "annotations"] {
            #expect(result.warnings.joined().contains(term))
        }
        let events = await log.events
        #expect(events.map(\.0) == [1, 2])
        #expect(events.map(\.1) == [2, 2])
        let archive = try OfficePackage(data: result.data)
        #expect(Set(archive.names) == Set(["[Content_Types].xml", "_rels/.rels", "word/document.xml"]))
        // Read every entry: the existing independent ZIP reader verifies each CRC.
        for name in archive.names { _ = try OfficeXML.parse(archive.read(name)) }
        let xml = try archive.read("word/document.xml")
        let raw = String(decoding: xml, as: UTF8.self)
        #expect(raw.contains("&lt;tag&gt;"))
        #expect(raw.contains("&amp;"))
        let root = try OfficeXML.parse(xml)
        #expect(root.name == "w:document")
        #expect(root.descendants("w:br").filter { $0.attributes["w:type"] == "page" }.count == 1)
        let model = try DOCXReader(package: archive).read()
        let paragraphs = model.blocks.compactMap { block -> OfficeParagraph? in
            if case .paragraph(let paragraph) = block { return paragraph }
            return nil
        }
        let text = paragraphs.flatMap(\.runs).map(\.text).joined()
        for marker in ["First <tag> & \"quotes\"", "café", "Ελληνικά", "日本語", "Second page marker"] {
            #expect(text.contains(marker))
        }
        #expect(model.blocks.contains { if case .pageBreak = $0 { return true }; return false })

        // Synthetic acceptance artifacts for independent ZIP/OOXML/textutil checks.
        // xcodebuild forwards TEST_RUNNER_FOLIK_WORD_OUTPUT as FOLIK_WORD_OUTPUT;
        // without configuration the test host's Documents directory is easy to extract.
        let environment = ProcessInfo.processInfo.environment
        let configured = environment["FOLIK_WORD_OUTPUT"] ?? environment["TEST_RUNNER_FOLIK_WORD_OUTPUT"]
        let documents = try #require(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
        let directory = configured.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? documents
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try result.data.write(to: directory.appendingPathComponent("WordExportAcceptance.docx"), options: .atomic)
        try source.write(to: directory.appendingPathComponent("WordExportAcceptance.pdf"), options: .atomic)
    }

    @Test func editableLayoutPreservesGeometryStylingAndSeparateImages() async throws {
        let source = try richLayoutPDF()

        let layout = try await PDFWordExporter.convert(source, mode: .editableLayout, recognizeScans: false)
        #expect(layout.pageCount == 3)
        #expect(layout.warnings.joined().contains("Vector graphics"))
        let archive = try OfficePackage(data: layout.data)
        let xml = try archive.read("word/document.xml")
        let raw = String(decoding: xml, as: UTF8.self)
        #expect(raw.contains("v:textbox"))
        #expect(raw.contains("mso-position-horizontal-relative:page"))
        #expect(raw.contains("<w:b/>"))
        #expect(raw.contains("<w:i/>"))
        #expect(raw.contains("CC1A33") || raw.contains("CC1933"))
        // Words are independently positioned; their editable text remains intact.
        #expect(try OfficeXML.parse(xml).text.contains("Layout heading"))
        #expect(layout.warnings.contains { $0.contains("PDFKit font substitution") && $0.contains("private or variable") })
        #expect(raw.contains("<wp:anchor "))
        #expect(!raw.contains("<wp:inline"))
        let root = try OfficeXML.parse(xml)
        #expect(root.descendants("w:pgSz").map { $0.attributes["w:w"] ?? "" } == ["12240", "8400", "12240"])
        #expect(root.descendants("w:pgSz").map { $0.attributes["w:h"] ?? "" } == ["15840", "6000", "15840"])
        let media = archive.names.filter { $0.hasPrefix("word/media/") }
        #expect(!media.isEmpty)
        for name in media {
            let image = try #require(UIImage(data: archive.read(name)))
            #expect(image.size.width < 1000 && image.size.height < 1000)
        }
        let documents = try #require(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
        try source.write(to: documents.appendingPathComponent("WordLayoutAcceptance.pdf"), options: .atomic)
        try layout.data.write(to: documents.appendingPathComponent("WordLayoutAcceptance.docx"), options: .atomic)
    }

    private func boxMetric(_ box: OfficeXMLNode, _ key: String) throws -> Double {
        let style = try #require(box.attributes["style"])
        let field = try #require(style.split(separator: ";").first { $0.hasPrefix(key + ":") })
        let value = String(field.dropFirst(key.count + 1)).replacingOccurrences(of: "pt", with: "")
        return try #require(Double(value))
    }

    @Test func sameRowColumnsKeepIndependentWordPositionsAndRepeatedText() async throws {
        let source = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { context in
            context.beginPage()
            ("Repeat left" as NSString).draw(at: CGPoint(x: 48, y: 150), withAttributes: [
                .font: UIFont(name: "Helvetica-Oblique", size: 14)!])
            ("Repeat right" as NSString).draw(at: CGPoint(x: 330, y: 150), withAttributes: [
                .font: UIFont(name: "Helvetica-Bold", size: 14)!])
            let mixed = NSMutableAttributedString(string: "BoldItalic", attributes: [
                .font: UIFont(name: "Helvetica-Oblique", size: 14)!])
            mixed.addAttribute(.font, value: UIFont(name: "Helvetica-Bold", size: 14)!, range: NSRange(location: 0, length: 4))
            mixed.draw(at: CGPoint(x: 48, y: 210))
        }
        let result = try await PDFWordExporter.convert(source, mode: .editableLayout, recognizeScans: false)
        let root = try OfficeXML.parse(OfficePackage(data: result.data).read("word/document.xml"))
        let boxes = root.descendants("v:rect")
        #expect(boxes.count == 5)
        let repeated = try boxes.filter { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) == "Repeat" }
            .sorted { try boxMetric($0, "margin-left") < boxMetric($1, "margin-left") }
        #expect(repeated.count == 2)
        let positions = try repeated.map { try boxMetric($0, "margin-left") }.sorted()
        #expect(abs(try #require(positions.first) - 46) < 2)
        #expect(abs(try #require(positions.last) - 328) < 2)
        // Repeated strings must resolve via global ranges, not findString's first hit.
        #expect(try boxMetric(#require(repeated.last), "margin-left") - boxMetric(#require(repeated.first), "margin-left") > 270)
        #expect(repeated.first?.descendants("w:i").count == 1)
        #expect(repeated.last?.descendants("w:b").count == 1)
        #expect(boxes.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.sorted() == ["BoldItalic", "Repeat", "Repeat", "left", "right"])
        let mixed = try #require(boxes.first { $0.text == "BoldItalic" })
        let mixedRuns = mixed.descendants("w:r")
        #expect(mixedRuns.map(\.text).joined() == "BoldItalic")
        #expect(mixedRuns.contains { $0.text == "Bold" && !$0.descendants("w:b").isEmpty })
        #expect(mixedRuns.contains { $0.text == "Italic" && !$0.descendants("w:i").isEmpty })
        #expect(root.descendants("w:pPr").contains { $0.child("w:rPr")?.value("w:sz") == "2" })
    }

    @Test func rotatedWordsKeepUnrotatedExtentsAndTransformedCenter() async throws {
        let rotations = [90, 180, 270]
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 360, height: 480)).pdfData { context in
            for _ in rotations {
                context.beginPage()
                ("RotationMarker" as NSString).draw(at: CGPoint(x: 55, y: 80), withAttributes: [
                    .font: UIFont(name: "Helvetica", size: 18)!])
            }
        }
        let document = try #require(PDFDocument(data: data))
        let crop = CGRect(x: 20, y: 30, width: 300, height: 420)
        for (index, rotation) in rotations.enumerated() {
            let page = try #require(document.page(at: index))
            page.setBounds(crop, for: .cropBox)
            page.rotation = rotation
        }
        let source = try #require(document.dataRepresentation())
        let reloaded = try #require(PDFDocument(data: source))
        let result = try await PDFWordExporter.convert(source, mode: .editableLayout, recognizeScans: false)
        let root = try OfficeXML.parse(OfficePackage(data: result.data).read("word/document.xml"))
        let boxes = root.descendants("v:rect")
        #expect(boxes.count == 3)
        #expect(root.descendants("w:pgSz").map { $0.attributes["w:w"] ?? "" } == ["8400", "6000", "8400"])
        #expect(root.descendants("w:pgSz").map { $0.attributes["w:h"] ?? "" } == ["6000", "8400", "6000"])
        for (index, rotation) in rotations.enumerated() {
            let box = try #require(boxes.indices.contains(index) ? boxes[index] : nil)
            #expect(box.text == "RotationMarker")
            let quarterTurn = rotation == 90 || rotation == 270
            #expect(try boxMetric(box, "rotation") == Double(quarterTurn ? 0 : rotation))
            if quarterTurn {
                #expect(box.child("v:textbox")?.attributes["style"]?.contains("layout-flow:vertical") == true)
            }
            let page = try #require(reloaded.page(at: index))
            let text = try #require(page.attributedString).string as NSString
            let selection = try #require(page.selection(for: text.range(of: "RotationMarker")))
            let original = selection.bounds(for: page)
            let width = try boxMetric(box, "width"), height = try boxMetric(box, "height")
            #expect(abs(width - Double((quarterTurn ? original.height : original.width) + 4)) < 0.02)
            #expect(abs(height - Double((quarterTurn ? original.width : original.height) + 4)) < 0.02)
            if quarterTurn { #expect(height > width * 3) }
            else { #expect(width > height * 3) }
            let expectedCenter: CGPoint
            switch rotation {
            case 90: expectedCenter = CGPoint(x: original.midY - crop.minY, y: original.midX - crop.minX)
            case 180: expectedCenter = CGPoint(x: crop.maxX - original.midX, y: original.midY - crop.minY)
            default: expectedCenter = CGPoint(x: crop.maxY - original.midY, y: crop.maxX - original.midX)
            }
            #expect(abs(try boxMetric(box, "margin-left") + width / 2 - Double(expectedCenter.x)) < 0.02)
            #expect(abs(try boxMetric(box, "margin-top") + height / 2 - Double(expectedCenter.y)) < 0.02)
        }
    }

    private func richLayoutPDF() throws -> Data {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { context in
            context.beginPage()
            ("Layout heading" as NSString).draw(at: CGPoint(x: 48, y: 70), withAttributes: [
                .font: UIFont(name: "Helvetica-Bold", size: 26)!, .foregroundColor: UIColor(red: 0.8, green: 0.1, blue: 0.2, alpha: 1)])
            ("Italic left column" as NSString).draw(at: CGPoint(x: 48, y: 150), withAttributes: [.font: UIFont(name: "Helvetica-Oblique", size: 14)!])
            ("Right column" as NSString).draw(at: CGPoint(x: 330, y: 150), withAttributes: [.font: UIFont.systemFont(ofSize: 12)])
            let graphic = UIGraphicsImageRenderer(size: CGSize(width: 180, height: 90)).image { canvas in
                UIColor.blue.setFill(); canvas.fill(CGRect(x: 0, y: 0, width: 180, height: 90))
                UIColor.yellow.setFill(); canvas.fill(CGRect(x: 25, y: 20, width: 70, height: 40))
            }
            graphic.draw(in: CGRect(x: 50, y: 240, width: 180, height: 90))
            context.beginPage(withBounds: CGRect(x: 0, y: 0, width: 360, height: 480), pageInfo: [:])
            ("Rotated crop" as NSString).draw(at: CGPoint(x: 55, y: 80), withAttributes: [.font: UIFont.systemFont(ofSize: 18)])
            context.beginPage() // Preserve a blank page alongside recovered content.
        }
        let document = try #require(PDFDocument(data: data))
        let second = try #require(document.page(at: 1))
        second.setBounds(CGRect(x: 20, y: 30, width: 300, height: 420), for: .cropBox)
        second.rotation = 90
        let first = try #require(document.page(at: 0))
        let annotation = PDFAnnotation(bounds: CGRect(x: 280, y: 370, width: 110, height: 70), forType: .square, withProperties: nil)
        annotation.color = .green; annotation.interiorColor = .green
        first.addAnnotation(annotation)
        return try #require(document.dataRepresentation())
    }

    @Test func newModesSupportScansBlankPagesCancellationAndValidation() async throws {
        let scanned = try await PDFWordExporter.convert(rasterPDF("POSITIONED OCR 2468"), mode: .editableLayout)
        #expect(scanned.recognizedPageCount == 1)

        let raw = String(decoding: try OfficePackage(data: scanned.data).read("word/document.xml"), as: UTF8.self)
        #expect(raw.contains("v:textbox") && raw.contains("2468"))
        #expect(scanned.warnings.joined().contains("omitted"))
        let package = try OfficePackage(data: scanned.data)
        #expect(package.names.filter { $0.hasPrefix("word/media/") }.isEmpty)
        for mode in [WordExportMode.editableLayout] {
            let task = Task {
                try await PDFWordExporter.convert(pdf(["Cancel"]), mode: mode) { _, _ in
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            }
            do { _ = try await task.value; Issue.record("Cancelled mode returned output") }
            catch { #expect(error is CancellationError) }
            do {
                _ = try await PDFWordExporter.convert(pdf(["Oversize"], bounds: CGRect(x: 0, y: 0, width: 3000, height: 792)), mode: mode)
                Issue.record("Oversized page accepted")
            } catch { #expect(error as? PDFProcessingError == .tooLarge) }
        }
    }

    @Test func xmlFiltersIllegalScalarsWithoutLosingUnicodeWhitespaceOrTabs() throws {
        let input = "  A<&>\"'\tB\r\nC\rD\u{0}\u{1}\u{B}\u{FFFE}\u{FFFF}é👩🏽‍💻日本語  "
        let data = try PDFWordExporter.documentXML(pages: [input, "", "Last"])
        let root = try OfficeXML.parse(data)
        #expect(root.text.contains("  A<&>\"'"))
        #expect(root.text.contains("é👩🏽‍💻日本語  "))
        #expect(root.descendants("w:tab").count == 1)
        #expect(root.descendants("w:br").count == 2)
        #expect(root.descendants("w:p").count == 7)
        for scalar in ["\u{0}", "\u{1}", "\u{B}", "\u{FFFE}", "\u{FFFF}"] {
            #expect(!String(decoding: data, as: UTF8.self).contains(scalar))
        }
    }

    @Test func imageOnlyPageUsesOnDeviceOCR() async throws {
        let source = rasterPDF("OFFLINE WORD EXPORT\nInvoice number 2468")
        let document = try #require(PDFDocument(data: source))
        #expect((document.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        let result = try await PDFWordExporter.convert(source)
        #expect(result.recognizedPageCount == 1)
        #expect(result.pageCount == 1)
        #expect(result.textPreview.uppercased().contains("OFFLINE WORD EXPORT"))
        #expect(result.textPreview.contains("2468"))
        #expect(result.warnings.contains { $0.contains("OCR") && $0.contains("mistakes") })
        let model = try DOCXReader(package: OfficePackage(data: result.data)).read()
        #expect(!model.blocks.isEmpty)
        do {
            _ = try await PDFWordExporter.convert(source, recognizeScans: false)
            Issue.record("Image-only PDF exported without OCR or editable text")
        } catch { #expect(error as? PDFWordExportError == .noText) }
    }

    @Test func blankPageIsPreservedWithWarningAndNoUnnecessaryOCR() async throws {
        let result = try await PDFWordExporter.convert(pdf(["Before blank", "", "After blank"]), recognizeScans: false)
        #expect(result.pageCount == 3)
        #expect(result.recognizedPageCount == 0)
        #expect(result.warnings.contains { $0.contains("1 source pages") && $0.contains("Enable scan recognition") })
        let root = try OfficeXML.parse(OfficePackage(data: result.data).read("word/document.xml"))
        #expect(root.descendants("w:br").count == 2)
        #expect(root.text.contains("Before blank"))
        #expect(root.text.contains("After blank"))
    }

    @Test func blankAndInvalidInputsProduceActionableErrors() async throws {
        for recognize in [false, true] {
            do {
                _ = try await PDFWordExporter.convert(pdf([""]), recognizeScans: recognize)
                Issue.record("Blank PDF should not create a Word file")
            } catch {
                #expect(error as? PDFWordExportError == .noText)
                #expect(error.localizedDescription.contains("clearer scan"))
            }
        }
        for data in [Data(), Data("Not a PDF".utf8)] {
            do {
                _ = try await PDFWordExporter.convert(data)
                Issue.record("Invalid PDF was accepted")
            } catch { #expect(error as? PDFProcessingError == .invalid) }
        }
    }

    @Test func protectedPDFIsRejected() async throws {
        let document = try #require(PDFDocument(data: pdf(["Protected text"])))
        let protected = try #require(document.dataRepresentation(options: [PDFDocumentWriteOption.userPasswordOption: "secret", PDFDocumentWriteOption.ownerPasswordOption: "owner-secret"]))
        #expect(PDFDocument(data: protected)?.isEncrypted == true)
        do {
            _ = try await PDFWordExporter.convert(protected)
            Issue.record("Protected PDF was accepted")
        } catch { #expect(error as? PDFProcessingError == .protected) }
    }

    @Test func inputPageAndDimensionLimitsIncludeSearchablePages() async throws {
        let sources = [
            Data(count: PDFProcessing.maximumBytes + 1),
            pdf(Array(repeating: "", count: 501)),
            pdf(["Selectable text on an oversized page"], bounds: CGRect(x: 0, y: 0, width: 3000, height: 792))
        ]
        for source in sources {
            do {
                _ = try await PDFWordExporter.convert(source, recognizeScans: false)
                Issue.record("Oversized source was accepted")
            } catch { #expect(error as? PDFProcessingError == .tooLarge) }
        }
    }

    @Test func extractedTextXMLExpansionAndComplexityAreBounded() throws {
        #expect(throws: PDFWordExportError.tooLarge) {
            try PDFWordExporter.documentXML(pages: [String(repeating: "a", count: PDFWordExporter.maximumTextBytes + 1)])
        }
        #expect(throws: PDFWordExportError.tooLarge) {
            try PDFWordExporter.documentXML(pages: [String(repeating: "a", count: PDFWordExporter.maximumTextBytes), "b"])
        }
        #expect(throws: PDFWordExportError.tooLarge) {
            try PDFWordExporter.documentXML(pages: [String(repeating: "&", count: PDFWordExporter.maximumTextBytes)])
        }
        #expect(throws: PDFWordExportError.tooLarge) {
            try PDFWordExporter.documentXML(pages: [String(repeating: "\n", count: 19_001)])
        }
        #expect(throws: PDFWordExportError.tooLarge) {
            try PDFWordExporter.documentXML(pages: [String(repeating: "\t", count: 40_000)])
        }
        let data = try PDFWordExporter.documentXML(pages: [String(repeating: "a", count: PDFWordExporter.maximumTextBytes)])
        #expect(data.count <= PDFWordExporter.maximumXMLBytes)
        _ = try OfficeXML.parse(data)
    }

    @Test func cancellationBeforeExtractionAndAfterProgressNeverReturnsPartialOutput() async throws {
        let source = pdf(["Page one", "Page two"])
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await PDFWordExporter.convert(source)
        }
        do { _ = try await cancelled.value; Issue.record("Pre-cancelled export succeeded") }
        catch { #expect(error is CancellationError) }

        // Cancellation on the final progress callback must stop XML/ZIP generation too.
        let during = Task {
            try await PDFWordExporter.convert(source, recognizeScans: false) { completed, total in
                if completed == total { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do { _ = try await during.value; Issue.record("Cancelled export returned a partial result") }
        catch { #expect(error is CancellationError) }

        let xmlTask = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try PDFWordExporter.documentXML(pages: ["Cancelled XML"])
        }
        do { _ = try await xmlTask.value; Issue.record("XML writer ignored cancellation") }
        catch { #expect(error is CancellationError) }
    }
}

private actor WordExportProgress {
    private(set) var events: [(Int, Int)] = []
    func record(_ completed: Int, _ total: Int) { events.append((completed, total)) }
}
