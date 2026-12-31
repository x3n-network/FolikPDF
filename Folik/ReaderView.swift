import PDFKit
import SwiftUI
import UIKit

enum ReaderPanel: String, Identifiable {
    case pages
    case outline
    case search
    case annotations
    case forms

    var id: Self { self }
    var title: String {
        switch self {
        case .pages: "Pages"
        case .outline: "Contents"
        case .search: "Find"
        case .annotations: "Annotations"
        case .forms: "Forms"
        }
    }
    var icon: String {
        switch self {
        case .pages: "square.grid.2x2"
        case .outline: "list.bullet.indent"
        case .search: "magnifyingglass"
        case .annotations: "pencil.and.list.clipboard"
        case .forms: "list.clipboard"
        }
    }
}

private struct ReaderTaskToolbar<Actions: View, Secondary: View, FullScreen: View>: ViewModifier {
    let actions: Actions
    let secondary: Secondary
    let fullScreen: FullScreen

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.modifier(ReaderAxisTaskToolbar(actions: actions, secondary: secondary, fullScreen: fullScreen))
        } else {
            content.toolbar {
                ToolbarItem(placement: .topBarTrailing) { fullScreen }
                ToolbarItemGroup(placement: .bottomBar) { actions }
                ToolbarItemGroup(placement: .bottomBar) { secondary }
            }
        }
    }
}

@available(iOS 27.1, *)
private struct ReaderAxisTaskToolbar<Actions: View, Secondary: View, FullScreen: View>: ViewModifier {
    @Environment(\.toolbarVerticalEdge) private var verticalEdge
    let actions: Actions
    let secondary: Secondary
    let fullScreen: FullScreen

    func body(content: Content) -> some View {
        // A shorter bottom-bar group still sits at the bottom of a vertical
        // rail. Keep secondary actions in overflow so they clear page navigation.
        content.toolbar {
            if verticalEdge != nil {
                ToolbarItemGroup(placement: .primaryAction) { actions }
                ToolbarOverflowMenu {
                    secondary
                    fullScreen
                }
            } else {
                ToolbarItem(placement: .topBarTrailing) { fullScreen }
                ToolbarItemGroup(placement: .bottomBar) { actions }
                ToolbarItemGroup(placement: .bottomBar) { secondary }
            }
        }
    }
}

private enum ReaderActionFocus: Hashable { case fill, build, pages, search, annotations }

struct ReaderView: View {
    @Environment(RatingUsage.self) private var ratings: RatingUsage?
    @State private var countedSave = false
    @StateObject private var session: DocumentSession
    @EnvironmentObject private var library: DocumentLibrary
    private let initialPanel: ReaderPanel?
    private let initialPageIndex: Int?
    private let initialSearchQuery: String?
    private let showScanActions: Bool
    private let scanAction: ((LibraryPDFTool) -> Void)?
    @State private var scanActionsDismissed = false
    @State private var startingScanAction = false
    private let startInFormBuilder: Bool
    private let finishForm: ((LibraryDocument) -> Void)?
    @State private var namingForm = false
    @State private var formName = ""
    @State private var formFinishError: String?
    @Environment(\.dismiss) private var dismiss
    @AccessibilityFocusState private var exportFocused: Bool
    @State private var leaving = false
    @State private var presentedPanel: ReaderPanel?
    @State private var fullScreenRequested = false
    @State private var passwordPromptPresented = false
    @State private var isExporting = false
    @State private var exportTask: Task<Void, Never>?
    @State private var cancellingExport = false
    @State private var preparedExport: PreparedExport?
    @State private var showingHistory = false
    @State private var showingInfo = false
    @State private var pendingLibraryShare: Bool
    @State private var showingShareOptions = false
    @AppStorage("share.hideFieldBorders") private var hideFieldBorders = false
    @State private var copyOptions = PDFShareOptions()
    private var invalidName: Bool {
        !copyOptions.name.isEmpty && (try? copyOptions.filename()) == nil
    }
    private var invalidRange: Bool {
        !copyOptions.range.isEmpty && (try? PDFImageExporter.parseRange(copyOptions.range, pageCount: session.pageCount)) == nil
    }
    private var flattenedMode: DocumentExportMode { hideFieldBorders ? .borderless : .flattened }
    @State private var pendingExportMode: DocumentExportMode?
    @State private var pendingImageExport: ReaderImageExport?
    @State private var presentedImageExport: ReaderImageExport?
    @State private var pendingPreviewExport: URL?
    @State private var reviewingSmallText: FormField?
    @State private var signatureReviewID: String?
    @State private var reviewRequiredAfterShare = false
    @State private var pageOrganizerPresented = false
    @State private var pageOrganizerPending = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var viewportWidth: CGFloat = 0
    @State private var panelOrigin: ReaderActionFocus = .fill
    @AccessibilityFocusState private var focusedPanel: ReaderActionFocus?
    #if DEBUG
    @StateObject private var pdfProbe = ReaderPDFProbe()
    @State private var testWidth: CGFloat = 951
    #endif

    private var showsScanSuggestions: Bool {
        showScanActions && !scanActionsDismissed && !session.isLocked && !session.isPreparingDocument
    }

    private var canReadFullScreen: Bool {
        session.document != nil && !session.isPreparingDocument && !session.isLocked &&
        presentedPanel == nil && finishForm == nil && !showsScanSuggestions &&
        session.formMode != .build && !session.isDrawingEnabled &&
        !session.isAnnotationEditingEnabled && !session.isPlacementActive &&
        !session.isModified && !session.isSaving && !session.saveFailed && !isExporting && !leaving
    }

    private var isFullScreen: Bool { fullScreenRequested && canReadFullScreen }
    private var allowsReadingTap: Bool {
        canReadFullScreen && !showingShareOptions && preparedExport == nil && presentedImageExport == nil &&
        !passwordPromptPresented && !namingForm && !pageOrganizerPresented && !pageOrganizerPending &&
        session.errorMessage == nil
    }

    private func toggleFullScreenFromPage() {
        guard allowsReadingTap else { return }
        fullScreenRequested.toggle()
    }

    private var usesCompanion: Bool { viewportWidth >= 620 && !dynamicTypeSize.isAccessibilitySize }
    private var companionWidth: CGFloat {
        min(420, max(280, viewportWidth * (session.formMode == .build && presentedPanel == .forms ? 0.42 : 0.34)))
    }

    init(item: LibraryDocument, openSharing: Bool = false, startInFormBuilder: Bool = false, finishForm: ((LibraryDocument) -> Void)? = nil, initialPanel: ReaderPanel? = nil, initialPageIndex: Int? = nil, initialSearchQuery: String? = nil, showScanActions: Bool = false, scanAction: ((LibraryPDFTool) -> Void)? = nil) {
        _pendingLibraryShare = State(initialValue: openSharing)
        self.initialPanel = initialPanel
        self.initialPageIndex = initialPageIndex
        self.initialSearchQuery = initialSearchQuery
        self.showScanActions = showScanActions
        self.scanAction = scanAction
        self.startInFormBuilder = startInFormBuilder
        self.finishForm = finishForm
        #if DEBUG
        var failNextSave = ProcessInfo.processInfo.arguments.contains("--ui-test-save-failure")
        _session = StateObject(wrappedValue: DocumentSession(item: item, annotationSaveDelay: .milliseconds(250), deferredPreparation: true) { document, url in
            if failNextSave { failNextSave = false; throw CocoaError(.fileWriteOutOfSpace) }
            try PDFDocumentPersistence.save(document, to: url)
        })
        #else
        _session = StateObject(wrappedValue: DocumentSession(item: item, annotationSaveDelay: .milliseconds(250), deferredPreparation: true))
        #endif
    }

    var body: some View {
        HStack(spacing: 0) {
            // Keep the real PDFKit viewport at the same structural identity in every task and width.
            documentCanvas
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(!isExporting && !session.isPreparingDocument)
            if usesCompanion, let presentedPanel {
                Divider()
                Group {
                    if presentedPanel == .forms && session.formMode == .fill {
                        ReaderFillCompanion(session: session, close: { self.presentedPanel = nil })
                    } else {
                        ReaderInspector(panel: presentedPanel, session: session,
                                        close: { self.presentedPanel = nil }, organizePages: requestPageOrganizer,
                                        isCompanion: true)
                    }
                }
                .frame(width: companionWidth)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("reader.companion")
                .transition(.move(edge: .trailing))
            }
        }
        .overlay(alignment: .topTrailing) {
            if isFullScreen {
                Button { fullScreenRequested = false } label: {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(.regularMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(FolikTheme.ink)
                .accessibilityLabel("Show reading controls")
                .accessibilityIdentifier("reader.exitFullScreen")
                .padding(8)
            }
        }
        .animation(reduceMotion || dynamicTypeSize.isAccessibilitySize ? nil : .easeOut(duration: 0.18), value: presentedPanel)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { viewportWidth = $0 }
        #if DEBUG
        .frame(width: ProcessInfo.processInfo.arguments.contains("--ui-test-reader-resize") ? testWidth : nil)
        .safeAreaInset(edge: .top) {
            if ProcessInfo.processInfo.arguments.contains("--ui-test-reader-continuity") {
                VStack(spacing: 4) {
                    if ProcessInfo.processInfo.arguments.contains("--ui-test-reader-resize") {
                        Text("Controlled reader width · not a real fold").font(.caption2)
                    }
                    HStack {
                        Button("Seed") { pdfProbe.seed() }.accessibilityIdentifier("reader.probe.seed")
                        Button("Inspect") { pdfProbe.inspect() }.accessibilityIdentifier("reader.probe.inspect")
                        if ProcessInfo.processInfo.arguments.contains("--ui-test-reader-resize") {
                            Button("Compact") { testWidth = 382 }.accessibilityIdentifier("reader.probe.compact")
                            Button("Expanded") { testWidth = 951 }.accessibilityIdentifier("reader.probe.expanded")
                        }
                    }
                    Text(pdfProbe.snapshot).font(.caption2).accessibilityIdentifier("reader.probe.snapshot")
                }
            }
        }
        #endif
        .background(FolikTheme.canvas)
        .navigationTitle(session.item.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(finishForm != nil || session.isModified || session.saveFailed || session.isSaving || leaving)
        .toolbar {
            if !isFullScreen { readerToolbar }
        }
        .modifier(ReaderTaskToolbar(
            actions: Group { if !isFullScreen { readerTaskActions } },
            secondary: Group { if !isFullScreen { secondaryReaderActions } },
            fullScreen: Group {
                if canReadFullScreen && !isFullScreen {
                    Button("Full Screen", systemImage: "arrow.up.left.and.arrow.down.right") {
                        fullScreenRequested = true
                    }
                    .accessibilityIdentifier("reader.enterFullScreen")
                }
            }
        ))
        .toolbarVisibility(isFullScreen ? .hidden : .automatic, for: .navigationBar, .bottomBar)
        .safeAreaInset(edge: .top, spacing: 0) {
            if showsScanSuggestions { scanNextActions }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !isFullScreen {
                ReaderBottomChrome(session: session, presentedPanel: $presentedPanel)
                    .disabled(isExporting || session.isPreparingDocument)
            }
        }
        .onChange(of: canReadFullScreen) { _, canRead in
            if !canRead { fullScreenRequested = false }
        }
        .sheet(item: compactPanelBinding, onDismiss: presentPendingPageOrganizer) { panel in
            NavigationStack {
                ReaderInspector(
                    panel: panel,
                    session: session,
                    close: { presentedPanel = nil },
                    organizePages: requestPageOrganizer
                )
            }
            .presentationDetents(panel == .forms || dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $namingForm) {
            NavigationStack {
                Form {
                    Section("Form name") {
                        TextField("Filename", text: $formName)
                            .accessibilityIdentifier("fillable.filename")
                        Text("Your working copy is already in the library. Finish keeps your latest fields and values, then opens Fill so you can try the form.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let formFinishError { Section { ProcessingErrorView(message: formFinishError) } }
                }
                .navigationTitle("Finish Form")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Keep Editing") { namingForm = false }.disabled(leaving)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Finish") {
                            leaving = true
                            Task {
                                defer { leaving = false }
                                guard await session.saveForSharing() else {
                                    formFinishError = session.saveStatus
                                    return
                                }
                                do {
                                    let renamed = try library.rename(session.item, to: formName)
                                    namingForm = false
                                    finishForm?(renamed)
                                } catch { formFinishError = error.localizedDescription }
                            }
                        }
                        .disabled(leaving || (try? PDFConverter.fileName(formName)) == nil)
                        .accessibilityIdentifier("fillable.finishNaming")
                    }
                }
            }
            .interactiveDismissDisabled(leaving)
        }
        .sheet(isPresented: $passwordPromptPresented) {
            PasswordPrompt(session: session)
                .interactiveDismissDisabled(session.isLocked)
        }
        .sheet(isPresented: $showingShareOptions, onDismiss: {
            if let id = signatureReviewID {
                signatureReviewID = nil
                session.selectFillField(id)
                return
            }
            if reviewRequiredAfterShare {
                reviewRequiredAfterShare = false
                presentedPanel = nil
                session.goToNextIncompleteFormField()
                return
            }
            if let url = pendingPreviewExport {
                pendingPreviewExport = nil
                preparedExport = PreparedExport(url: url)
                return
            }
            if let pendingImageExport {
                self.pendingImageExport = nil
                presentedImageExport = pendingImageExport
                return
            }
            if pendingExportMode == nil { exportFocused = true }
            if let mode = pendingExportMode {
                pendingExportMode = nil
                prepareExport(mode)
            }
        }) {
            NavigationStack {
                List {
                    Section {
                        Label(session.item.url.lastPathComponent, systemImage: "doc")
                            .font(.headline)
                            .textSelection(.enabled)
                        TextField("Copy name (optional)", text: $copyOptions.name)
                            .autocorrectionDisabled().submitLabel(.done)
                            .accessibilityIdentifier("share.copyName")
                    } footer: {
                        if invalidName {
                            Text("Use a shorter filename without slashes, colons or a leading dot.").foregroundStyle(.red)
                        } else {
                            Text("Your latest changes are saved before sharing. Naming a copy won’t rename the original.")
                        }
                    }
                    ShareFieldChecks(session: session, editing: $reviewingSmallText) { field in
                        signatureReviewID = field.id
                        showingShareOptions = false
                    }
                    if session.remainingRequiredFormFieldCount > 0 {
                        Section {
                            Label("\(session.remainingRequiredFormFieldCount) required field\(session.remainingRequiredFormFieldCount == 1 ? "" : "s") unanswered", systemImage: "list.clipboard")
                            Button("Review required fields") {
                                reviewRequiredAfterShare = true
                                showingShareOptions = false
                            }.accessibilityIdentifier("share.reviewRequired")
                        } footer: { Text("You can review them now or share the form as it is.") }
                    }
                    Section {
                        shareOption("Keep fields editable", detail: "Recipients can continue filling fields and editing annotations.", icon: "square.and.arrow.up", mode: .editable)
                            .accessibilityIdentifier("reader.share.editable")
                        exportPreviewLink("Preview editable copy", mode: .editable)
                    }
                    .disabled(invalidName || !copyOptions.range.isEmpty)
                    Section {
                        if session.pageCount > 1 {
                            HStack {
                                Text("Pages")
                                TextField("All or 1-3, 5", text: $copyOptions.range)
                                    .multilineTextAlignment(.trailing).autocorrectionDisabled().submitLabel(.done)
                                    .accessibilityLabel("Pages to share").accessibilityIdentifier("share.pages")
                            }
                            if invalidRange {
                                Text("Enter up to \(PDFImageExporter.maximumPages) pages from 1 to \(session.pageCount), or clear for all.").foregroundStyle(.red).font(.footnote)
                            }
                        }
                        Toggle("Hide field borders", isOn: $hideFieldBorders)
                            .accessibilityIdentifier("reader.share.hideBorders")
                        shareOption("Make entries part of the page", detail: "Creates a flattened PDF with your answers and annotations fixed in place.", icon: "checkmark.seal", mode: flattenedMode)
                            .accessibilityIdentifier("reader.share.flattened")
                            .disabled(invalidName || invalidRange)
                        Button {
                            copyOptions = copyOptions.currentPage(index: session.pageIndex)
                            pendingExportMode = flattenedMode
                            showingShareOptions = false
                        } label: {
                            Label("Share Current Page", systemImage: "doc")
                            Spacer()
                            Text("Page \(session.pageIndex + 1)").foregroundStyle(.secondary)
                        }
                        .accessibilityIdentifier("reader.share.currentPage")
                        .disabled(invalidName || !(0..<session.pageCount).contains(session.pageIndex))
                        exportPreviewLink("Preview flattened copy", mode: flattenedMode)
                            .disabled(invalidName || invalidRange)
                    } header: {
                        Text("Flattened copy")
                    } footer: {
                        if !copyOptions.range.isEmpty { Text("Clear Pages to share an editable copy.") }
                        Text("Hide borders and shading on text fields. Printed lines and checkboxes stay visible.")
                    }
                    Section {
                        Button(LibraryTool.exportImages.title, systemImage: LibraryTool.exportImages.icon) {
                            pendingImageExport = ReaderImageExport(pageIndex: session.pageIndex)
                            showingShareOptions = false
                        }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("tools.exportImages")
                    }
                    PageOverlayLink(session: session)
                }
                .task { session.noteFormEditing() }
                .sheet(item: $reviewingSmallText) { field in FillAnswerSheet(session: session, currentID: field.id) }
                .scrollDismissesKeyboard(.immediately)
                .navigationTitle("Share PDF")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showingShareOptions = false }
                    }
                }
            }
            .presentationDetents([.large])
        }
        .sheet(item: $presentedImageExport, onDismiss: { exportFocused = true }) { request in
            ImageExportView(session: session, currentPage: request.pageIndex)
        }
        .sheet(item: $preparedExport, onDismiss: { exportFocused = true }) { export in
            ActivityView(urls: [export.url], removeAfterSharing: true)
                .ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $pageOrganizerPresented) {
            PageOrganizerView(sourceURL: session.item.url)
        }
        .overlay(alignment: .top) {
            if session.isPreparingDocument {
                ProgressView("Preparing document tools…").padding(12).background(.regularMaterial, in: Capsule())
                    .accessibilityIdentifier("reader.preparingTools")
            }
        }
        .task {
            await session.prepareForReading()
            guard !Task.isCancelled else { return }
            passwordPromptPresented = session.isLocked
            if pendingLibraryShare, !session.isLocked, session.document != nil {
                pendingLibraryShare = false
                showingShareOptions = true
            } else if startInFormBuilder { session.setFormMode(.build); session.beginFormLayoutEditing() }
            else if let initialSearchQuery {
                presentedPanel = .search
                if let initialPageIndex { session.goToPage(initialPageIndex) }
                session.search(for: initialSearchQuery, openingPageIndex: initialPageIndex)
            } else if let initialPanel { presentedPanel = initialPanel }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--clear-saved-signatures") {
                session.deleteSavedSignature(for: .signature)
                session.deleteSavedSignature(for: .initials)
            }
            if ProcessInfo.processInfo.arguments.contains("--clear-bookmarks") {
                session.clearBookmarks()
            }
            if ProcessInfo.processInfo.arguments.contains("--bookmark-current-page"),
               !session.isCurrentPageBookmarked {
                session.toggleCurrentPageBookmark()
            }
            if let screenshotQuery = ProcessInfo.processInfo.arguments.value(after: "--find-query") {
                session.search(for: screenshotQuery)
                presentedPanel = .search
            } else if ProcessInfo.processInfo.arguments.contains("--open-page-organizer") {
                pageOrganizerPresented = true
            } else if ProcessInfo.processInfo.arguments.contains("--open-pages-panel") {
                presentedPanel = .pages
            } else if ProcessInfo.processInfo.arguments.contains("--open-forms-panel") {
                presentedPanel = .forms
            } else if ProcessInfo.processInfo.arguments.contains("--open-annotations-panel") {
                presentedPanel = .annotations
            } else if ProcessInfo.processInfo.arguments.contains("--open-find-panel") {
                session.search(for: "searchable")
                presentedPanel = .search
            }
            if ProcessInfo.processInfo.arguments.contains("--place-test-signature") {
                let asset = SignatureAsset(kind: .signature, strokes: [], typedText: "Joseph Spears")
                session.beginSignaturePlacement(asset)
                session.placeAnnotationAtCurrentPageCenter()
            } else if ProcessInfo.processInfo.arguments.contains("--start-drawing") {
                presentedPanel = nil
                session.setDrawingEnabled(true)
            } else if ProcessInfo.processInfo.arguments.contains("--start-rectangle-placement") {
                presentedPanel = nil
                session.beginAnnotationPlacement(.rectangle)
            } else if ProcessInfo.processInfo.arguments.contains("--start-annotation-editing") {
                presentedPanel = nil
                var annotationToSelect: DocumentAnnotation?
                if ProcessInfo.processInfo.arguments.contains("--add-editable-test-annotation") {
                    let existingAnnotations = Set(session.annotations.map { ObjectIdentifier($0.annotation) })
                    if ProcessInfo.processInfo.arguments.contains("--test-text-box") {
                        session.beginAnnotationPlacement(.textBox, text: "OK")
                    } else {
                        session.beginAnnotationPlacement(.rectangle)
                    }
                    session.placeAnnotationAtCurrentPageCenter()
                    annotationToSelect = session.annotations.first {
                        !existingAnnotations.contains(ObjectIdentifier($0.annotation))
                    }
                }
                session.beginAnnotationEditing()
                if ProcessInfo.processInfo.arguments.contains("--select-first-annotation"),
                   let annotation = annotationToSelect ?? session.annotations.first {
                    session.selectAnnotation(annotation.annotation, pageIndex: annotation.pageIndex)
                }
            }
            if ProcessInfo.processInfo.arguments.contains("--fill-form-for-export-qa") {
                session.formFields.first(where: { $0.kind == .text })?.annotation.widgetStringValue = "Folik Real PDF Test"
                session.formFields.first(where: { $0.kind == .checkbox })?.annotation.buttonWidgetState = .onState
                session.noteFormEditing()
                session.persistChanges()
            }
            if ProcessInfo.processInfo.arguments.contains("--clipped-answer"),
               let field = session.formFields.first(where: { $0.kind == .text }) {
                _ = session.setFillFieldValue(fieldID: field.id, value: String(repeating: "W", count: 22))
                _ = session.formatFillField(field.id, points: 30, fixed: true)
            }
            if ProcessInfo.processInfo.arguments.contains("--prepare-flattened-export") {
                prepareExport(.flattened)
            }
            #endif
        }
        .onChange(of: presentedPanel) { previous, current in
            if let current {
                switch current {
                case .forms: panelOrigin = session.formMode == .build ? .build : .fill
                case .pages, .outline: panelOrigin = .pages
                case .search: panelOrigin = .search
                case .annotations: panelOrigin = .annotations
                }
            } else if previous != nil { focusedPanel = panelOrigin }
        }
        .onChange(of: session.isLocked) { _, isLocked in
            passwordPromptPresented = isLocked
        }
        .task(id: pendingLibraryShare && !session.isLocked && !session.isPreparingDocument && session.document != nil && !passwordPromptPresented) {
            guard pendingLibraryShare, !session.isLocked, !session.isPreparingDocument,
                  session.document != nil, !passwordPromptPresented else { return }
            pendingLibraryShare = false
            showingShareOptions = true
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active, !session.isLocked, session.document != nil { session.requestSave() }
        }
        .onDisappear {
            if !countedSave, session.hasSavedChanges, !session.isModified, !session.saveFailed,
               !session.isSaving, session.errorMessage == nil {
                countedSave = true
                ratings?.completed()
            }
            LastFormProgress.record(session)
            if session.isModified { session.requestSave() }
        }
        .alert("Document problem", isPresented: errorIsPresented) {
            Button("OK", role: .cancel) { session.errorMessage = nil }
        } message: {
            Text(session.errorMessage ?? "The PDF could not be opened.")
        }
    }

    private func requestPageOrganizer() {
        Task {
            guard await session.saveForSharing() else { return }
            if !usesCompanion {
                pageOrganizerPending = true
                presentedPanel = nil
            } else {
                pageOrganizerPresented = true
            }
        }
    }

    private func presentPendingPageOrganizer() {
        guard pageOrganizerPending else { return }
        pageOrganizerPending = false
        pageOrganizerPresented = true
    }

    @ViewBuilder
    private var documentCanvas: some View {
        if session.document != nil {
            readerPDF
                .accessibilityLabel("PDF document")
                .accessibilityValue(selectedAnnotationCanvasDescription)
        } else {
            ContentUnavailableView(
                "Unable to open PDF",
                systemImage: "doc.badge.ellipsis",
                description: Text("This file may be damaged or use a format PDFKit cannot read.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(FolikTheme.surface)
        }
    }

    private var readerPDF: PDFKitView {
        var view = PDFKitView(session: session, isFullScreen: isFullScreen,
                              readingTapEnabled: allowsReadingTap, onReadingTap: toggleFullScreenFromPage)
        #if DEBUG
        view.probe = pdfProbe
        #endif
        return view
    }

    private var selectedAnnotationCanvasDescription: String {
        guard
            let selected = session.selectedAnnotation,
            let page = session.document?.page(at: selected.pageIndex)
        else { return "" }
        let pageBounds = page.bounds(for: .cropBox)
        guard pageBounds.width > 0, pageBounds.height > 0 else {
            return "\(selected.title) selected"
        }
        let center = CGPoint(x: selected.annotation.bounds.midX, y: selected.annotation.bounds.midY)
        let horizontal = Int(((center.x - pageBounds.minX) / pageBounds.width * 100).rounded())
        let vertical = Int(((center.y - pageBounds.minY) / pageBounds.height * 100).rounded())
        let bounds = selected.annotation.bounds
        let dimensions = session.selectedIsTextBox ? "\(Int(bounds.width)) by \(Int(bounds.height)) points, " : ""
        return "\(selected.title) selected, \(dimensions)\(horizontal) percent across, \(vertical) percent up"
    }

    @ToolbarContentBuilder
    private var readerToolbar: some ToolbarContent {
        if finishForm != nil {
            ToolbarItem(placement: .topBarLeading) {
                Button("Finish") {
                    session.cancelAnnotationPlacement()
                    session.finishAnnotationEditing()
                    formName = session.item.displayName
                    formFinishError = nil
                    namingForm = true
                }
                .disabled(session.isPreparingDocument || leaving || isExporting)
                .accessibilityIdentifier("fillable.finish")
            }
        } else if session.isModified || session.saveFailed || session.isSaving || leaving {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    leaving = true
                    Task {
                        if await session.saveForSharing() { dismiss() }
                        leaving = false
                    }
                } label: {
                    Label("Back", systemImage: "chevron.left").frame(minHeight: 44)
                }
                .disabled(leaving || isExporting)
                .accessibilityIdentifier("reader.saveAndBack")
                .accessibilityHint("Saves your changes before returning")
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if isExporting {
                Button(cancellingExport ? "Stopping…" : "Cancel Export") {
                    cancellingExport = true
                    exportTask?.cancel()
                }
                .disabled(cancellingExport)
                .accessibilityIdentifier("reader.cancelExport")
            }
            Menu {
                ForEach(ReaderLayout.allCases) { layout in
                    Button {
                        session.setLayout(layout)
                    } label: {
                        Label(layout.title, systemImage: layout == session.layout ? "checkmark" : layout.icon)
                    }
                }
                Button(action: session.fitPage) {
                    Label("Fit Page", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                Divider()
                Button("Document Info", systemImage: "info.circle") { showingInfo = true }
                Button("Version History", systemImage: "clock.arrow.circlepath") { showingHistory = true }
                    .disabled(session.isLocked || session.document == nil || session.document?.isEncrypted == true)
            } label: {
                Image(systemName: "rectangle.on.rectangle")
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Page layout")
            .sheet(isPresented: $showingInfo) {
                DocumentInfoView(item: session.item, library: library)
            }
            .sheet(isPresented: $showingHistory) {
                VersionHistoryView(item: session.item, library: library)
            }

            Button { copyOptions = PDFShareOptions(); showingShareOptions = true } label: {
                Group {
                    if isExporting { ProgressView() }
                    else { Image(systemName: "square.and.arrow.up") }
                }
                .frame(width: 44, height: 44)
            }
            .disabled(isExporting || session.isPreparingDocument || session.isLocked || session.document == nil)
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .accessibilityFocused($exportFocused)
            .accessibilityIdentifier("reader.export")
            .accessibilityLabel(isExporting ? "Preparing PDF" : "Export and share")
        }
    }

    private var readerTaskActions: some View {
        Group {
            Button("Read", systemImage: "doc.text") {
                session.cancelAnnotationPlacement()
                session.finishAnnotationEditing()
                session.setDrawingEnabled(false)
                session.setFormMode(.fill)
                presentedPanel = nil
            }.accessibilityIdentifier("reader.read")
            Button("Fill form", systemImage: "list.clipboard") {
                panelOrigin = .fill
                session.setFormMode(.fill)
                presentedPanel = .forms
            }.accessibilityIdentifier("reader.fill")
                .accessibilityFocused($focusedPanel, equals: .fill)
            Button("Build form", systemImage: "square.and.pencil") {
                panelOrigin = .build
                session.setFormMode(.build)
                presentedPanel = .forms
            }.accessibilityIdentifier("reader.build")
                .accessibilityFocused($focusedPanel, equals: .build)
        }
    }

    @ViewBuilder
    private var secondaryReaderActions: some View {
        Button("Pages", systemImage: "square.grid.2x2") { presentedPanel = .pages }
            .accessibilityIdentifier("reader.panel.pages")
        Button("Find", systemImage: "magnifyingglass") { presentedPanel = .search }
            .accessibilityIdentifier("reader.panel.find")
            .keyboardShortcut("f", modifiers: .command)
        Button("Annotations", systemImage: "pencil.and.list.clipboard") { presentedPanel = .annotations }
            .accessibilityIdentifier("reader.panel.annotations")
    }

    private var scanNextActions: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Your scan is saved").font(.headline)
                Spacer()
                Button { scanActionsDismissed = true } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }.accessibilityLabel("Dismiss scan suggestions")
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { scanActionButtons }
                VStack(alignment: .leading, spacing: 8) { scanActionButtons }
            }
        }
        .padding(.horizontal).padding(.bottom, 12)
        .background(.regularMaterial)
        .disabled(startingScanAction)
    }

    @ViewBuilder private var scanActionButtons: some View {
        Button { startScanTool(.fillable) } label: { Text("Add form fields").frame(minHeight: 44) }
            .buttonStyle(.borderedProminent)
            .disabled(!session.canFillForms || scanAction == nil)
            .accessibilityIdentifier("reader.scanMakeFillable")
            .accessibilityHint("Creates an independent working copy for adding fillable fields")
        if session.document?.page(at: session.pageIndex)?.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
            Button { scanActionsDismissed = true; presentedPanel = .search } label: { Text("Find text").frame(minHeight: 44) }
                .buttonStyle(.bordered)
        } else {
            Button { startScanTool(.searchable) } label: { Text("Make searchable").frame(minHeight: 44) }
                .buttonStyle(.bordered)
                .disabled(scanAction == nil)
        }
    }

    private func startScanTool(_ tool: LibraryPDFTool) {
        guard !startingScanAction else { return }
        startingScanAction = true
        Task {
            defer { startingScanAction = false }
            guard await session.saveForSharing() else { return }
            scanActionsDismissed = true
            scanAction?(tool)
        }
    }

    private func prepareExport(_ mode: DocumentExportMode) {
        guard !isExporting else { return }
        isExporting = true
        cancellingExport = false
        exportTask = Task {
            defer { isExporting = false }
            do {
                let url = try await session.prepareShare(mode: mode, options: copyOptions)
                preparedExport = PreparedExport(url: url)
            } catch is CancellationError {
            } catch {
                if !session.saveFailed {
                    session.errorMessage = "Folik couldn’t prepare this PDF copy. \(error.localizedDescription)"
                }
            }
        }
    }

    private func exportPreviewLink(_ title: String, mode: DocumentExportMode) -> some View {
        NavigationLink {
            ExportPreviewView(session: session, mode: mode, options: copyOptions, hideBorders: $hideFieldBorders) { url in
                pendingPreviewExport = url
                showingShareOptions = false
            }
        } label: { Label(title, systemImage: "eye").frame(minHeight: 44) }
        .accessibilityIdentifier("reader.share.preview." + (mode == .borderless ? "flattened" : mode.rawValue))
    }

    private func shareOption(_ title: String, detail: String, icon: String, mode: DocumentExportMode) -> some View {
        Button {
            showingShareOptions = false
            pendingExportMode = mode
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).foregroundStyle(FolikTheme.ink)
                    Text(detail).font(.footnote).foregroundStyle(FolikTheme.mutedInk)
                }
            } icon: { Image(systemName: icon) }
            .frame(minHeight: 52)
        }
        .accessibilityLabel(title)
        .accessibilityHint(detail)
    }

    private var compactPanelBinding: Binding<ReaderPanel?> {
        Binding(
            get: { viewportWidth > 0 && !usesCompanion ? presentedPanel : nil },
            set: { if !usesCompanion { presentedPanel = $0 } }
        )
    }

    private var errorIsPresented: Binding<Bool> {
        Binding(
            get: { session.errorMessage != nil },
            set: { if !$0 { session.errorMessage = nil } }
        )
    }
}

#if DEBUG
private extension [String] {
    func value(after flag: String) -> String? {
        guard let flagIndex = firstIndex(of: flag) else { return nil }
        let valueIndex = index(after: flagIndex)
        guard indices.contains(valueIndex) else { return nil }
        return self[valueIndex]
    }
}
#endif

private struct ReaderImageExport: Identifiable {
    let id = UUID()
    let pageIndex: Int
}

extension PDFShareOptions {
    nonisolated func currentPage(index: Int) -> Self {
        Self(name: name, range: String(index + 1))
    }
}

struct PreparedExport: Identifiable {
    let id = UUID()
    let url: URL
}

struct ActivityView: UIViewControllerRepresentable {
    @Environment(RatingUsage.self) private var ratings: RatingUsage?
    let urls: [URL]
    var removeAfterSharing = false

    @MainActor
    final class Coordinator {
        private var cleanupURL: URL?
        init(cleanupURL: URL?) { self.cleanupURL = cleanupURL }
        func finish(completed: Bool = true) {
            guard let cleanupURL else { return }
            self.cleanupURL = nil
            if completed { DocumentExporter.removeExportAfterHandoff(at: cleanupURL) }
            else { DocumentExporter.removeExport(at: cleanupURL) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(cleanupURL: removeAfterSharing ? urls.first : nil) }
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        let coordinator = context.coordinator
        let usage = ratings
        controller.completionWithItemsHandler = { _, completed, _, error in
            let success = completed && error == nil
            Task { @MainActor in
                coordinator.finish(completed: completed)
                if success { usage?.completed() } else { usage?.discard() }
            }
        }
        return controller
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
    static func dismantleUIViewController(_ uiViewController: UIActivityViewController, coordinator: Coordinator) {
        coordinator.finish()
    }
}

private struct ReaderBottomChrome: View {
    @ObservedObject var session: DocumentSession
    @Binding var presentedPanel: ReaderPanel?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: session.previousPage) {
                    Image(systemName: "chevron.left")
                        .frame(width: 44, height: 44)
                }
                .disabled(session.pageIndex == 0)
                .accessibilityIdentifier("reader.previousPage")
                .accessibilityLabel("Previous page")

                if session.formMode == .build {
                    HStack(spacing: 8) {
                        Text(session.pageLabel).font(.subheadline.monospacedDigit().weight(.semibold))
                            .lineLimit(1)
                            .accessibilityIdentifier("reader.pageStatus")
                            .accessibilityLabel("Page \(session.pageLabel)")
                        Spacer(minLength: 0)
                        if session.hasSavedChanges || session.isModified || session.isSaving || session.saveFailed {
                            Button(session.saveFailed ? "Retry" : session.isSaving ? "Saving" : session.isModified ? "Save" : "Saved", action: session.requestSave)
                                .font(.caption).lineLimit(1)
                                .frame(minHeight: 44)
                                .disabled(session.isSaving || (!session.isModified && !session.saveFailed))
                                .accessibilityLabel(session.saveStatus)
                                .accessibilityIdentifier("reader.saveStatus")
                        }
                    }
                    .dynamicTypeSize(...DynamicTypeSize.accessibility5)
                    .frame(maxWidth: .infinity, minHeight: 44)
                } else {
                VStack(spacing: 2) {
                    Text(session.pageLabel)
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(FolikTheme.ink)
                        .accessibilityIdentifier("reader.pageStatus")
                        .accessibilityLabel("Page \(session.pageLabel)")
                    if session.hasSavedChanges || session.isModified || session.isSaving || session.saveFailed {
                        Button(action: session.requestSave) {
                            Text(session.saveStatus)
                                .font(.caption)
                                .foregroundStyle(session.saveFailed ? Color.red : FolikTheme.mutedInk)
                                .frame(minHeight: 44)
                        }
                        .disabled(session.isSaving || (!session.isModified && !session.saveFailed))
                        .keyboardShortcut("s", modifiers: .command)
                        .accessibilityIdentifier("reader.saveStatus")
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44)

                }

                Button(action: session.toggleCurrentPageBookmark) {
                    Image(systemName: session.isCurrentPageBookmarked ? "bookmark.fill" : "bookmark")
                        .foregroundStyle(session.isCurrentPageBookmarked ? FolikTheme.cobalt : FolikTheme.ink)
                        .frame(width: 44, height: 44)
                }
                .disabled(session.pageCount == 0)
                .accessibilityIdentifier("reader.bookmarkCurrentPage")
                .accessibilityLabel(
                    session.isCurrentPageBookmarked
                        ? "Remove bookmark from page \(session.pageIndex + 1)"
                        : "Bookmark page \(session.pageIndex + 1)"
                )
                .accessibilityValue(session.isCurrentPageBookmarked ? "Bookmarked" : "Not bookmarked")
                .accessibilityAddTraits(session.isCurrentPageBookmarked ? .isSelected : [])

                Button(action: session.nextPage) {
                    Image(systemName: "chevron.right")
                        .frame(width: 44, height: 44)
                }
                .disabled(session.pageIndex >= session.pageCount - 1)
                .accessibilityIdentifier("reader.nextPage")
                .accessibilityLabel("Next page")
            }
            .padding(.horizontal, 12)
            .dynamicTypeSize(...DynamicTypeSize.accessibility5)

            Divider()

            if session.formMode == .build && !session.isDrawingEnabled && session.annotationPlacement == nil {
                VStack(spacing: 4) {
                    FormBuilderToolbar(session: session, showFields: { presentedPanel = .forms }, fill: {
                        session.setFormMode(.fill)
                        presentedPanel = .forms
                    })
                    if session.isAnnotationEditingEnabled {
                        AnnotationEditingToolbar(session: session)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            } else if session.isDrawingEnabled {
                DrawingToolbar(session: session)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            } else if session.isAnnotationEditingEnabled {
                AnnotationEditingToolbar(session: session)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            } else if session.isPlacementActive {
                PlacementToolbar(session: session)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            }
        }
        .background(FolikTheme.raisedSurface.opacity(0.98))
        .overlay(alignment: .top) { Divider() }
    }


}

private struct TextBoxEditor: View {
    let session: DocumentSession
    let item: DocumentAnnotation
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var size: Int
    @State private var transparent: Bool

    init(session: DocumentSession, item: DocumentAnnotation) {
        self.session = session
        self.item = item
        let box = item.annotation
        _text = State(initialValue: box.contents ?? "")
        _size = State(initialValue: Int(min(96, TextBoxLayout.preferredSize(box)).rounded()))
        _transparent = State(initialValue: TextBoxLayout.isTransparent(box))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Text") {
                    TextEditor(text: $text)
                        .frame(minHeight: 86)
                        .accessibilityLabel("Text box contents")
                        .accessibilityIdentifier("box.contents")
                }
                Section {
                    Stepper("Font size: \(size) pt", value: $size, in: 6...96)
                    Toggle("Transparent background", isOn: $transparent)
                } footer: {
                    Text("Text shrinks to fit. Enlarge the box to use the full font size. Transparency also removes the border.")
                }
            }
            .navigationTitle("Edit text box")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        session.editTextBox(item.annotation, text: text, size: CGFloat(size), transparent: transparent)
                        dismiss()
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("box.apply")
                }
            }
        }
    }
}

private struct AnnotationEditingToolbar: View {
    @State private var editingBox: DocumentAnnotation?
    @ObservedObject var session: DocumentSession
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 4) {
                    HStack {
                        modeLabel
                        Spacer()
                        doneButton
                    }
                    if session.selectedAnnotation != nil {
                        HStack(spacing: 8) {
                            if session.selectedAnnotationCanMove {
                                moveMenu.frame(maxWidth: .infinity)
                            }
                            if session.selectedAnnotationCanResize {
                                sizeMenu.frame(maxWidth: .infinity)
                            }
                            if session.selectedAnnotationCanChangeColor {
                                appearanceMenu.frame(maxWidth: .infinity)
                            }
                            deleteButton
                        }
                    } else {
                        selectionHint
                    }
                }
            } else {
                HStack(spacing: 8) {
                    modeLabel
                    Spacer(minLength: 0)
                    if session.selectedAnnotation != nil {
                        if session.selectedAnnotationCanMove { moveMenu }
                        if session.selectedAnnotationCanResize { sizeMenu }
                        if session.selectedAnnotationCanChangeColor { appearanceMenu }
                        deleteButton
                    } else {
                        selectionHint
                    }
                    doneButton
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility5)
        .sheet(item: $editingBox) { TextBoxEditor(session: session, item: $0) }
        .overlay(alignment: .top) {
            if session.selectedHasFittingText, let size = session.selectedAnnotation?.annotation.font?.pointSize, size < 6 {
                Label("Small text. Enlarge the box.", systemImage: "exclamationmark.triangle")
                    .font(.caption).padding(6).background(.regularMaterial, in: Capsule())
                    .alignmentGuide(.top) { $0[.bottom] + 4 }
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder private var modeLabel: some View {
        if session.selectedIsTextBox {
            Button { editingBox = session.selectedAnnotation } label: {
                Image(systemName: "square.and.pencil").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Edit text box")
            .accessibilityIdentifier("reader.annotation.editText")
        } else {
            selectionTitle
        }
    }

    private var selectionTitle: some View {
        Text(session.selectedAnnotation?.title ?? (session.isFormLayoutEditingEnabled ? "Edit form layout" : "Edit annotations"))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(FolikTheme.ink)
            .lineLimit(2)
    }

    private var selectionHint: some View {
        Text(session.isFormLayoutEditingEnabled ? "Tap a field to arrange" : "Tap or drag an annotation")
            .font(.caption)
            .foregroundStyle(FolikTheme.mutedInk)
            .frame(minHeight: 44)
    }

    private var moveMenu: some View {
        Menu {
            Button { session.moveSelectedAnnotation(horizontal: 0, vertical: 12) } label: {
                Label("Move up", systemImage: "arrow.up")
            }
            Button { session.moveSelectedAnnotation(horizontal: 0, vertical: -12) } label: {
                Label("Move down", systemImage: "arrow.down")
            }
            Button { session.moveSelectedAnnotation(horizontal: -12, vertical: 0) } label: {
                Label("Move left", systemImage: "arrow.left")
            }
            Button { session.moveSelectedAnnotation(horizontal: 12, vertical: 0) } label: {
                Label("Move right", systemImage: "arrow.right")
            }
            Section("Fine adjustment · 1 pt") {
                Button("Nudge up") { session.moveSelectedAnnotation(horizontal: 0, vertical: 1) }
                Button("Nudge down") { session.moveSelectedAnnotation(horizontal: 0, vertical: -1) }
                Button("Nudge left") { session.moveSelectedAnnotation(horizontal: -1, vertical: 0) }
                Button("Nudge right") { session.moveSelectedAnnotation(horizontal: 1, vertical: 0) }
            }
        } label: {
            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("Move selected annotation")
        .accessibilityHint("Move in twelve-point or one-point steps")
        .accessibilityIdentifier("reader.annotation.move")
    }

    private var sizeMenu: some View {
        Menu {
            Button { session.resizeSelectedAnnotation(by: 10) } label: {
                Label("Make larger", systemImage: "plus.magnifyingglass")
            }
            Button { session.resizeSelectedAnnotation(by: -10) } label: {
                Label("Make smaller", systemImage: "minus.magnifyingglass")
            }
        } label: {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("Resize selected annotation")
        .accessibilityIdentifier("reader.annotation.size")
    }

    private var appearanceMenu: some View {
        Menu {
            Section("Color") {
                ForEach(InkColor.allCases) { color in
                    Button { session.setSelectedAnnotationColor(color) } label: {
                        Label(
                            session.selectedAnnotationUsesColor(color) ? "\(color.title), selected" : color.title,
                            systemImage: session.selectedAnnotationUsesColor(color) ? "checkmark.circle.fill" : "circle.fill"
                        )
                    }
                }
            }
            if session.selectedAnnotationCanChangeLineWidth {
                Section("Line width") {
                    lineWidthButton("Fine", width: 1)
                    lineWidthButton("Medium", width: 3)
                    lineWidthButton("Bold", width: 6)
                }
            }
        } label: {
            Image(systemName: "paintpalette")
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("Change annotation appearance")
        .accessibilityHint(
            session.selectedAnnotationCanChangeLineWidth
                ? "Choose a color or line width"
                : "Choose a color"
        )
        .accessibilityIdentifier("reader.annotation.appearance")
    }

    private func lineWidthButton(_ title: String, width: CGFloat) -> some View {
        let isSelected = abs((session.selectedAnnotationLineWidth ?? 0) - width) < 0.01
        return Button { session.setSelectedAnnotationLineWidth(width) } label: {
            Label(
                isSelected ? "\(title), selected" : title,
                systemImage: isSelected ? "checkmark" : "line.diagonal"
            )
        }
        .accessibilityLabel("\(title), \(Int(width)) point line")
    }

    private var deleteButton: some View {
        Button(role: .destructive, action: session.deleteSelectedAnnotation) {
            Image(systemName: "trash")
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Delete selected annotation")
        .accessibilityIdentifier("reader.annotation.deleteSelected")
    }

    private var doneButton: some View {
        Button("Done", action: session.finishAnnotationEditing)
            .frame(minHeight: 44)
            .accessibilityIdentifier("reader.annotation.doneEditing")
    }
}

private struct PlacementToolbar: View {
    @ObservedObject var session: DocumentSession
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 4) {
                    HStack {
                        modeLabel
                        Spacer()
                        cancelButton
                    }
                    placeButton
                        .frame(maxWidth: .infinity)
                }
            } else {
                HStack(spacing: 8) {
                    modeLabel
                    Spacer(minLength: 0)
                    Text("Tap the page")
                        .font(.caption)
                        .foregroundStyle(FolikTheme.mutedInk)
                    placeButton
                    cancelButton
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility5)
    }

    private var modeLabel: some View {
        Label(session.placementTitle, systemImage: session.placementIcon)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(FolikTheme.ink)
    }

    private var placeButton: some View {
        Button("Place center", action: session.placeAnnotationAtCurrentPageCenter)
            .buttonStyle(.borderedProminent)
            .tint(FolikTheme.cobalt)
            .frame(minHeight: 44)
            .accessibilityHint("Places the annotation in the center of the current page")
            .accessibilityIdentifier("reader.annotation.placeCenter")
    }

    private var cancelButton: some View {
        Button("Cancel", role: .cancel, action: session.cancelAnnotationPlacement)
            .frame(minHeight: 44)
            .accessibilityIdentifier("reader.annotation.cancelPlacement")
    }
}

private struct DrawingToolbar: View {
    @ObservedObject var session: DocumentSession
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 4) {
                    HStack {
                        modeLabel
                        Spacer()
                        doneButton
                    }
                    HStack(spacing: 12) {
                        colorMenu
                            .frame(maxWidth: .infinity)
                        widthMenu
                            .frame(maxWidth: .infinity)
                    }
                }
            } else {
                HStack(spacing: 6) {
                    modeLabel
                    Spacer(minLength: 0)
                    colorMenu
                    widthMenu
                    doneButton
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility5)
    }

    private var modeLabel: some View {
        Text("Draw")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(FolikTheme.ink)
            .padding(.horizontal, 6)
    }

    private var colorMenu: some View {
        Menu {
            ForEach(InkColor.allCases) { color in
                Button {
                    session.inkColor = color
                } label: {
                    Label(color.title, systemImage: session.inkColor == color ? "checkmark.circle.fill" : "circle.fill")
                }
            }
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(session.inkColor.color)
                    .frame(width: 20, height: 20)
                Text("Color")
            }
            .frame(minHeight: 44)
        }
        .accessibilityLabel("Ink color")
        .accessibilityValue(session.inkColor.title)
    }

    private var widthMenu: some View {
        Menu {
            ForEach([CGFloat(2), 3, 5, 8], id: \.self) { width in
                Button {
                    session.inkLineWidth = width
                } label: {
                    Label("\(Int(width)) point", systemImage: session.inkLineWidth == width ? "checkmark" : "line.diagonal")
                }
            }
        } label: {
            Label("\(Int(session.inkLineWidth)) pt", systemImage: "lineweight")
                .frame(minHeight: 44)
        }
        .accessibilityLabel("Ink width")
        .accessibilityValue("\(Int(session.inkLineWidth)) point")
    }

    private var doneButton: some View {
        Button("Done") {
            session.setDrawingEnabled(false)
        }
        .font(.subheadline.weight(.bold))
        .buttonStyle(.borderedProminent)
        .tint(FolikTheme.cobalt)
        .frame(minHeight: 44)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityIdentifier("reader.drawing.done")
    }
}

private struct PasswordPrompt: View {
    @ObservedObject var session: DocumentSession
    @State private var password = ""
    @State private var showsIncorrectPassword = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                Image(systemName: "lock.doc.fill")
                    .font(.system(size: 48, weight: .light))
                    .foregroundStyle(FolikTheme.cobalt)
                    .accessibilityHidden(true)
                Text("This PDF is locked")
                    .font(.title2.weight(.bold))
                Text("Enter its password to read it. Folik does not store the password.")
                    .font(.body)
                    .foregroundStyle(FolikTheme.mutedInk)
                    .multilineTextAlignment(.center)

                SecureField("PDF password", text: $password)
                    .textContentType(.password)
                    .submitLabel(.go)
                    .padding(12)
                    .background(FolikTheme.raisedSurface, in: RoundedRectangle(cornerRadius: 12))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(showsIncorrectPassword ? Color.red : FolikTheme.separator, lineWidth: 1)
                    }
                    .onSubmit(unlock)

                if showsIncorrectPassword {
                    Text("That password didn’t unlock this PDF.")
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Button("Unlock", action: unlock)
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.roundedRectangle(radius: 12))
                    .controlSize(.large)
                    .tint(FolikTheme.cobalt)
                    .disabled(password.isEmpty)
                    .frame(maxWidth: .infinity)
            }
            .padding(28)
            .frame(maxWidth: 460, maxHeight: .infinity)
            .navigationTitle("Protected Document")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func unlock() {
        showsIncorrectPassword = !session.unlock(with: password)
        if !showsIncorrectPassword { password = "" }
    }
}
