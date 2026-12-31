import SwiftUI
import PDFKit

extension ReaderStateStore {
    // Use the reader's own ordering, dismissal and page clamping. Bound the
    // number of state reads independently of the size of the library.
    func continueWorking(in documents: [LibraryDocument]) -> [LibraryResume] {
        var candidates = documents
        var result: [LibraryResume] = []
        while result.count < 3, let next = mostRecent(in: candidates) {
            result.append(next)
            candidates.removeAll { $0.url == next.document.url }
        }
        return result
    }
}

@MainActor
enum LastFormProgress {
    static let key = "folik.library.remainingFields"

    // Use the existing open timestamp, not a filename or any field contents.
    // A new open invalidates the snapshot even if it reuses a deleted path.
    static func record(_ session: DocumentSession) {
        guard let pdf = session.document, !pdf.isEncrypted, !session.isPreparingDocument,
              session.canFillForms, let date = ReaderStateStore().snapshot(for: session.item.url)?.lastOpened else { return }
        let count = session.incompleteFormFieldCount
        guard count > 0 else { return }
        var values = UserDefaults.standard.dictionary(forKey: key) as? [String: Int] ?? [:]
        values[String(date.timeIntervalSince1970)] = count
        for old in values.keys.sorted().dropLast(12) { values.removeValue(forKey: old) }
        UserDefaults.standard.set(values, forKey: key)
    }
}

struct ContinueWorking: View {
    let documents: [LibraryDocument]
    let latest: LibraryResume
    let open: (LibraryDocument) -> Void
    let dismiss: () -> Void
    @State private var recent: [LibraryResume] = []
    @State private var remaining: [UUID: Int] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label("Continue Working", systemImage: "clock.arrow.circlepath")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(FolikTheme.cobalt)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: dismiss) {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Dismiss Continue Working")
                .accessibilityIdentifier("library.dismissResume")
            }
            ForEach(recent, id: \.document.id) { entry in
                let document = entry.document
                let progress = remaining[document.id].map { "Unfinished form · \($0) left" }
                let page = "Page \(entry.pageIndex + 1) of \(document.pageCount)"
                Button { open(document) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(document.displayName).font(.headline).lineLimit(2)
                        Text([page, progress].compactMap { $0 }.joined(separator: " · "))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Continue reading \(document.displayName), \(page.lowercased()) \(progress ?? "")")
                .accessibilityIdentifier(document.id == latest.document.id ? "library.resume" : "library.recent.\(document.url.lastPathComponent)")
            }
        }
        .onAppear(perform: refresh)
        .onChange(of: latest) { refresh() }
        .onChange(of: documents) { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            updateProgress()
        }
    }

    private func refresh() {
        recent = ReaderStateStore().continueWorking(in: documents)
        updateProgress()
    }

    private func updateProgress() {
        let values = UserDefaults.standard.dictionary(forKey: LastFormProgress.key) as? [String: Int] ?? [:]
        var counts: [UUID: Int] = [:]
        for entry in recent {
            if let date = ReaderStateStore().snapshot(for: entry.document.url)?.lastOpened {
                counts[entry.document.id] = values[String(date.timeIntervalSince1970)]
            }
        }
        remaining = counts
    }
}
