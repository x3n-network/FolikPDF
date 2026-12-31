import SwiftUI
import PDFKit

nonisolated struct DocumentFacts: Sendable {
    var rows: [String: String] = [:]
    func summary(filename: String) -> String {
        ([filename] + rows.keys.sorted().compactMap { key in rows[key].map { "\(key): \($0)" } }).joined(separator: "\n")
    }
    var textPages = 0
    var protected = false

    static func read(_ url: URL) throws -> Self {
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey, .contentModificationDateKey])
        guard let pdf = PDFDocument(url: url) else { throw PDFProcessingError.invalid }
        var facts = Self()
        if let size = info.fileSize { facts.rows["File size"] = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file) }
        facts.rows["Created"] = info.creationDate?.formatted()
        facts.rows["Modified"] = info.contentModificationDate?.formatted()
        facts.protected = pdf.isEncrypted
        facts.rows["Security"] = pdf.isEncrypted ? "Encrypted" : "Not encrypted"
        guard !pdf.isLocked else { return facts }
        facts.rows["Pages"] = String(pdf.pageCount)
        facts.rows["Title"] = pdf.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String
        facts.rows["Author"] = pdf.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String
        facts.rows["Editing"] = pdf.allowsDocumentChanges ? "Allowed" : "Restricted"
        facts.rows["Filling forms"] = pdf.allowsFormFieldEntry ? "Allowed" : "Restricted"
        var fields = 0, marks = 0
        var dimensions = Set<String>()
        for index in 0..<pdf.pageCount {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = pdf.page(at: index) else { throw PDFProcessingError.invalid }
                let box = page.bounds(for: .cropBox)
                dimensions.insert(String(format: "%.0f × %.0f pt", box.width, box.height))
                if page.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false { facts.textPages += 1 }
                for mark in page.annotations {
                    if mark.type == "Widget" { fields += 1 } else { marks += 1 }
                }
            }
        }
        facts.rows["Page size"] = dimensions.count == 1 ? dimensions.first : "Mixed sizes"
        facts.rows["Pages with text"] = "\(facts.textPages) of \(pdf.pageCount)"
        facts.rows["Form widgets"] = String(fields)
        facts.rows["Other annotations"] = String(marks)
        return facts
    }
}

struct DocumentInfoView: View {
    let item: LibraryDocument
    let library: DocumentLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var facts: DocumentFacts?
    @State private var failed = false
    @State private var history = false
    @State private var usage: String?
    @State private var copied = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label {
                        Text(item.url.lastPathComponent).font(.headline).textSelection(.enabled)
                    } icon: {
                        Image(systemName: "doc.richtext").foregroundStyle(.tint)
                    }
                    .padding(.vertical, 4)
                    if let facts {
                        Button(copied ? "Copied" : "Copy Document Info", systemImage: copied ? "checkmark" : "doc.on.doc") {
                            let summary = facts.summary(filename: item.url.lastPathComponent)
                            UIPasteboard.general.setItems([["public.utf8-plain-text": summary]], options: [.localOnly: true])
                            copied = true
                        }
                        rows(["File size", "Title", "Author", "Created", "Modified"], from: facts)
                    } else if failed { Text("Couldn’t read this PDF.") }
                    else { ProgressView("Reading document…") }
                }
                if let facts {
                    if facts.rows["Pages"] != nil {
                        Section("Pages & content") {
                            rows(["Pages", "Page size", "Pages with text", "Form widgets", "Other annotations"], from: facts)
                        }
                    }
                    Section {
                        rows(["Security", "Editing", "Filling forms"], from: facts)
                    } header: { Text("Permissions") } footer: {
                        if facts.protected { Text("Encrypted files have limited details and no version history.") }
                    }
                    if !facts.protected {
                        Section {
                            Button("Version History", systemImage: "clock.arrow.circlepath") { history = true }
                        } footer: {
                            if let usage { Text(usage) }
                        }
                    }
                }
            }
            .navigationTitle("Document Info").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .sheet(isPresented: $history, onDismiss: refresh) { VersionHistoryView(item: item, library: library) }
            .task {
                do {
                    let url = item.url
                    facts = try await Task.detached { try DocumentFacts.read(url) }.cancellableValue
                    if facts?.protected == false { refresh() }
                } catch is CancellationError {} catch { failed = true }
            }
        }.tint(FolikTheme.cobalt)
    }
    private func rows(_ keys: [String], from facts: DocumentFacts) -> some View {
        ForEach(keys, id: \.self) { key in
            if let value = facts.rows[key] { LabeledContent(key, value: value) }
        }
    }

    private func refresh() {
        usage = try? VersionHistory(directory: item.url.deletingLastPathComponent()).versions(item).usageDescription
    }
}

extension Array where Element == DocumentVersion {
    var usageDescription: String {
        let bytes = reduce(Int64(0)) { $0 + Int64($1.size) }
        return "\(count) saved · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
    }
}
