import SwiftUI
import PDFKit

struct FillAnswerSheet: View {
    @ObservedObject var session: DocumentSession
    @State private var showingInfo = false
    @State private var insertionFailed = false
    @State var currentID: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let fields = session.formFields.filter { session.canFormatFillField($0) }
        NavigationStack {
            if let index = fields.firstIndex(where: { $0.id == currentID }) {
                let field = fields[index]
                ScrollView {
                    VStack(spacing: 12) {
                        FillTextEditor(session: session, field: field) { showingInfo = true }.id(field.id)
                        if insertionFailed { Text("That detail doesn’t fit or the field is no longer editable.").font(.footnote) }
                        if fields.count > 1 {
                            HStack {
                                Button("Previous", systemImage: "chevron.left") { currentID = fields[index - 1].id }
                                    .disabled(index == 0).accessibilityIdentifier("review.previous")
                                Spacer()
                                Text("\(index + 1) of \(fields.count)").foregroundStyle(.secondary)
                                Spacer()
                                Button("Next", systemImage: "chevron.right") { currentID = fields[index + 1].id }
                                    .labelStyle(.titleAndIcon).disabled(index + 1 == fields.count).accessibilityIdentifier("review.next")
                            }.frame(minHeight: 44)
                        }
                    }.padding()
                }
                .navigationTitle(field.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }.accessibilityIdentifier("review.done")
                    }
                }
            } else {
                Button("Close") { dismiss() }
            }
        }
        .sheet(isPresented: $showingInfo) {
            PersonalInfoSheet { value in insertionFailed = !session.setFillFieldValue(fieldID: currentID, value: value) }
        }
        .onChange(of: currentID) { insertionFailed = false }
        .presentationDetents([.medium, .large])
    }
}



struct FormReview: View {
    @ObservedObject var session: DocumentSession
    let openPage: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var filter = Filter.all
    @State private var editing: FormField?
    @State private var showingAutofill = false
    @FocusState private var searching: Bool

    enum Filter: String, CaseIterable {
        case all = "All", blank = "Blank", required = "Required", filled = "Filled"
    }

    var body: some View {
        let filled = Set(session.formFields.filter(\.isFilled).map(\.logicalID))
        let required = Set(session.formFields.filter { $0.isEditable && $0.isRequired }.map(\.logicalID))
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let results = session.formFields.filter { field in
            guard field.isEditable, term.isEmpty || field.title.localizedStandardContains(term) else { return false }
            switch filter {
            case .all: return true
            case .blank: return !filled.contains(field.logicalID)
            case .required: return required.contains(field.logicalID) && !filled.contains(field.logicalID)
            case .filled: return filled.contains(field.logicalID)
            }
        }
        NavigationStack {
            VStack(spacing: 10) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Find a field", text: $query).focused($searching).autocorrectionDisabled()
                        .accessibilityIdentifier("review.search")
                    if !query.isEmpty {
                        Button("Clear search", systemImage: "xmark.circle.fill") { query = ""; searching = false }
                            .labelStyle(.iconOnly).accessibilityIdentifier("review.clear")
                    }
                }.padding(.horizontal, 12).frame(minHeight: 44)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 12)).padding(.horizontal)
                Picker("Show fields", selection: $filter) {
                    ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).padding(.horizontal)
                if results.isEmpty {
                    ContentUnavailableView(term.isEmpty && filter == .required ? "No missing required fields" : "No matching fields", systemImage: "checklist")
                } else {
                    List(results) { field in
                        Button {
                            searching = false
                            if session.canFormatFillField(field) { editing = field }
                            else { openPage(field.id) }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: filled.contains(field.logicalID) ? "checkmark.circle.fill" : "circle")
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(field.title).foregroundStyle(.primary).font(.headline)
                                    Text("Page \(field.pageIndex + 1)\(required.contains(field.logicalID) ? " · Required" : "")")
                                        .font(.caption).foregroundStyle(.secondary)
                                    if !field.annotation.isPasswordField { Text(field.statusText).lineLimit(1).font(.subheadline) }
                                }
                                Spacer()
                                Image(systemName: session.canFormatFillField(field) ? "pencil" : "doc.text")
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("review.row.\(field.id)")
                    }.listStyle(.plain).scrollDismissesKeyboard(.interactively)
                }
            }
            .navigationTitle("Review fields").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Smart Autofill", systemImage: "person.text.rectangle") {
                        searching = false
                        showingAutofill = true
                    }.accessibilityIdentifier("review.autofill")
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $showingAutofill) { SmartAutofillSheet(session: session) }
            .sheet(item: $editing) { field in FillAnswerSheet(session: session, currentID: field.id) }
        }
    }
}
