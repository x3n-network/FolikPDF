import AppIntents
import Testing
import UIKit
@testable import Folik

@MainActor
struct ImportPDFsIntentTests {
    @Test func importsFileAndDataWithoutChangingOriginalsOrOverwritingCopies() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Input.pdf")
        let first = pdf("Original")
        let second = pdf("Second")
        try first.write(to: source)
        let destination = root.appendingPathComponent("Library", isDirectory: true)
        let library = DocumentLibrary(documentsDirectory: destination)
        var action = ImportPDFsIntent()
        action.pdfs = [IntentFile(fileURL: source, type: .pdf), IntentFile(data: second, filename: "Input.pdf", type: .pdf)]
        let count = try await action.importInto(library)
        #expect(count == 2)
        #expect(try Data(contentsOf: source) == first)
        #expect(try Data(contentsOf: destination.appendingPathComponent("Input.pdf")) == first)
        #expect(try Data(contentsOf: destination.appendingPathComponent("Input 2.pdf")) == second)
        #expect(library.documents.count == 2)
    }

    @Test func invalidInputDoesNotImportAnyPDF() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = DocumentLibrary(documentsDirectory: root)
        var action = ImportPDFsIntent()
        action.pdfs = [IntentFile(data: pdf("Valid"), filename: "Valid.pdf", type: .pdf),
                       IntentFile(data: Data("not PDF".utf8), filename: "Invalid.pdf", type: .pdf)]
        await #expect(throws: SharedPDFInboxError.self) { _ = try await action.importInto(library) }
        #expect(library.documents.isEmpty)
        #expect(try SharedPDFInbox.pendingFiles(in: root).isEmpty)
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func pdf(_ title: String) -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400)).pdfData { context in
            context.beginPage()
            NSString(string: title).draw(at: CGPoint(x: 20, y: 20), withAttributes: [:])
        }
    }
}
