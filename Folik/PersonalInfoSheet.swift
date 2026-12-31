import SwiftUI

struct PersonalInfoSheet: View {
    var insert: ((String) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var draft = InfoBook()
    @State private var original: InfoBook?
    @State private var warning: String?
    @State private var confirmingDelete = false
    private let keys = ["Name", "Email", "Phone", "Address", "Company", "Saved text"]

    private var changed: Bool { original != nil && draft != original }

    var body: some View {
        NavigationStack {
            Form {
                if let warning { Text(warning).foregroundStyle(.red) }
                if let original {
                    Section {
                        if draft.profiles.count > 1 {
                            Picker("Profile", selection: $draft.selected) {
                                ForEach(draft.profiles) { Text($0.name).tag($0.id) }
                            }.accessibilityIdentifier("info.profile")
                        }
                        TextField("Profile name", text: $draft.current.name)
                            .accessibilityLabel("Profile name").accessibilityIdentifier("info.profileName")
                        Button("Add Profile", systemImage: "person.badge.plus") { draft.add() }
                            .accessibilityIdentifier("info.add")
                        if !draft.valid { Text("Give each profile a unique name.").foregroundStyle(.red) }
                    } header: { Text("Profile") }
                    if let insert, !draft.current.answers.isEmpty,
                       original.profiles.contains(draft.current) {
                        Section("Replace answer with") {
                            ForEach(keys, id: \.self) { key in
                                if let value = draft.current.answers[key] {
                                    Button { insert(value); dismiss() } label: {
                                        VStack(alignment: .leading) {
                                            Text(key)
                                            Text(value).lineLimit(2).foregroundStyle(.secondary)
                                        }
                                    }.accessibilityIdentifier("insert.\(key)")
                                }
                            }
                        }.disabled(draft.profiles != original.profiles)
                    }
                    details.id(draft.selected)
                    Button("Delete Profile", role: .destructive) { confirmingDelete = true }
                        .accessibilityIdentifier("info.delete")
                        .confirmationDialog("Delete this profile?", isPresented: $confirmingDelete) {
                            Button("Delete Profile", role: .destructive) { draft.deleteCurrent() }
                        }
                }
            }
            .navigationTitle("My Information").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!changed || !draft.valid).accessibilityIdentifier("info.save")
                }
            }
            .interactiveDismissDisabled(changed)
            .onAppear {
                guard original == nil else { return }
                do {
                    draft = try InfoStore.local.load()
                    original = draft
                } catch { warning = "Couldn’t read saved details. Try again after unlocking your device." }
            }
        }.tint(FolikTheme.cobalt)
    }

    private var details: some View {
        Section {
            ForEach(keys, id: \.self) { key in
                TextField(key, text: Binding(get: { draft.current.answers[key] ?? "" }, set: { value in
                    draft.current.answers[key] = value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : value
                }), axis: key == "Saved text" ? .vertical : .horizontal)
                    .keyboardType(key == "Email" ? .emailAddress : .default)
                    .textInputAutocapitalization(key == "Email" ? .never : .sentences)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("info.\(key)")
            }
            if !draft.current.answers.isEmpty {
                Button("Clear all", role: .destructive) { draft.current.answers = [:] }
            }
        } header: { Text("Saved details") } footer: {
            Text("Stored only on this device. Save to keep changes to your profiles. Saved text is for manual insertion only.")
        }
    }

    private func save() {
        do {
            try InfoStore.local.save(draft)
            dismiss()
        } catch { warning = "Couldn’t save. Your edits are still here." }
    }
}
