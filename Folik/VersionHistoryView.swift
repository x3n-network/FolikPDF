import SwiftUI

struct VersionHistoryView: View {
    let item: LibraryDocument
    let library: DocumentLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var versions: [DocumentVersion] = []
    @State private var deleting: DocumentVersion?
    @State private var recovered: LibraryDocument?
    @State private var failed = false
    @State private var name = ""
    @State private var naming = false
    @State private var renaming: UUID?
    @State private var inspection: DocumentVersion?
    @State private var comparing = false

    private var history: VersionHistory { VersionHistory(directory: item.url.deletingLastPathComponent()) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if versions.isEmpty {
                        Label("No earlier versions", systemImage: "clock.arrow.circlepath").foregroundStyle(.secondary)
                    }
                    Button("Save Snapshot", systemImage: "camera") { renaming = nil; name = ""; naming = true }
                } header: {
                    Text(item.displayName)
                }
                Section {
                    Text(versions.usageDescription).font(.subheadline).foregroundStyle(.secondary)
                    ForEach(versions) { version in
                        VStack(alignment: .leading, spacing: 6) {
                            if let name = version.name { Text(name).font(.headline) }
                            Text(version.date.formatted(date: .abbreviated, time: .standard))
                                .font(version.name == nil ? .headline : .subheadline)
                            Text(ByteCountFormatter.string(fromByteCount: Int64(version.size), countStyle: .file))
                                .foregroundStyle(.secondary)
                            Button { comparing = false; inspection = version } label: {
                                Label("Preview", systemImage: "eye").frame(minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(.borderless)
                            Button { comparing = true; inspection = version } label: {
                                Label("Compare with Current", systemImage: "rectangle.split.2x1").frame(minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(.borderless)
                            if let title = version.name {
                                Button {
                                    renaming = version.id
                                    name = title
                                    naming = true
                                } label: {
                                    Label("Rename Snapshot", systemImage: "pencil").frame(minHeight: 44)
                                }.buttonStyle(.borderless)
                            }
                            Divider()
                            HStack {
                                Button {
                                    do { recovered = try library.recoverVersion(version.id, of: item) }
                                    catch { failed = true }
                                } label: {
                                    Label("Recover as Copy", systemImage: "doc.on.doc").frame(minHeight: 44).contentShape(Rectangle())
                                }
                                .accessibilityIdentifier("versions.recover")
                                Spacer()
                                Button(role: .destructive) { deleting = version } label: {
                                    Image(systemName: "trash").frame(width: 44, height: 44)
                                }
                                .accessibilityLabel("Delete version")
                            }.buttonStyle(.borderless)
                        }
                    }
                } header: {
                    Text("Saved versions")
                } footer: {
                    Text("Recovering adds a separate PDF to your library. Earlier versions may contain sensitive information. Delete them here or permanently delete the original to remove its history.")
                }
                DisclosureGroup("Storage limits") {
                    Text("Snapshots use the last saved PDF and share the same storage limits as automatic versions. Older copies may be removed.").font(.footnote)
                    Text("Folik keeps up to five earlier versions before edits are saved, at most once a minute. History is limited to 64 MiB per document and skips encrypted PDFs and files over 32 MiB.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Version History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { reload() }
            .sheet(item: $inspection) { version in
                VersionInspection(item: item, version: version, comparing: comparing)
            }
            .alert(renaming == nil ? "Save Snapshot" : "Rename Snapshot", isPresented: $naming) {
                TextField("Snapshot name", text: $name)
                Button("Save") {
                    do {
                        if let renaming { try history.renameSnapshot(renaming, of: item, to: name) }
                        else { try history.snapshot(item, name: name) }
                        reload()
                    } catch { failed = true }
                }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.count > 80)
                Button("Cancel", role: .cancel) {}
            } message: { Text(renaming != nil ? "Only the name changes. No new version is created." : "Name this copy of the saved file in 80 characters or fewer. It will count toward your five versions.") }
            .alert("Delete this version?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { version in
                Button("Delete", role: .destructive) {
                    do { try history.remove(version.id, from: item); reload() }
                    catch { failed = true }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in Text("This cannot be undone. Your current PDF will not change.") }
            .alert("Copy Saved", isPresented: Binding(get: { recovered != nil }, set: { if !$0 { recovered = nil } }), presenting: recovered) { _ in
                Button("OK") {}
            } message: { copy in Text("Find \(copy.displayName) in your library.") }
            .alert("Version unavailable", isPresented: $failed) { Button("OK") {} } message: {
                Text("Snapshots need an unencrypted library PDF of 32 MiB or less. Check available storage and reopen Version History.")
            }
        }.tint(FolikTheme.cobalt)
    }

    private func reload() {
        do { versions = try history.versions(item) }
        catch { failed = true }
    }
}
