import AppIntents
import Foundation
import UniformTypeIdentifiers

struct ImportPDFsIntent: AppIntent {
    static let title: LocalizedStringResource = "Import PDFs"
    static let description = IntentDescription("Add copies of up to 20 readable PDFs to Folik without changing the originals.")

    @Parameter(title: "PDFs", supportedContentTypes: [.pdf])
    var pdfs: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        Summary("Import \(\.$pdfs) into Folik")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> {
        .result(value: try await importInto(.shared))
    }

    @MainActor
    func importInto(_ library: DocumentLibrary) async throws -> Int {
        let inputs = pdfs
        return try await library.importShortcutPDFs { destination in
            try Self.copy(inputs, to: destination)
        }
    }

    nonisolated private static func copy(_ inputs: [IntentFile], to destination: URL) throws -> [URL] {
        guard !inputs.isEmpty else { throw SharedPDFInboxError.noPDFs }
        guard inputs.count <= SharedPDFInbox.maximumFileCount else { throw SharedPDFInboxError.tooManyFiles }
        let files = FileManager.default
        let staging = files.temporaryDirectory.appendingPathComponent("Folik Shortcut-\(UUID())", isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: staging) }

        var remaining = SharedPDFInbox.maximumBytes
        var staged: [URL] = []
        for (index, input) in inputs.enumerated() {
            try Task.checkCancellation()
            let leaf = URL(fileURLWithPath: input.filename).lastPathComponent
            let stem = URL(fileURLWithPath: leaf).deletingPathExtension().lastPathComponent
                .trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespacesAndNewlines))
            let name = (stem.isEmpty ? "Imported PDF" : String(stem.unicodeScalars.prefix(48))) + ".pdf"
            let folder = staging.appendingPathComponent(String(index), isDirectory: true)
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            let target = folder.appendingPathComponent(name)
            if let source = input.fileURL {
                let scoped = source.startAccessingSecurityScopedResource()
                defer { if scoped { source.stopAccessingSecurityScopedResource() } }
                let info = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize else {
                    throw SharedPDFInboxError.invalidPDF(name)
                }
                try consumeBytes(size, name: name, remaining: &remaining)
                try files.copyItem(at: source, to: target)
                let copied = try target.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard copied.isRegularFile == true, copied.isSymbolicLink != true else {
                    throw SharedPDFInboxError.invalidPDF(name)
                }
            } else {
                let data = input.data
                try consumeBytes(data.count, name: name, remaining: &remaining)
                try data.write(to: target, options: .completeFileProtectionUntilFirstUserAuthentication)
            }
            staged.append(target)
        }
        // The shared intake stages and validates the whole batch before publishing any copy.
        return try SharedPDFInbox.enqueue(staged, into: destination)
    }

    nonisolated private static func consumeBytes(_ size: Int, name: String, remaining: inout Int) throws {
        guard size <= SharedPDFInbox.maximumBytes else { throw SharedPDFInboxError.fileTooLarge(name) }
        guard size <= remaining else { throw SharedPDFInboxError.totalTooLarge }
        remaining -= size
    }
}
