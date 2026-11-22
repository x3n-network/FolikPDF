import SwiftUI

struct DocumentOrganizationView: View {
    let documents: [LibraryDocument]
    let onSave: ([DocumentLibrary.BatchOrganizationChange]) -> Void
    @EnvironmentObject private var library: DocumentLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var folder = ""
    @State private var tags = ""
    @State private var changesFolder = false
    @State private var error: String?

    private var isBatch: Bool { documents.count > 1 }
    private var enteredTags: [String] { tags.components(separatedBy: ",") }
    private var canSave: Bool {
        !isBatch || changesFolder || enteredTags.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Folder") {
                    if isBatch {
                        Toggle("Change folder", isOn: $changesFolder)
                    }
                    if !isBatch || changesFolder {
                        TextField(isBatch ? "Folder name (blank for Unfiled)" : "Folder name (optional)", text: $folder)
                            .accessibilityIdentifier("organization.folder")
                        if !library.folders.isEmpty {
                            Menu("Choose Existing Folder") {
                                Button("Unfiled") { folder = "" }
                                ForEach(library.folders, id: \.self) { name in Button(name) { folder = name } }
                            }
                        }
                    }
                    Text("Folders organize your library without moving PDF files.").font(.footnote).foregroundStyle(.secondary)
                }
                Section(isBatch ? "Add Tags" : "Tags") {
                    TextField("Tags separated by commas", text: $tags).accessibilityIdentifier("organization.tags")
                    if isBatch {
                        Text("Existing tags are kept.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle(isBatch ? "Organize \(documents.count) Documents" : "Organize Document")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            let changes: [DocumentLibrary.BatchOrganizationChange]
                            if isBatch {
                                changes = try library.organizeBatch(documents, folder: changesFolder ? folder : nil, addingTags: enteredTags)
                            } else if let document = documents.first {
                                try library.organize(document, folder: folder, tags: enteredTags)
                                changes = []
                            } else {
                                return
                            }
                            dismiss()
                            onSave(changes)
                        } catch { self.error = error.localizedDescription }
                    }
                    .disabled(!canSave)
                    .accessibilityIdentifier("organization.save")
                }
            }
            .onAppear {
                guard documents.count == 1, let document = documents.first else { return }
                let value = library.metadata(for: document)
                folder = value.folder
                tags = value.tags.joined(separator: ", ")
            }
        }
    }
}
