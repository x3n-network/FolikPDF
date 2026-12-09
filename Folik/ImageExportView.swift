import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct ImageExportView: View {
    private enum Scope: String, CaseIterable, Identifiable {
        case current = "Current page", selected = "Selected pages", all = "All pages"
        var id: Self { self }
    }

    var initialURL: URL? = nil
    var session: DocumentSession? = nil
    var currentPage: Int? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var loadedInitial = false
    @State private var document: PDFDocument?
    @State private var name = ""
    @State private var scope: Scope = .all
    @State private var range = ""
    @State private var format: PDFImageFormat = .png
    @State private var quality: PDFJPEGQuality = .standard
    @State private var size: PDFImageSize = .standard
    @State private var choosing = false
    @State private var sharing = false
    @State private var saving = false
    @State private var saved = false
    @State private var handedOff = false
    @State private var task: Task<Void, Never>?
    @State private var status = ""
    @State private var error: String?
    @State private var result: PDFImageExporter.Result?

    var body: some View {
        NavigationStack {
            Form {
                if let result {
                    preview(result)
                } else {
                    options.disabled(task != nil)
                    if let validationMessage {
                        Section { Text(validationMessage).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
                if let error { Section { ProcessingErrorView(message: error).accessibilityIdentifier("exportImages.error") } }
                if task != nil {
                    Section { ProcessingStatusView(status: status) { task?.cancel() } }
                }
            }
            .navigationTitle(LibraryTool.exportImages.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .disabled(task != nil)
                        .accessibilityIdentifier("exportImages.done")
                }
            }
            .safeAreaInset(edge: .bottom) {
                if result == nil {
                    Button("Export Images", action: run)
                        .buttonStyle(.borderedProminent).frame(minHeight: 44).padding(8)
                        .frame(maxWidth: .infinity).background(.bar)
                        .disabled(task != nil || (try? pageIndices()) == nil)
                        .accessibilityIdentifier("exportImages.run")
                }
            }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.pdf]) { selection in
                switch selection {
                case .success(let url): load(url)
                case .failure(let failure): error = failure.localizedDescription
                }
            }
            .sheet(isPresented: $sharing) {
                if let result { ActivityView(urls: result.urls).ignoresSafeArea() }
            }
            .sheet(isPresented: $saving) {
                if let result {
                    ImageFilesPicker(urls: result.urls) {
                        saved = true
                        UIAccessibility.post(notification: .announcement, argument: "Images saved")
                    }
                    .ignoresSafeArea()
                }
            }
            .interactiveDismissDisabled(task != nil)
            .onAppear(perform: loadInitial)
        }
        .onDisappear { task?.cancel(); discardResult() }
    }

    private var options: some View {
        Group {
            Section {
                if !name.isEmpty { Label(name, systemImage: "doc") }
                if session == nil {
                    Button(document == nil ? "Choose PDF" : "Choose Another PDF") { choosing = true }
                        .frame(minHeight: 44).accessibilityIdentifier("exportImages.choose")
                }
            } footer: {
                Text("Images are created on your device. Your PDF stays unchanged.")
            }
            Section {
                Picker("Pages", selection: $scope) {
                    ForEach(Scope.allCases.filter { $0 != .current || currentPage != nil }) { Text($0.rawValue).tag($0) }
                }.accessibilityIdentifier("exportImages.scope")
                if scope == .selected {
                    TextField("Page range (1-3, 5)", text: $range)
                        .keyboardType(.numbersAndPunctuation)
                        .accessibilityIdentifier("exportImages.range")
                }
                if let document { Text("\(document.pageCount) pages in this PDF").font(.footnote).foregroundStyle(.secondary) }
            }
            Section {
                Picker("Format", selection: $format) {
                    ForEach(PDFImageFormat.allCases) { Text($0.rawValue).tag($0) }
                }.accessibilityIdentifier("exportImages.format")
                if format == .jpeg {
                    Picker("JPEG quality", selection: $quality) {
                        ForEach(PDFJPEGQuality.allCases) { Text($0.rawValue).tag($0) }
                    }.accessibilityIdentifier("exportImages.quality")
                }
                Picker("Size", selection: $size) {
                    ForEach(PDFImageSize.allCases) { Text($0.rawValue).tag($0) }
                }.accessibilityIdentifier("exportImages.size")
            } footer: {
                Text("Large pages are scaled down to fit the image size limit (up to 4,096 pixels per side).")
            }
        }
    }

    private func preview(_ result: PDFImageExporter.Result) -> some View {
        let count = result.urls.count
        let bytes = ByteCountFormatter.string(fromByteCount: result.bytes, countStyle: .file)
        return Group {
            Section("First image") {
                Text("\(count) \(count == 1 ? "image" : "images"), \(bytes)")
                    .accessibilityIdentifier("exportImages.summary")
                Image(result.preview, scale: 1, label: Text("First exported page"))
                    .resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 240)
                    .accessibilityIdentifier("exportImages.preview")
                if result.scaledDown {
                    Text("Large pages were scaled down to fit the image size limit.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                Button(count == 1 ? "Share Image" : "Share Images") { handedOff = true; sharing = true }
                    .frame(minHeight: 44).accessibilityIdentifier("exportImages.share")
                Button("Save to Files…") { handedOff = true; saving = true }
                    .frame(minHeight: 44).accessibilityIdentifier("exportImages.save")
                if saved { Label("Saved to Files", systemImage: "checkmark.circle") }
                Button("Export More Pages", action: discardResult)
                    .frame(minHeight: 44).accessibilityIdentifier("exportImages.again")
            }
        }
    }

    private var validationMessage: String? {
        guard document != nil, scope != .selected || !range.isEmpty else { return nil }
        do { _ = try pageIndices(); return nil }
        catch { return error.localizedDescription }
    }

    private func pageIndices() throws -> [Int] {
        guard let document else { throw PDFProcessingError.invalid }
        switch scope {
        case .current:
            guard let currentPage, (0..<document.pageCount).contains(currentPage) else { throw PDFImageExportError.range }
            return [currentPage]
        case .selected:
            return try PDFImageExporter.parseRange(range, pageCount: document.pageCount)
        case .all:
            guard document.pageCount <= PDFImageExporter.maximumPages else { throw PDFImageExportError.pageLimit }
            return Array(0..<document.pageCount)
        }
    }

    private func loadInitial() {
        guard !loadedInitial else { return }
        loadedInitial = true
        if let session {
            scope = currentPage == nil ? .all : .current
            status = "Reading PDF…"
            task = Task {
                defer { task = nil }
                do {
                    document = try await session.documentForImageExport()
                    name = session.item.displayName
                } catch { self.error = error.localizedDescription }
            }
        } else if let initialURL { load(initialURL) }
    }

    private func load(_ url: URL) {
        document = nil; error = nil; name = ""; range = ""; scope = .all
        status = "Reading PDF…"
        task = Task {
            defer { task = nil }
            do {
                let data = try await Task.detached {
                    try PDFConverter.readFile(url, maximumBytes: PDFProcessing.maximumBytes)
                }.cancellableValue
                try Task.checkCancellation()
                document = try PDFImageExporter.open(data)
                name = url.deletingPathExtension().lastPathComponent
            } catch is CancellationError { } catch { self.error = error.localizedDescription }
        }
    }

    private func run() {
        guard task == nil, let document, let pages = try? pageIndices() else { return }
        error = nil
        status = "Preparing images…"
        let name = name, pageCount = document.pageCount, format = format, size = size, quality = quality
        let render: @MainActor @Sendable (Int, PDFImageSize) throws -> (CGImage, Bool) = { index, size in
            try autoreleasepool {
                guard let page = document.page(at: index) else { throw PDFProcessingError.invalid }
                return try PDFImageExporter.render(page, size: size)
            }
        }
        let report: @MainActor @Sendable (Int, Int) -> Void = { page, total in
            status = "Exporting image \(page) of \(total)…"
            if page == 1 || page.isMultiple(of: 20) {
                UIAccessibility.post(notification: .announcement, argument: status)
            }
        }
        task = Task {
            defer { task = nil }
            do {
                let worker = Task.detached(priority: .userInitiated) {
                    try await PDFImageExporter.export(name: name, pageCount: pageCount, indices: pages, format: format,
                                                     size: size, quality: quality, renderPage: render, progress: report)
                }
                let output = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                if Task.isCancelled {
                    if let first = output.urls.first { DocumentExporter.removeExport(at: first) }
                    throw CancellationError()
                }
                result = output
                UIAccessibility.post(notification: .announcement, argument: "Image preview ready")
            } catch is CancellationError {
                UIAccessibility.post(notification: .announcement, argument: "Export canceled")
            } catch { self.error = error.localizedDescription }
        }
    }

    private func discardResult() {
        if let first = result?.urls.first {
            if handedOff { DocumentExporter.removeExportAfterHandoff(at: first) }
            else { DocumentExporter.removeExport(at: first) }
        }
        result = nil; saved = false; handedOff = false; error = nil
    }
}

private struct ImageFilesPicker: UIViewControllerRepresentable {
    let urls: [URL]
    let didSave: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(didSave: didSave) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: urls, asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let didSave: () -> Void
        init(didSave: @escaping () -> Void) { self.didSave = didSave }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if !urls.isEmpty { didSave() }
        }
    }
}
