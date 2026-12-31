import SwiftUI

struct BatchRenameView: View {
    @EnvironmentObject private var library: DocumentLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var start = "001"
    private enum Field { case name, number }
    @FocusState private var focusedField: Field?
    @State private var failure: String?

    let documents: [LibraryDocument]
    let onRename: ([DocumentLibrary.RenameChange]) -> Void

    var body: some View {
        let preview = Result { try library.batchRenamePreview(documents, name: name, start: start) }
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .focused($focusedField, equals: .name)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .number }
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("batchRename.name")
                    LabeledContent("Start at") {
                        TextField("Starting number", text: $start)
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.numberPad)
                            .focused($focusedField, equals: .number)
                            .onSubmit { focusedField = nil }
                            .accessibilityIdentifier("batchRename.start")
                    }
                } footer: {
                    Text("Start at 009 to number files 009, 010, 011…")
                }
                Section("Preview · \(documents.count) PDFs in library order") {
                    switch preview {
                    case .success(let plan):
                        ForEach(plan) { change in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(change.source.lastPathComponent)
                                    .font(.subheadline).foregroundStyle(.secondary)
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Image(systemName: "arrow.turn.down.right").foregroundStyle(.tint).accessibilityHidden(true)
                                    Text(change.destination.lastPathComponent)
                                        .font(.body.weight(.semibold)).monospacedDigit()
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    case .failure(let error):
                        Text(name.isEmpty ? "Enter a name to preview the new filenames." : error.localizedDescription)
                            .foregroundStyle(name.isEmpty ? Color.secondary : Color.red)
                    }
                }
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: [name, start]) { failure = nil }
            .navigationTitle("Rename PDFs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focusedField = nil }
                        .accessibilityIdentifier("batchRename.done")
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Rename") {
                        do {
                            let plan = try preview.get()
                            try library.applyBatchRename(plan)
                            onRename(plan)
                            dismiss()
                        } catch { failure = error.localizedDescription }
                    }
                    .disabled((try? preview.get()) == nil || library.isImporting)
                    .accessibilityIdentifier("batchRename.apply")
                }
            }
        }
    }
}
