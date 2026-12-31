import SwiftUI

struct VersionStorageView: View {
    @ObservedObject var library: DocumentLibrary
    @Environment(\.dynamicTypeSize) private var typeSize
    let compress: (LibraryDocument) -> Void
    @State private var matches: DuplicateScan?
    @State private var deletedSize: Int64 = 0
    @State private var reviewing: LibraryDocument?

    private func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    @ViewBuilder private var summary: some View {
        Section("On this device") {
            VStack(alignment: .leading, spacing: 4) {
                Label("Library PDFs (\(library.documents.count))", systemImage: "doc.on.doc")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(bytes(library.documents.reduce(0) { $0 + $1.fileSize }))
                    .font(.title.bold()).monospacedDigit()
            }
            .padding(.vertical, 6)
            .accessibilityElement(children: .combine)
            NavigationLink {
                RecentlyDeletedView()
            } label: {
                LabeledContent("Recently Deleted", value: bytes(deletedSize))
            }
            LabeledContent("Version history", value: loading ? "Checking…" : usage.values.flatMap { $0 }.usageDescription)
            if incomplete || matches?.incomplete == true || library.unreadableDeletedCount > 0 { Text("Some documents couldn’t be checked. Totals may be incomplete.") }
        }
        if !library.documents.isEmpty {
            Section {
                ForEach(library.documents.sorted { $0.fileSize > $1.fileSize }.prefix(5)) { item in
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                        : AnyLayout(HStackLayout(spacing: 12))
                    layout {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.displayName).font(.body.weight(.medium))
                                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                                .truncationMode(.middle)
                            Text(item.fileSizeDescription).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Button { compress(item) } label: {
                            Text("Compress").font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(.tint.opacity(0.12), in: Capsule())
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .fixedSize(horizontal: true, vertical: false)
                        .accessibilityHint("Opens compression options for \(item.displayName)")
                        .accessibilityIdentifier("storage.compress")
                    }
                }
            } header: { Text("Largest PDFs") } footer: {
                Text("Share a smaller PDF or save a copy. The original stays in your library.")
            }
        }
    }

    @ViewBuilder private var duplicateSection: some View {
        Section {
            if let matches {
                if matches.groups.isEmpty { Text("No matches found").foregroundStyle(.secondary) }
                ForEach(matches.groups, id: \.self) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(group.count) identical files").font(.headline)
                        ForEach(group, id: \.self) { url in
                            if let item = library.documents.first(where: { $0.url == url }) {
                                Button { reviewing = item } label: {
                                    Label(url.lastPathComponent, systemImage: "info.circle")
                                }.buttonStyle(.borderless)
                            }
                        }
                    }
                }
            } else { ProgressView("Checking for duplicates…") }
        } header: { Text("Duplicates") } footer: {
            if matches?.groups.isEmpty == false {
                Text("Review each file before removing it in Library. Matching PDFs can have different bookmarks, tags and versions.")
            }
        }
    }
    @Environment(\.dismiss) private var dismiss
    @State private var selected: LibraryDocument?
    @State private var usage: [UUID: [DocumentVersion]] = [:]
    @State private var incomplete = false
    @State private var loading = true

    var body: some View {
        NavigationStack {
            List {
                summary
                duplicateSection
                Section("Manage versions") {
                    if loading { ProgressView("Checking storage…") }
                    else if usage.isEmpty { Text("No earlier versions").foregroundStyle(.secondary) }
                    ForEach(library.documents) { item in
                        if let entries = usage[item.id] {
                            Button { selected = item } label: {
                                VStack(alignment: .leading) {
                                    Text(item.displayName)
                                    Text(entries.usageDescription).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Library Storage").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .sheet(item: $selected) { VersionHistoryView(item: $0, library: library) }
            .sheet(item: $reviewing) { DocumentInfoView(item: $0, library: library) }
            .task(id: library.documents) {
                matches = nil
                let urls = library.documents.map(\.url)
                do {
                    matches = try await Task.detached(priority: .utility) {
                        try DuplicateScan.check(existing: urls, incoming: [])
                    }.cancellableValue
                } catch { return }
            }
            .task(id: library.deletedPDFURLs) {
                let urls = library.deletedPDFURLs
                deletedSize = await Task.detached(priority: .utility) {
                    urls.reduce(Int64(0)) { total, url in
                        total + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                    }
                }.value
            }
            .task(id: selected?.id ?? reviewing?.id) {
                guard selected == nil else { return }
                loading = true
                var result: [UUID: [DocumentVersion]] = [:]
                incomplete = false
                for item in library.documents {
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    do {
                        let entries = try VersionHistory(directory: item.url.deletingLastPathComponent()).versions(item)
                        if !entries.isEmpty { result[item.id] = entries }
                    } catch { incomplete = true }
                }
                usage = result
                loading = false
            }
        }.tint(FolikTheme.cobalt)
    }
}
