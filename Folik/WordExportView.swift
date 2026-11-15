import SwiftUI
import UniformTypeIdentifiers

/// DOCX stays in memory until the user explicitly chooses a destination in Files.
private struct WordExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [UTType(filenameExtension: "docx") ?? .data] }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct WordExportView: View {
    var initialURL: URL? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var loadedInitial = false
    @State private var source: Data?
    @State private var sourceName = "Document"
    @State private var choosing = false
    @State private var exporting = false
    @State private var recognizeScans = true
    @State private var mode: WordExportMode = .editableLayout
    @State private var busy = false
    @State private var status = ""
    @State private var error: String?
    @State private var saved = false
    @State private var result: WordExportResult?

    @State private var task: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("Converted entirely on your device", systemImage: "lock.shield")
                    Text("Nothing is uploaded. Your original PDF stays unchanged. Choosing a cloud drive in Files is optional and controlled by you.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("PDF source") {
                    if source != nil { Label(sourceName, systemImage: "doc.text") }
                    Button(source == nil ? "Choose PDF" : "Choose Another PDF") { choosing = true }
                        .disabled(busy).accessibilityIdentifier("word.choose")
                    if mode == .editableLayout || mode == .plainText {
                        Toggle("Recognize scanned pages", isOn: $recognizeScans)
                            .disabled(busy)
                            .onChange(of: recognizeScans) { _, _ in result = nil; saved = false }
                        Text("On-device OCR is used only on pages without selectable text. Recognition can make mistakes.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Conversion style") {
                    Picker("Conversion style", selection: $mode) {
                        ForEach([WordExportMode.editableLayout, .plainText], id: \.self) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .disabled(busy)
                    .accessibilityIdentifier("word.mode")
                    .onChange(of: mode) { _, _ in result = nil; saved = false }
                    Text(modeExplanation)
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if busy {
                    Section {
                        ProgressView(status).accessibilityIdentifier("word.progress")
                        Button("Cancel Conversion") { task?.cancel() }
                    }
                }
                if let error { Section { Text(error).foregroundStyle(.red).accessibilityIdentifier("word.error") } }
                if let result {
                    Section("Conversion notes") {
                        LabeledContent("Source pages", value: result.pageCount.formatted())
                        LabeledContent("Pages recognized with OCR", value: result.recognizedPageCount.formatted())
                        ForEach(Array(result.warnings.enumerated()), id: \.offset) { _, warning in
                            Text(warning).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Section("Text excerpt — not a layout preview") {
                        Text(result.textPreview).font(.footnote).textSelection(.enabled)
                            .accessibilityIdentifier("word.excerpt")
                    }
                    Section {
                        Button("Save Word Document…") { exporting = true }
                            .accessibilityIdentifier("word.save")
                        if saved { Label("Word document saved", systemImage: "checkmark.circle").accessibilityIdentifier("word.saved") }
                    }
                }
            }
            .navigationTitle("Export to Word")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { task?.cancel(); dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button(result == nil ? "Convert to Word" : "Convert Again", action: convert)
                    .buttonStyle(.borderedProminent).padding()
                    .frame(maxWidth: .infinity).background(.bar)
                    .disabled(busy || source == nil)
                    .accessibilityIdentifier("word.convert")
            }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.pdf]) { selection in
                switch selection {
                case .success(let url): load(url)
                case .failure(let failure): error = failure.localizedDescription
                }
            }
            .fileExporter(isPresented: $exporting,
                          document: result.map { WordExportDocument(data: $0.data) },
                          contentType: UTType(filenameExtension: "docx") ?? .data,
                          defaultFilename: sourceName + ".docx") { outcome in
                switch outcome {
                case .success: saved = true
                case .failure(let failure): error = failure.localizedDescription
                }
            }
            .interactiveDismissDisabled(busy)
            .onDisappear { task?.cancel() }
            .onAppear {
                guard !loadedInitial else { return }
                loadedInitial = true
                if let initialURL { load(initialURL) }
            }
        }
    }

    private func load(_ url: URL) {
        guard !busy else { return }
        busy = true; error = nil; result = nil; saved = false
        status = "Reading PDF…"
        task = Task {
            defer { busy = false }
            do {
                let data = try await Task.detached {
                    let data = try PDFConverter.readFile(url, maximumBytes: PDFProcessing.maximumBytes)
                    _ = try PDFProcessing.document(data)
                    return data
                }.cancellableValue
                try Task.checkCancellation()
                source = data
                sourceName = url.deletingPathExtension().lastPathComponent
            } catch is CancellationError { }
            catch { self.error = error.localizedDescription }
        }
    }

    private func convert() {
        guard let source, !busy else { return }
        busy = true; error = nil; result = nil; saved = false
        status = "Reconstructing Word content…"
        let useOCR = recognizeScans
        let selectedMode = mode
        task = Task {
            defer { busy = false }
            do {
                let converted = try await PDFWordExporter.convert(source, mode: selectedMode, recognizeScans: useOCR) { page, total in
                    await MainActor.run { status = "Converting page \(page) of \(total)…" }
                }
                try Task.checkCancellation()
                result = converted
            } catch is CancellationError { }
            catch { self.error = error.localizedDescription }
        }
    }

    private var modeExplanation: String {
        switch mode {
        case .editableLayout:
            "Reconstructs editable text boxes and supported individual images at their PDF positions, with recovered fonts, sizes, colors, and page dimensions. This is not a screenshot of each page. Fonts may be substituted; unsupported graphics, image features, table structure, forms, and signatures may differ or be omitted. Review in Word or Pages."

        case .plainText:
            "Recovers plain editable text with source page breaks. Original formatting, images, tables, columns, forms, signatures, annotations, and precise layout are not recreated."
        }
    }
}
