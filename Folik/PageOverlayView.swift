import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct PageOverlayLink: View {
    @ObservedObject var session: DocumentSession

    var body: some View {
        Section {
            if let document = session.document, !session.isLocked, PageOverlay.permitted(document) {
                NavigationLink {
                    PageOverlayEditor(session: session)
                } label: {
                    Label("Watermarks & Page Numbers", systemImage: "text.badge.plus")
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("reader.share.overlays")
            } else {
                Label(PageOverlay.Failure.protected.localizedDescription, systemImage: "lock")
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text("Add a watermark, header, footer or page numbers to a separate copy.")
        }
    }
}

private struct PageOverlayEditor: View {
    @ObservedObject var session: DocumentSession
    @State private var options = PageOverlay()
    @State private var importing = false
    @State private var preview = false
    @State private var imageError = false

    var body: some View {
        Form {
            Section("Watermark") {
                Picker("Watermark", selection: $options.kind) {
                    Text("None").tag(PageOverlay.Kind.none)
                    Text("Text").tag(PageOverlay.Kind.text)
                    Text("Image").tag(PageOverlay.Kind.image)
                }.pickerStyle(.segmented)
                if options.kind == .text {
                    TextField("Watermark text", text: $options.text)
                        .accessibilityIdentifier("overlays.text")
                } else if options.kind == .image {
                    Button(options.image == nil ? "Choose Image…" : "Replace Image…", systemImage: "photo") { importing = true }
                        .accessibilityIdentifier("overlays.image")
                }
                if options.kind != .none {
                    VStack {
                        LabeledContent("Opacity", value: options.opacity.formatted(.percent.precision(.fractionLength(0))))
                        Slider(value: $options.opacity, in: 0.05...1, step: 0.05) { Text("Opacity") }
                            .accessibilityValue(options.opacity.formatted(.percent))
                        LabeledContent("Rotation", value: "\(Int(options.rotation))°")
                        Slider(value: $options.rotation, in: -180...180, step: 5) { Text("Rotation") }
                            .accessibilityValue("\(Int(options.rotation)) degrees")
                    }
                }
            }
            Section("Header & Footer") {
                TextField("Header", text: $options.header).accessibilityIdentifier("overlays.header")
                TextField("Footer", text: $options.footer).accessibilityIdentifier("overlays.footer")
            }
            Section {
                Toggle("Page numbers", isOn: $options.numbered).accessibilityIdentifier("overlays.numbers")
                if options.numbered {
                    NumberControls(options: $options, document: session.document)
                }
            }
            Section {
                TextField("All pages", text: $options.range).keyboardType(.numbersAndPunctuation)
                    .accessibilityLabel("Page range").accessibilityIdentifier("overlays.range")
            } header: { Text("Apply to pages") } footer: {
                Text("Leave blank for all pages or enter a range like 1-3, 5. The copy keeps all pages and flattens fields and annotations. Check for overlap in the preview.")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Watermarks & Numbers")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button { preview = true } label: {
                Text("Preview Copy").frame(maxWidth: .infinity, minHeight: 44)
            }.buttonStyle(.borderedProminent).padding().background(.bar)
                .accessibilityIdentifier("overlays.preview")
        }
        .navigationDestination(isPresented: $preview) { PageOverlayPreview(session: session, options: options) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 25_000_000 else {
                    throw PageOverlay.Failure.image
                }
                options.image = try Data(contentsOf: url)
            } catch { imageError = true }
        }
        .alert("Couldn’t Load Image", isPresented: $imageError) { Button("OK") {} } message: {
            Text(PageOverlay.Failure.image.localizedDescription)
        }
        .tint(FolikTheme.cobalt)
    }
}

private struct NumberControls: View {
    @Binding var options: PageOverlay
    let document: PDFDocument?

    var body: some View {
        Picker("Format", selection: $options.format) {
            ForEach(PageOverlay.Format.allCases, id: \.self) { Text($0.rawValue) }
        }
        Picker("Position", selection: $options.position) {
            ForEach(PageOverlay.Position.allCases, id: \.self) { Text($0.rawValue) }
        }
        Picker("Color", selection: $options.ink) {
            ForEach(PageOverlay.Ink.allCases, id: \.self) { Text($0.rawValue.capitalized) }
        }
        Stepper("Size: \(options.numberSize) pt", value: $options.numberSize, in: 8...36)
        Toggle("Skip cover", isOn: $options.skipCover)
            .disabled((document?.pageCount ?? 0) < 2)
        if !options.skipCover {
            Toggle("Use original page numbers", isOn: Binding(
                get: { options.start == nil }, set: { options.start = $0 ? nil : 1 }
            ))
        }
        if options.start != nil || options.skipCover {
            Stepper("Start at \(options.start ?? 1)", value: Binding(
                get: { options.start ?? 1 }, set: { options.start = $0 }
            ), in: 1...9999)
            Text("Selected pages count up in order. The total is the last printed number.").font(.footnote)
        }
        if let document {
            preview(document)
        }
    }

    private func preview(_ document: PDFDocument) -> some View {
        Group {
            switch render(document) {
            case .success(let sample):
                VStack(spacing: 10) {
                    Image(uiImage: sample.image).resizable().scaledToFit().frame(height: 208)
                        .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                        .padding(12).frame(maxWidth: .infinity)
                        .background(FolikTheme.canvas, in: RoundedRectangle(cornerRadius: 12))
                    Text(sample.caption).font(.subheadline.weight(.medium)).monospacedDigit()
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(sample.caption)
                .accessibilityIdentifier("numbers.live")
            case .failure(let error):
                Text(error.localizedDescription).foregroundStyle(.secondary)
            }
        }
    }

    private func render(_ document: PDFDocument) -> Result<(image: UIImage, caption: String), Error> {
        Result {
            guard PageOverlay.permitted(document) else { throw PageOverlay.Failure.protected }
            let pages = try options.selection(count: document.pageCount)
            guard let index = pages.first(where: { !options.skipCover || $0 > 0 }),
                  let page = document.page(at: index) else { throw PageOverlay.Failure.range }
            let number = options.number(at: index, selected: pages, count: document.pageCount)
            return (try options.livePreview(page: page, number: number), "Preview on page \(index + 1): \(number)")
        }
    }
}

private struct PageOverlayPreview: View {
    @EnvironmentObject private var library: DocumentLibrary
    @State private var adding = false
    @State private var savedName: String?
    @State private var showResult = false
    @ObservedObject var session: DocumentSession
    let options: PageOverlay
    @State private var url: URL?
    @State private var page = 0
    @State private var count = 0
    @State private var error: String?
    @State private var saving = false
    @State private var sharing = false
    @State private var handedOff = false

    var body: some View {
        VStack {
            if let url {
                ReadOnlyPDFPreview(url: url, pageIndex: page)
                    .accessibilityLabel("Marked copy, page \(page + 1) of \(count)")
                HStack {
                    Button("Previous") { page -= 1 }.disabled(page == 0)
                    Spacer()
                    Text("\(page + 1) of \(count)").monospacedDigit()
                    Spacer()
                    Button("Next") { page += 1 }.disabled(page + 1 >= count)
                }.frame(minHeight: 44).padding(.horizontal)
                if options.numbered {
                    Button(adding ? "Saving…" : "Save Copy to Library") {
                        adding = true
                        Task {
                            let copies = await library.importDocuments(at: [url])
                            savedName = copies.first?.url.lastPathComponent
                            adding = false
                            showResult = true
                        }
                    }
                    .frame(minHeight: 44)
                    .disabled(adding || library.isImporting || savedName != nil)
                    .accessibilityIdentifier("numbers.library")
                    .alert(savedName == nil ? "Couldn’t Save Copy" : "Saved to Library", isPresented: $showResult) {
                        Button("OK") {}
                    } message: {
                        Text(savedName ?? library.errorMessage ?? "Try again when the library is ready.")
                    }
                }
                HStack {
                    Button("Save to Files…") { handedOff = true; saving = true }
                        .accessibilityIdentifier("overlays.save")
                    Button("Share Copy") { handedOff = true; sharing = true }
                        .buttonStyle(.borderedProminent).accessibilityIdentifier("overlays.share")
                }.buttonStyle(.bordered).controlSize(.large).padding(.bottom)
                    .sheet(isPresented: $sharing) { ActivityView(urls: [url]).ignoresSafeArea() }
                    .sheet(isPresented: $saving) { OverlaySavePicker(url: url) }
            } else if let error {
                ContentUnavailableView("Couldn’t Prepare Copy", systemImage: "doc", description: Text(error))
            } else {
                ProgressView("Preparing copy…")
            }
        }
        .navigationTitle("Preview Copy")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard url == nil else { return }
            do {
                guard let doc = session.document, !session.isLocked, PageOverlay.permitted(doc) else { throw PageOverlay.Failure.protected }
                count = doc.pageCount
                page = try options.selection(count: count).first(where: { !options.numbered || !options.skipCover || $0 > 0 }) ?? 0
                let current = try await session.documentForImageExport()
                try Task.checkCancellation()
                guard current === doc, PageOverlay.permitted(current), let data = current.dataRepresentation() else {
                    throw PageOverlay.Failure.geometry
                }
                let name = session.item.url.deletingPathExtension().lastPathComponent
                let worker = Task.detached(priority: .userInitiated) { [options] in try options.export(data, name: name) }
                let output = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                if Task.isCancelled { DocumentExporter.removeExport(at: output) } else { url = output }
            } catch { self.error = error.localizedDescription }
        }
        .onDisappear {
            guard let url, !saving, !sharing else { return }
            if handedOff || adding { DocumentExporter.removeExportAfterHandoff(at: url) }
            else { DocumentExporter.removeExport(at: url) }
            self.url = nil
        }
    }
}

private struct OverlaySavePicker: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: [url], asCopy: true)
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}