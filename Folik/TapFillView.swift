import PDFKit
import SwiftUI

enum TapAnswer: Codable, Equatable {
    case text(String)
    case check
    case signature(SignatureAsset)

    @MainActor func annotation(for field: FormFieldSuggestion) -> PDFAnnotation? {
        let bounds = field.bounds
        switch (self, field.kind) {
        case (.signature(let asset), .signature):
            return DocumentSession.signatureAnnotation(asset, bounds: bounds)
        case (.check, .checkbox):
            let mark = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
            let path = UIBezierPath()
            path.move(to: CGPoint(x: bounds.width * 0.16, y: bounds.height * 0.5))
            path.addLine(to: CGPoint(x: bounds.width * 0.4, y: bounds.height * 0.22))
            path.addLine(to: CGPoint(x: bounds.width * 0.85, y: bounds.height * 0.8))
            mark.color = .black
            let border = PDFBorder()
            border.lineWidth = min(3, bounds.width * 0.12)
            mark.border = border
            mark.add(path)
            return mark
        case (.text(let value), .text), (.text(let value), .date), (.text(let value), .multilineText):
            let box = PDFAnnotation(bounds: bounds, forType: .freeText, withProperties: nil)
            box.contents = value
            box.backgroundColor = .clear
            box.color = .clear
            switch field.tapInk ?? .black {
            case .black: box.fontColor = .black
            case .blue: box.fontColor = .blue
            case .navy: box.fontColor = UIColor(red: 0, green: 0, blue: 0.5, alpha: 1)
            }
            switch field.tapAlignment ?? .left {
            case .left: box.alignment = .left
            case .center: box.alignment = .center
            case .right: box.alignment = .right
            }
            box.font = field.answerFont
            let border = PDFBorder()
            border.lineWidth = 0
            box.border = border
            // Use spare lines in a text box, but keep dates and printed rules on one line.
            TextBoxLayout.fit(box, singleLine: field.requiresSingleLine, maximum: field.answerFont.pointSize)
            if let font = box.font {
                let height = min(bounds.height, TextBoxLayout.measure(value, font: font, width: bounds.width).height)
                let y = field.reason == "Writing line" ? bounds.minY : bounds.midY - height / 2
                box.bounds = CGRect(x: bounds.minX, y: y, width: bounds.width, height: height)
            }
            return box
        default: return nil
        }
    }
}

private extension CGRect {
    func limited(to crop: CGRect) -> CGRect {
        let w = min(width, crop.width), h = min(height, crop.height)
        return CGRect(x: min(max(minX, crop.minX), crop.maxX - w),
                      y: min(max(minY, crop.minY), crop.maxY - h), width: w, height: h)
    }
}

extension FormFieldSuggestion {
    @MainActor var answerFont: UIFont {
        UIFont(name: "Helvetica", size: CGFloat(tapTextSize ?? 16)) ?? TextBoxLayout.defaultFont.withSize(CGFloat(tapTextSize ?? 16))
    }

    var acceptsText: Bool { [.text, .date, .multilineText].contains(kind) }

    var requiresSingleLine: Bool {
        kind == .date || (kind == .text && reason == "Writing line")
    }

    var keyboard: UIKeyboardType {
        let name = label.lowercased()
        if name.contains("email") || name.contains("e-mail") { return .emailAddress }
        if ["phone", "mobile", "fax", "cell"].contains(where: name.contains) { return .phonePad }
        if name.range(of: #"\b(zip|age|quantity|amount|number|hours)\b"#, options: .regularExpression) != nil {
            return .numbersAndPunctuation
        }
        return .default
    }
}

struct TapFillButton: View {
    @ObservedObject var session: DocumentSession
    @State private var showing = false

    var body: some View {
        if session.canTapToFill {
            Button { showing = true } label: {
                Label("Tap to Fill", systemImage: "text.viewfinder").frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("tapFill.start")
            .sheet(isPresented: $showing) { TapFillView(session: session) }
        }
    }
}

private struct TapFillView: View {
    @ObservedObject var session: DocumentSession
    @Environment(\.dismiss) private var dismiss
    @State private var source: PDFDocument?
    @State private var data: Data?
    @State private var fields: [FormFieldSuggestion] = []
    @State private var answers: [UUID: TapAnswer] = [:]
    @State private var position = 0
    @State private var notice: String?
    @State private var signing = false
    @State private var discard = false
    @State private var conflict = false
    @State private var dates: [UUID: Date] = [:]
    @FocusState private var typing: Bool
    @State private var ready = false
    @State private var reviewing = false
    @State private var adjusting = false
    @State private var pageOverride: Int?
    @State private var draftStore: TapDraftStore?
    @State private var draftWarning: String?
    @State private var removing = false
    @State private var choosingType = false
    @State private var showingSizes = false
    @State private var showingFormat = false
    @State private var reviewList: String?
    @AppStorage("tapFill.defaultPoints") private var defaultPoints = 0
    @State private var undoStack: [TapDraft] = []
    @State private var redoStack: [TapDraft] = []
    @State private var restoring = false

    private var preferredSize: Int? { defaultPoints == 0 ? nil : defaultPoints }

    private func restore(_ snapshot: TapDraft) {
        restoring = true
        reviewing = false
        choosingType = false
        fields = snapshot.fields
        answers = snapshot.answers
        dates = snapshot.dates
        select(snapshot.position)
        pageOverride = snapshot.pageOverride
    }

    @ToolbarContentBuilder private var history: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button("Undo", systemImage: "arrow.uturn.backward") {
                guard let previous = undoStack.popLast() else { return }
                redoStack.append(draft)
                restore(previous)
            }.disabled(undoStack.isEmpty).accessibilityIdentifier("tapFill.undo")
            Button("Redo", systemImage: "arrow.uturn.forward") {
                guard let next = redoStack.popLast() else { return }
                undoStack.append(draft)
                restore(next)
            }.disabled(redoStack.isEmpty).accessibilityIdentifier("tapFill.redo")
        }
    }

    private var current: FormFieldSuggestion? {
        guard pageOverride == nil, fields.indices.contains(position) else { return nil }
        return fields[position]
    }
    private var page: Int { pageOverride ?? current?.pageIndex ?? 0 }
    private var draft: TapDraft {
        TapDraft(fields: fields, answers: answers, dates: dates, position: position, pageOverride: pageOverride)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                if ready {
                    ReadOnlyPDFPreview(data: data, pageIndex: page, suggestions: fields,
                                       selectedIDs: Set([current?.id].compactMap { $0 }), answers: answers,
                                       toggle: tapped, place: add, reviewing: reviewing)
                        .accessibilityIdentifier("tapFill.preview")
                        .accessibilityLabel("Page \(page + 1). Tap a field or a blank space to type.")
                    if let draftWarning { Text(draftWarning).font(.caption).foregroundStyle(.secondary) }
                    if reviewing {
                        HStack {
                            reviewMenu("blank", fields.indices.filter { answers[fields[$0].id] == nil })
                                .accessibilityIdentifier("tapFill.blanks")
                            reviewMenu("small text", fields.indices.filter { sizeWarning(fields[$0]) != nil })
                                .accessibilityIdentifier("tapFill.small")
                        }
                    } else if let field = current {
                        if adjusting { adjustments(field) }
                        else { controls(field).padding(.horizontal) }
                        if let actual = sizeWarning(field) {
                            HStack {
                                Text("Fits at \(actual, specifier: "%.1f") pt.")
                                if let bounds = expandedBounds(field) {
                                    Button("Enlarge box") {
                                        if current?.id == field.id { fields[position].bounds = bounds }
                                    }
                                    .accessibilityIdentifier("tapFill.expand")
                                } else {
                                    Text("Shorten the answer or adjust the box.")
                                }
                            }.font(.callout).padding(.horizontal)
                        }
                    } else {
                        Text(source?.page(at: page)?.rotation != 0 ? "Rotated page. Choose an upright page to add text." : notice ?? "Tap a blank space to add text.").font(.callout)
                    }
                    actions.padding(.horizontal)
                } else if let notice {
                    ContentUnavailableView("No fields available", systemImage: "doc.text.magnifyingglass", description: Text(notice))
                } else {
                    ProgressView("Finding blanks on this device…")
                }
            }
            .navigationTitle("Tap to Fill")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                history
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if answers.isEmpty { dismiss() } else { discard = true } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        guard let source, session.applyTapFill(fields, answers: answers, source: source) else {
                            conflict = true
                            return
                        }
                        draftStore = nil
                        if session.persistChanges() { try? TapDraftStore.clear(session.item.id) }
                        dismiss()
                    }
                    .disabled(answers.isEmpty)
                    .accessibilityIdentifier("tapFill.apply")
                }
            }
            .confirmationDialog("Discard your answers?", isPresented: $discard) {
                if draftStore != nil && draftWarning == nil { Button("Keep draft") { dismiss() } }
                Button("Discard answers", role: .destructive) {
                    do {
                        try TapDraftStore.clear(session.item.id)
                        draftStore = nil
                        dismiss()
                    } catch { draftWarning = "Couldn’t delete the draft. Try again." }
                }
            }
            .confirmationDialog("Remove this field and its answer?", isPresented: $removing) {
                Button("Remove field", role: .destructive) {
                    guard let field = current else { return }
                    answers[field.id] = nil
                    dates[field.id] = nil
                    fields.remove(at: position)
                    adjusting = false
                    if fields.isEmpty { pageOverride = field.pageIndex; position = 0 }
                    else { select(min(position, fields.count - 1)) }
                }
            }
            .alert("Couldn’t apply answers", isPresented: $conflict) {
                Button("OK", role: .cancel) {}
            } message: { Text("Check for overlapping annotations or a document that changed. No answers were added.") }
            .sheet(isPresented: $signing) {
                let id = fields[position].id
                SignatureCaptureView(kind: .signature, existingAsset: session.savedSignature) { asset in
                    answers[id] = .signature(asset)
                }
            }
        }
        .interactiveDismissDisabled(!answers.isEmpty)
        .onChange(of: draft) { previous, latest in
            if !restoring && (previous.fields != latest.fields || previous.answers != latest.answers || previous.dates != latest.dates) {
                undoStack.append(previous)
                if undoStack.count > 80 { undoStack.removeFirst() }
                redoStack.removeAll()
            }
            restoring = false
            guard ready, let draftStore else { return }
            do { try draftStore.save(latest); draftWarning = nil }
            catch { draftWarning = "Draft not saved. Keep this screen open or apply your answers." }
        }
        .task {
            guard source == nil else { return }
            guard session.canTapToFill, let document = session.document, let snapshot = document.dataRepresentation() else {
                notice = "This PDF can’t be annotated."
                return
            }
            source = document
            data = snapshot
            if !document.isEncrypted {
                do {
                    let store = try TapDraftStore(session.item)
                    let saved = try store.restore()
                    draftStore = store
                    if let saved, saved.fields.indices.contains(saved.position) {
                        restoring = true
                        fields = saved.fields
                        answers = saved.answers
                        position = saved.position
                        if let index = saved.pageOverride, (0..<document.pageCount).contains(index) {
                            pageOverride = index
                        }
                        dates = saved.dates
                        ready = true
                        return
                    }
                } catch { draftWarning = "Draft recovery unavailable for this document." }
            } else { draftWarning = "Draft recovery is off for protected PDFs." }
            do {
                let found = try await FormFieldSuggestionEngine.suggestions(in: snapshot)
                try Task.checkCancellation()
                fields = found.filter { field in
                    document.page(at: field.pageIndex)?.annotations.contains(where: {
                        $0.bounds.intersects(field.bounds.insetBy(dx: 1, dy: 1))
                    }) == false
                }
                restoring = !fields.isEmpty
                for index in fields.indices where fields[index].acceptsText {
                    fields[index].tapTextSize = preferredSize
                }
            } catch {
                guard !Task.isCancelled else { return }
                notice = "Couldn’t scan this page. Tap to add text."
            }
            ready = true
        }
    }

    private func select(_ index: Int) {
        typing = false
        adjusting = false
        pageOverride = nil
        position = index
    }

    private func add(_ point: CGPoint) {
        guard let pdfPage = source?.page(at: page), pdfPage.rotation % 360 == 0 else { return }
        let crop = pdfPage.bounds(for: .cropBox)
        let width = min(150, max(32, crop.maxX - point.x))
        let rect = CGRect(x: point.x, y: point.y - 12, width: width, height: 24)
        fields.append(FormFieldSuggestion(pageIndex: page, kind: .text, label: "Added text",
                                          bounds: rect.limited(to: crop), reason: "Manual"))
        fields[fields.count - 1].tapTextSize = preferredSize
        select(fields.count - 1)
        typing = true
    }

    private var unanswered: Int? {
        let order = fields.indices.filter { answers[fields[$0].id] == nil && fields[$0].id != current?.id }
        return order.first(where: { $0 > position }) ?? order.first
    }

    private func reviewMenu(_ title: String, _ indices: [Int]) -> some View {
        Button("\(indices.count) \(title)") { reviewList = title }
            .disabled(indices.isEmpty).frame(minHeight: 44)
            .sheet(isPresented: Binding(get: { reviewList == title }, set: { if !$0 { reviewList = nil } })) {
                List(indices, id: \.self) { index in
                    let field = fields[index]
                    Button("\(field.label) · Page \(field.pageIndex + 1)") {
                        reviewList = nil
                        reviewing = false
                        select(index)
                    }
                }
                .presentationDragIndicator(.visible)
            }
    }

    private var actions: some View {
        HStack {
            if let source, source.pageCount > 1 {
                Menu("Page \(page + 1)") {
                    ForEach(0..<source.pageCount, id: \.self) { index in
                        Button("Page \(index + 1)") {
                            typing = false
                            adjusting = false
                            if let first = fields.firstIndex(where: { $0.pageIndex == index }) { select(first) }
                            else { pageOverride = index }
                        }
                    }
                }
            }
            if reviewing {
                Text("\(answers.count) answered").font(.subheadline).lineLimit(1)
                Spacer()
                Button("Edit") { reviewing = false }.accessibilityIdentifier("tapFill.edit")
            } else {
                if current != nil {
                    Button(adjusting ? "Done" : "Adjust") { typing = false; choosingType = false; adjusting.toggle() }
                        .accessibilityIdentifier("tapFill.adjust")
                }
                Spacer()
                Button("Next blank") { if let next = unanswered { select(next) } }
                    .disabled(unanswered == nil).accessibilityIdentifier("tapFill.unanswered")
                Spacer()
                Button("Review") { typing = false; adjusting = false; reviewing = true }
                    .disabled(answers.isEmpty).accessibilityIdentifier("tapFill.review")
            }
        }.frame(minHeight: 44)
    }

    @ViewBuilder private func textSize(_ field: FormFieldSuggestion) -> some View {
        if field.acceptsText {
            let label = field.tapTextSize.map { "\($0) pt" } ?? "Auto"
            Button { showingSizes = true } label: {
                Label(label, systemImage: "textformat.size").frame(minHeight: 44)
            }
            .accessibilityLabel("Text size: \(label)")
            .accessibilityIdentifier("tapFill.size")
            .sheet(isPresented: $showingSizes) {
                ScrollView {
                    Text("Text size").font(.headline).padding(.top)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 88))]) {
                        Button("Auto") { showingSizes = false; setSize(nil, for: field) }
                        ForEach([8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 32], id: \.self) { size in
                            Button("\(size) pt") { showingSizes = false; setSize(size, for: field) }
                        }
                    }
                    .buttonStyle(.bordered).controlSize(.large).padding()
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            let alignment = field.tapAlignment ?? .left
            let ink = field.tapInk ?? .black
            Button { showingFormat = true } label: {
                Image(systemName: alignment == .center ? "text.aligncenter" : alignment == .right ? "text.alignright" : "text.alignleft")
                    .foregroundStyle(ink == .black ? Color.primary : ink == .blue ? .blue : .indigo)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Format: \(alignment.rawValue), \(ink.rawValue)")
            .accessibilityIdentifier("tapFill.format")
            .sheet(isPresented: $showingFormat) {
                formatOptions(field, label: label)
                    .presentationDragIndicator(.visible)
            }
        }
    }

    private func formatOptions(_ field: FormFieldSuggestion, label: String) -> some View {
        Form {
            Group {
                Section("Alignment") {
                    ForEach(FormFieldSuggestion.Alignment.allCases, id: \.self) { option in
                        Button(option.rawValue) {
                            showingFormat = false
                            if current?.id == field.id { fields[position].tapAlignment = option }
                        }
                    }
                }
                Section("Text color") {
                    ForEach(FormFieldSuggestion.Ink.allCases, id: \.self) { option in
                        Button(option.rawValue) {
                            showingFormat = false
                            if current?.id == field.id { fields[position].tapInk = option }
                        }
                    }
                }
                Section("Text size: \(label)") {
                    Button("Apply size to all") {
                        showingFormat = false
                        guard current?.id == field.id else { return }
                        for index in fields.indices where fields[index].acceptsText {
                            fields[index].tapTextSize = field.tapTextSize
                        }
                    }
                    Button("Use \(label) for new forms") {
                        showingFormat = false
                        defaultPoints = field.tapTextSize ?? 0
                    }
                        .disabled(preferredSize == field.tapTextSize)
                }
            }
        }
    }

    private func sizeWarning(_ field: FormFieldSuggestion) -> CGFloat? {
        guard case .text = answers[field.id],
              let actual = answers[field.id]?.annotation(for: field)?.font?.pointSize,
              actual < CGFloat(field.tapTextSize ?? 9) else { return nil }
        return actual
    }

    private func expandedBounds(_ field: FormFieldSuggestion) -> CGRect? {
        guard case .text(let text) = answers[field.id], let page = source?.page(at: field.pageIndex) else { return nil }
        let crop = page.bounds(for: .cropBox)
        let old = field.bounds
        let needed = TextBoxLayout.measure(text, font: field.answerFont,
                                           width: field.requiresSingleLine ? .greatestFiniteMagnitude : old.width)
        let height = max(old.height, needed.height)
        let y = field.reason == "Writing line" ? old.minY : old.midY - height / 2
        let rect = CGRect(x: old.minX, y: y, width: max(old.width, needed.width), height: height)
        guard crop.contains(rect), rect != old,
              !fields.contains(where: { $0.id != field.id && $0.pageIndex == field.pageIndex && $0.bounds.intersects(rect) }),
              !page.annotations.contains(where: { $0.bounds.intersects(rect) }) else { return nil }
        return rect
    }

    private func setSize(_ points: Int?, for field: FormFieldSuggestion) {
        guard current?.id == field.id else { return }
        fields[position].tapTextSize = points
    }

    private func adjustments(_ field: FormFieldSuggestion) -> some View {
        VStack {
            HStack {
                Button(field.kind.title) { choosingType.toggle() }
                    .disabled(answers[field.id] != nil)
                if answers[field.id] != nil {
                    Button("Clear answer") { answers[field.id] = nil; dates[field.id] = nil }
                }
                Button("Remove", role: .destructive) { removing = true }
            }
            HStack {
                if choosingType {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach([FormFieldPlacementKind.date, .checkbox, .signature, .text, .multilineText].filter { $0 != field.kind }) { kind in
                                Button(kind.title) { setKind(kind, for: field) }.buttonStyle(.bordered)
                            }
                        }
                    }
                } else {
                    nudge("Left", "arrow.left") { change(x: -1) }
                    nudge("Right", "arrow.right") { change(x: 1) }
                    nudge("Up", "arrow.up") { change(y: 1) }
                    nudge("Down", "arrow.down") { change(y: -1) }
                }
            }
            HStack {
                Stepper("W \(Int(field.bounds.width))", onIncrement: { change(width: 4) }, onDecrement: { change(width: -4) })
                Stepper("H \(Int(field.bounds.height))", onIncrement: { change(height: 2) }, onDecrement: { change(height: -2) })
            }.monospacedDigit()
            HStack { textSize(field) }
        }.padding(.horizontal)
    }

    private func setKind(_ kind: FormFieldPlacementKind, for field: FormFieldSuggestion) {
        guard let index = fields.firstIndex(where: { $0.id == field.id }), index == position else { return }
        choosingType = false
        adjusting = false
        guard field.kind != kind else { return }
        fields[index].kind = kind
        fields[index].tapTextSize = fields[index].acceptsText ? preferredSize : nil
        fields[index].tapAlignment = nil
        fields[index].tapInk = nil
        dates[field.id] = nil
        if kind == .checkbox {
            let side = min(22, field.bounds.width, field.bounds.height)
            change(width: side - field.bounds.width, height: side - field.bounds.height)
        } else if field.kind == .checkbox {
            change(width: 120 - field.bounds.width, height: 24 - field.bounds.height)
        }
    }

    private func nudge(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 44, height: 44) }
            .accessibilityLabel(title).buttonRepeatBehavior(.enabled)
    }

    private func change(x: CGFloat = 0, y: CGFloat = 0, width: CGFloat = 0, height: CGFloat = 0) {
        guard let field = current, let crop = source?.page(at: page)?.bounds(for: .cropBox) else { return }
        var rect = field.bounds.offsetBy(dx: x, dy: y)
        rect.size.width = max(10, rect.width + width)
        rect.size.height = max(10, rect.height + height)
        fields[position].bounds = rect.limited(to: crop)
    }

    private func tapped(_ id: UUID) {
        guard let index = fields.firstIndex(where: { $0.id == id }) else { return }
        select(index)
        let kind = fields[index].kind
        typing = kind == .text || kind == .multilineText
        if kind == .checkbox { answers[id] = answers[id] == nil ? .check : nil }
        if kind == .signature { signing = true }
    }

    private func value(_ id: UUID) -> Binding<String> {
        Binding(get: {
            if case .text(let text) = answers[id] { return text }
            return ""
        }, set: { text in
            answers[id] = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : .text(text)
        })
    }

    @ViewBuilder private func controls(_ field: FormFieldSuggestion) -> some View {
        let id = field.id
        HStack {
            Button { select(position - 1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                .disabled(position == 0).accessibilityLabel("Previous")
            Spacer()
            VStack(spacing: 2) {
                Text(field.label).font(.headline).lineLimit(2)
                Text("Page \(field.pageIndex + 1) · \(position + 1) of \(fields.count)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Next") { select(position + 1) }
                .frame(minHeight: 44).disabled(position + 1 == fields.count).accessibilityIdentifier("tapFill.next")
        }
        Group {
            switch field.kind {
            case .text, .multilineText:
                HStack {
                    textSize(field)
                    TextField("Enter text", text: value(id), axis: field.kind == .multilineText ? .vertical : .horizontal)
                    .lineLimit(1...3).textFieldStyle(.roundedBorder).focused($typing)
                    .keyboardType(field.keyboard)
                    .textInputAutocapitalization(field.keyboard == .default ? .sentences : .never)
                    .autocorrectionDisabled(field.keyboard != .default)
                    .accessibilityIdentifier("tapFill.answer")
                    .id(id)
                }
            case .date:
                HStack { textSize(field) }
                HStack {
                    Button("Today") { setDate(.now, id: id) }
                    DatePicker("Date", selection: Binding(get: { dates[id] ?? .now }, set: { setDate($0, id: id) }), displayedComponents: .date)
                        .labelsHidden()
                    TextField("Date", text: value(id)).textFieldStyle(.roundedBorder).focused($typing)
                }
            case .checkbox:
                Button(answers[id] == nil ? "Check" : "Uncheck", systemImage: answers[id] == nil ? "square" : "checkmark.square.fill") {
                    tapped(id)
                }.accessibilityIdentifier("tapFill.check")
            case .signature:
                HStack {
                    Button("Sign", systemImage: "signature") { signing = true }.accessibilityIdentifier("tapFill.sign")
                    if let saved = session.savedSignature {
                        Button("Use saved signature") { answers[id] = .signature(saved) }
                    }
                    if answers[id] != nil { Button("Clear") { answers[id] = nil } }
                }
            }
        }
        .frame(minHeight: 44)
    }

    private func setDate(_ date: Date, id: UUID) {
        dates[id] = date
        answers[id] = .text(date.formatted(date: .numeric, time: .omitted))
    }
}
