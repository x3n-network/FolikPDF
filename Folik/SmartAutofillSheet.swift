import SwiftUI

struct SmartAutofillSheet: View {
    let session: DocumentSession
    @Environment(\.dismiss) private var dismiss
    @State private var book = InfoBook()
    @State private var savedBook: InfoBook?
    @State private var rows: [SmartAnswer] = []
    @State private var managing = false
    @State private var warning: String?
    @State private var skipped = 0

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if book.profiles.count > 1 {
                        Picker("Profile", selection: $book.selected) {
                            ForEach(book.profiles) { Text($0.name).tag($0.id) }
                        }.accessibilityIdentifier("autofill.profile")
                            .onChange(of: book.selected) { review() }
                    }
                    Button("My Information", systemImage: "person.crop.circle") { managing = true }
                        .accessibilityIdentifier("autofill.profiles")
                } footer: {
                    Text("Only blank text fields are suggested. Changes here won’t update your saved details.")
                }
                if let warning {
                    Text(warning).foregroundStyle(.red)
                } else if rows.isEmpty {
                    Text(book.current.answers.isEmpty ? "Add details in My Information to get suggestions." : "No matching blank fields for this profile.")
                        .foregroundStyle(.secondary)
                } else {
                    Section("Review answers") {
                        ForEach($rows) { $row in
                            VStack(alignment: .leading, spacing: 8) {
                                Toggle(isOn: $row.included) {
                                    Text(row.title).font(.headline)
                                    Text(row.members.count == 1 ? "Page \(row.page)" : "\(row.members.count) linked fields")
                                        .font(.caption).foregroundStyle(.secondary)
                                }.accessibilityIdentifier("autofill.include.\(row.id)")
                                TextField("Answer", text: $row.answer)
                                    .accessibilityLabel("Answer for \(row.title)")
                                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                                    .textFieldStyle(.roundedBorder).disabled(!row.included)
                                    .accessibilityIdentifier("autofill.answer.\(row.id)")
                                if row.included && !row.valid {
                                    Text("Enter a nonempty answer that fits the field or turn it off.").font(.caption).foregroundStyle(.red)
                                }
                            }.padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle("Smart Autofill").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        let applied = session.applySmartAnswers(rows)
                        skipped = rows.filter(\.included).count - applied
                        if skipped == 0 { dismiss() }
                    }
                    .disabled(!rows.contains(where: \.included) || rows.contains { $0.included && !$0.valid })
                    .accessibilityIdentifier("autofill.apply")
                }
            }
            .alert("Some fields changed", isPresented: Binding(get: { skipped > 0 }, set: { if !$0 { skipped = 0 } })) {
                Button("Done") { dismiss() }
            } message: { Text("Skipped \(skipped) answers to protect existing or unavailable fields.") }
            .sheet(isPresented: $managing, onDismiss: load) { PersonalInfoSheet() }
            .onAppear(perform: load)
        }.tint(FolikTheme.cobalt)
    }

    private func load() {
        do {
            let updated = try InfoStore.local.load()
            if savedBook != updated || warning != nil {
                savedBook = updated
                book = updated
                warning = nil
                review()
            }
        } catch {
            rows = []
            warning = "Couldn’t read saved details. Try again after unlocking your device."
        }
    }

    private func review() {
        guard warning == nil else { return }
        rows = session.smartSuggestions(book.current.answers)
    }
}
