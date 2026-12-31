import CoreGraphics
import Combine
import Foundation
import OSLog
#if DEBUG
import UIKit
import PDFKit
#endif

@MainActor
final class DocumentLibrary: ObservableObject {
    @Published private(set) var documents: [LibraryDocument] = []
    @Published private(set) var isImporting = false
    @Published private(set) var isRefreshing = false
    private var inventoryCache: [LibraryDocument] = []
    private var inventoryRevision = 0
    static let shared = DocumentLibrary()

    private var pendingRefresh: Task<Bool, Never>?
    private var needsFullRefresh = false
    private var needsInventoryApply = false
    private var loggedAutomaticRefreshFailure = false
    private static let logger = Logger(subsystem: "com.x3nllc.Folik", category: "Library")
    private var bulkMutationDepth = 0
    private(set) var inventoryRefreshCount = 0
    private(set) var lastParsedPDFCount = 0
    @Published private(set) var importStatus: String?
    @Published private(set) var organization: [String: LibraryMetadata] = [:]
    @Published private(set) var readingResume: LibraryResume?
    @Published private(set) var recentlyDeleted: [DeletedDocument] = []
    @Published private(set) var unreadableDeletedCount = 0
    var deletedPDFURLs: [URL] { recentlyDeleted.map { trash.pdf($0.id) } }
    private var trash: RecentlyDeletedStore { RecentlyDeletedStore(root: documentsDirectory.appendingPathComponent(".folik-trash", isDirectory: true)) }
    @Published private(set) var personalTemplates: [PersonalFormTemplate] = []
    private var templatesDirectory: URL { documentsDirectory.appendingPathComponent(".folik-templates", isDirectory: true) }

    func refreshTemplates() async throws {
        let root = templatesDirectory
        personalTemplates = try await Task.detached { try PersonalTemplateStore.list(in: root) }.value
    }

    func saveTemplate(_ data: Data, named name: String, clearAnswers: Bool) async throws {
        guard !isImporting else { throw CocoaError(.fileWriteUnknown) }
        isImporting = true
        defer { isImporting = false }
        let root = templatesDirectory
        _ = try await Task.detached(priority: .userInitiated) {
            try PersonalTemplateStore.save(data, named: name, clearAnswers: clearAnswers, in: root)
        }.value
        try await refreshTemplates()
    }

    func deleteTemplate(_ template: PersonalFormTemplate) throws {
        guard personalTemplates.contains(template), template.url.deletingLastPathComponent().standardizedFileURL == templatesDirectory.standardizedFileURL else { return }
        try fileManager.removeItem(at: template.url)
        personalTemplates.removeAll { $0.id == template.id }
    }

    @discardableResult
    func renameTemplate(_ template: PersonalFormTemplate, to name: String) throws -> PersonalFormTemplate {
        guard personalTemplates.contains(template),
              template.url.deletingLastPathComponent().standardizedFileURL == templatesDirectory.standardizedFileURL else {
            throw CocoaError(.fileNoSuchFile)
        }
        let renamed = try PersonalTemplateStore.rename(template, to: name, in: templatesDirectory)
        personalTemplates = personalTemplates.map { $0 == template ? renamed : $0 }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return renamed
    }

    @Published var errorMessage: String?

    private let fileManager: FileManager
    private let documentsDirectory: URL
    private let bookmarkStore: BookmarkStore
    private let readerStateStore: ReaderStateStore

    init(
        fileManager: FileManager = .default,
        bookmarkStore: BookmarkStore? = nil,
        readerStateStore: ReaderStateStore? = nil
    ) {
        self.fileManager = fileManager
        self.bookmarkStore = bookmarkStore ?? BookmarkStore()
        self.readerStateStore = readerStateStore ?? ReaderStateStore()
        documentsDirectory = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        isRefreshing = true
        Task { await refreshInBackground() }
    }

    init(
        documentsDirectory: URL,
        fileManager: FileManager = .default,
        bookmarkStore: BookmarkStore? = nil,
        readerStateStore: ReaderStateStore? = nil
    ) {
        self.fileManager = fileManager
        self.documentsDirectory = documentsDirectory
        self.bookmarkStore = bookmarkStore ?? BookmarkStore()
        self.readerStateStore = readerStateStore ?? ReaderStateStore()
        refresh()
    }

    init(previewDocuments: [LibraryDocument]) {
        fileManager = .default
        bookmarkStore = BookmarkStore()
        readerStateStore = ReaderStateStore()
        documentsDirectory = URL(fileURLWithPath: "/tmp/FolikPreview", isDirectory: true)
        documents = previewDocuments
    }

    @discardableResult
    func importDocuments(at sourceURLs: [URL]) async -> [LibraryDocument] {
        guard !sourceURLs.isEmpty, !isImporting else { return [] }
        isImporting = true
        importStatus = sourceURLs.count == 1 ? "Importing PDF…" : "Importing PDFs…"
        defer {
            isImporting = false
            importStatus = nil
        }

        do {
            let destinationDirectory = documentsDirectory
            let importedURLs = try await Task.detached(priority: .userInitiated) {
                try Self.copyPDFs(sourceURLs, to: destinationDirectory)
            }.value
            await refreshInBackground()
            let importedPaths = Set(importedURLs.map(\.standardizedFileURL))
            return documents.filter { importedPaths.contains($0.url.standardizedFileURL) }
        } catch {
            errorMessage = error.localizedDescription
            return []
        }
    }

    func importShortcutPDFs(copy: @escaping @Sendable (URL) throws -> [URL]) async throws -> Int {
        guard !isImporting else { throw ShortcutImportBusy() }
        isImporting = true
        importStatus = "Importing PDFs…"
        defer {
            isImporting = false
            importStatus = nil
        }
        let directory = documentsDirectory
        let worker = Task.detached(priority: .userInitiated) { try copy(directory) }
        let imported = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
        await refreshInBackground()
        return imported.count
    }

    private struct ShortcutImportBusy: LocalizedError {
        var errorDescription: String? { String(localized: "Folik is finishing another import. Try again in a moment.") }
    }

    @discardableResult
    func importSharedInbox(
        from inboxDirectory: URL? = SharedPDFInbox.defaultInboxDirectory()
    ) async -> [LibraryDocument] {
        guard let inboxDirectory, !isImporting else { return [] }
        let pending = (try? SharedPDFInbox.pendingFiles(in: inboxDirectory, fileManager: fileManager)) ?? []
        guard !pending.isEmpty else { return [] }
        isImporting = true
        importStatus = pending.count == 1 ? "Adding shared PDF…" : "Adding shared PDFs…"
        defer {
            isImporting = false
            importStatus = nil
        }

        do {
            let destinationDirectory = documentsDirectory
            let result = try await Task.detached(priority: .userInitiated) {
                try SharedPDFInbox.consume(from: inboxDirectory, into: destinationDirectory)
            }.value
            await refreshInBackground()
            if !result.failedFilenames.isEmpty {
                let count = result.failedFilenames.count
                errorMessage = "Folik couldn’t add \(count) shared PDF\(count == 1 ? "" : "s"). The original shared file\(count == 1 ? " is" : "s are") still available to retry."
            }
            let importedPaths = Set(result.importedURLs.map(\.standardizedFileURL))
            return documents.filter { importedPaths.contains($0.url.standardizedFileURL) }
        } catch is CancellationError {
            return []
        } catch {
            errorMessage = "Folik couldn’t add the shared PDFs. \(error.localizedDescription)"
            return []
        }
    }

    @discardableResult
    func importScannedPages(_ pageImageData: [Data], createdAt: Date = Date()) async -> LibraryDocument? {
        guard !isImporting else { return nil }
        guard !pageImageData.isEmpty else {
            errorMessage = ScannedPDFError.noPages.localizedDescription
            return nil
        }
        isImporting = true
        importStatus = "Recognizing text and creating PDF…"
        defer {
            isImporting = false
            importStatus = nil
        }

        let destinationDirectory = documentsDirectory
        let fileName = Self.scanFileName(for: createdAt)
        do {
            let destination = try await Task.detached(priority: .userInitiated) {
                let fileManager = FileManager.default
                let finalURL = Self.uniqueDestination(
                    named: fileName,
                    in: destinationDirectory,
                    fileManager: fileManager
                )
                let temporaryURL = finalURL
                    .deletingPathExtension()
                    .appendingPathExtension("partial.pdf")
                defer { try? fileManager.removeItem(at: temporaryURL) }
                try await ScannedPDFWriter.write(pageImageData: pageImageData, to: temporaryURL)
                try fileManager.moveItem(at: temporaryURL, to: finalURL)
                return finalURL
            }.value
            await refreshInBackground()
            return documents.first { $0.url.standardizedFileURL == destination.standardizedFileURL }
        } catch {
            errorMessage = "Folik couldn’t create that scan. \(error.localizedDescription)"
            return nil
        }
    }

    func importConvertedPDF(_ input: PDFConversionInput, named name: String) async throws -> LibraryDocument {
        guard !isImporting else { throw PDFConversionError.busy }
        let fileName = try PDFConverter.fileName(name)
        isImporting = true
        importStatus = "Creating PDF…"
        defer {
            isImporting = false
            importStatus = nil
        }
        let directory = documentsDirectory
        let worker = Task.detached(priority: .userInitiated) {
            let manager = FileManager.default
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = Self.uniqueDestination(named: fileName, in: directory, fileManager: manager)
            let temporary = directory.appendingPathComponent(".conversion-\(UUID().uuidString).pdf")
            defer { try? manager.removeItem(at: temporary) }
            try await PDFConverter.write(input, to: temporary)
            guard let provider = CGDataProvider(url: temporary as CFURL),
                  let pdf = CGPDFDocument(provider), pdf.numberOfPages > 0 else {
                throw CocoaError(.fileWriteUnknown)
            }
            try Task.checkCancellation()
            try manager.moveItem(at: temporary, to: destination)
            return destination
        }
        let destination = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
        await refreshInBackground()
        if Task.isCancelled {
            try fileManager.removeItem(at: destination)
            await refreshInBackground()
            throw CancellationError()
        }
        guard let document = documents.first(where: { $0.url.standardizedFileURL == destination.standardizedFileURL }) else {
            throw CocoaError(.fileReadUnknown)
        }
        return document
    }

    func importBatchPDFs(_ outputs: [BatchPDFOutput]) async throws -> [LibraryDocument] {
        guard !isImporting else { throw PDFConversionError.busy }
        guard !outputs.isEmpty, outputs.count <= 20,
              outputs.reduce(0, { $0 + $1.preview.data.count }) <= PDFProcessing.maximumBytes else { throw PDFProcessingError.tooLarge }
        isImporting = true; importStatus = "Saving PDFs…"
        defer { isImporting = false; importStatus = nil }
        let directory = documentsDirectory
        let worker = Task.detached {
            let manager = FileManager.default
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            let staging = directory.appendingPathComponent(".batch-" + UUID().uuidString)
            try manager.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? manager.removeItem(at: staging) }
            var reserved: Set<URL> = []; var moves: [(URL, URL)] = []; var created: [URL] = []
            do {
                for output in outputs {
                    try Task.checkCancellation()
                    _ = try PDFProcessing.document(output.preview.data)
                    let filename = try PDFConverter.fileName(output.name)
                    let destination = Self.uniqueDestination(named: filename, in: directory, fileManager: manager, reserved: reserved)
                    reserved.insert(destination)
                    let temporary = staging.appendingPathComponent(UUID().uuidString + ".pdf")
                    try output.preview.data.write(to: temporary, options: .atomic)
                    moves.append((temporary, destination))
                }
                for (temporary, destination) in moves {
                    try Task.checkCancellation()
                    try manager.moveItem(at: temporary, to: destination); created.append(destination)
                }
                try Task.checkCancellation()
                return created
            } catch {
                for url in created { try? manager.removeItem(at: url) }
                throw error
            }
        }
        let urls = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
        await refreshInBackground()
        return urls.compactMap { url in documents.first { $0.url == url } }
    }

    private var organizationURL: URL { documentsDirectory.appendingPathComponent(".folik-library.json") }
    var folders: [String] { Array(Set(documents.map { metadata(for: $0).folder }.filter { !$0.isEmpty })).sorted() }
    var tags: [String] { Array(Set(documents.flatMap { metadata(for: $0).tags })).sorted() }
    func metadata(for document: LibraryDocument) -> LibraryMetadata { organization[document.url.lastPathComponent] ?? LibraryMetadata() }
    func document(id: UUID) -> LibraryDocument? { documents.first { $0.id == id } }
    func organize(_ document: LibraryDocument, folder: String, tags: [String]) throws {
        try organize([document], folder: folder, tags: tags)
    }
    func organize(_ documents: [LibraryDocument], folder: String, tags: [String]) throws {
        guard !documents.isEmpty,
              documents.allSatisfy({ item in self.documents.contains(where: { $0.url == item.url }) }) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let validated = try LibraryMetadata.validated(folder: folder, tags: tags)
        var records = try LibraryOrganization.load(from: organizationURL)
        for document in documents {
            var updated = validated
            let existing = records[document.url.lastPathComponent]
            updated.isFavorite = existing?.isFavorite ?? false
            updated.documentID = existing?.documentID ?? document.id
            records[document.url.lastPathComponent] = updated
        }
        try LibraryOrganization.save(records, to: organizationURL)
        organization = records
    }

    struct BatchOrganizationChange {
        let documentID: UUID
        let before: LibraryMetadata
        let after: LibraryMetadata
    }

    /// A nil folder leaves each existing folder alone. Tags are added, not replaced.
    @discardableResult
    func organizeBatch(_ selection: [LibraryDocument], folder: String?, addingTags tags: [String]) throws -> [BatchOrganizationChange] {
        guard !selection.isEmpty else { throw CocoaError(.fileNoSuchFile) }
        let additions = try LibraryMetadata.validated(folder: folder ?? "", tags: tags)
        guard folder != nil || !additions.tags.isEmpty else { return [] }
        var records = try LibraryOrganization.load(from: organizationURL)
        var changes: [BatchOrganizationChange] = []
        for selected in selection {
            guard let document = document(id: selected.id), fileManager.fileExists(atPath: document.url.path) else {
                throw CocoaError(.fileNoSuchFile)
            }
            let filename = document.url.lastPathComponent
            let existing = records[filename] ?? LibraryMetadata()
            var seen = Set(existing.tags.map { $0.lowercased() })
            let newTags = additions.tags.filter { seen.insert($0.lowercased()).inserted }
            var updated = try LibraryMetadata.validated(
                folder: folder == nil ? existing.folder : additions.folder,
                tags: existing.tags + newTags
            )
            updated.documentID = document.id
            updated.isFavorite = existing.isFavorite
            guard existing.folder != updated.folder || existing.tags != updated.tags else { continue }
            changes.append(BatchOrganizationChange(documentID: document.id, before: existing, after: updated))
            records[filename] = updated
        }
        guard !changes.isEmpty else { return [] }
        try LibraryOrganization.save(records, to: organizationURL)
        organization = records
        return changes
    }

    /// Restore only labels still matching this action. A later edit in another window wins.
    func undoBatchOrganization(_ changes: [BatchOrganizationChange]) throws -> Int {
        var records = try LibraryOrganization.load(from: organizationURL)
        let currentDocuments = Dictionary(uniqueKeysWithValues: documents.map { ($0.id, $0) })
        var restored = 0
        for change in changes {
            guard let document = currentDocuments[change.documentID],
                  fileManager.fileExists(atPath: document.url.path) else { continue }
            let filename = document.url.lastPathComponent
            guard var current = records[filename], current.documentID == change.documentID,
                  current.folder == change.after.folder, current.tags == change.after.tags else { continue }
            current.folder = change.before.folder
            current.tags = change.before.tags
            records[filename] = current
            restored += 1
        }
        guard restored > 0 else { return 0 }
        try LibraryOrganization.save(records, to: organizationURL)
        organization = records
        return restored
    }

    func setFavorite(_ isFavorite: Bool, for documents: [LibraryDocument]) throws {
        guard !documents.isEmpty else { return }
        var records = try LibraryOrganization.load(from: organizationURL)
        for document in documents {
            guard self.documents.contains(where: { $0.url == document.url }) else { throw CocoaError(.fileNoSuchFile) }
            var metadata = records[document.url.lastPathComponent] ?? LibraryMetadata()
            metadata.isFavorite = isFavorite
            metadata.documentID = metadata.documentID ?? document.id
            records[document.url.lastPathComponent] = metadata
        }
        try LibraryOrganization.save(records, to: organizationURL)
        organization = records
    }

    struct RenameChange: Identifiable {
        let id: UUID
        let source: URL
        let destination: URL
        fileprivate let inode: UInt64
    }

    enum RenameError: LocalizedError {
        case invalidStart, stale, unchanged, conflict(String), rollback

        var errorDescription: String? {
            switch self {
            case .invalidStart: "Enter 1 to 9 digits for the starting number."
            case .stale: "The selected PDFs changed. Select them again."
            case .unchanged: "These PDFs already have those names."
            case .conflict(let name): "“\(name)” is already in use. Choose another name or starting number."
            case .rollback: "Some filenames couldn’t be restored. Check your library before trying again."
            }
        }
    }

    private func renameIdentity(at url: URL) throws -> UInt64 {
        let attributes = try fileManager.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let number = attributes[.systemFileNumber] as? NSNumber else { throw RenameError.stale }
        return number.uint64Value
    }

    func batchRenamePreview(_ selection: [LibraryDocument], name: String, start: String) throws -> [RenameChange] {
        let stem = try PDFConverter.fileName(name).dropLast(4)
        guard (1...9).contains(start.utf8.count), start.utf8.allSatisfy({ (48...57).contains($0) }),
              let first = Int(start) else { throw RenameError.invalidStart }
        let current = Set(documents)
        guard !selection.isEmpty, Set(selection.map(\.id)).count == selection.count,
              selection.allSatisfy(current.contains) else { throw RenameError.stale }
        let plan = try selection.enumerated().map { offset, item in
            let digits = String(first + offset)
            let zeros = String(repeating: "0", count: max(0, start.count - digits.count))
            let filename = try PDFConverter.fileName("\(stem) \(zeros)\(digits)")
            guard filename.utf8.count <= 255 else { throw PDFConversionError.invalidName }
            return RenameChange(id: item.id, source: item.url,
                                destination: documentsDirectory.appendingPathComponent(filename),
                                inode: try renameIdentity(at: item.url))
        }
        try checkRenameTargets(plan, records: organization)
        return plan
    }

    // Never borrow another selected PDF's name, even if it would be vacated later.
    private func checkRenameTargets(_ plan: [RenameChange], records: [String: LibraryMetadata]) throws {
        guard plan.contains(where: { $0.source != $0.destination }) else { throw RenameError.unchanged }
        let names = try fileManager.contentsOfDirectory(atPath: documentsDirectory.path)
        var occupied = Set((names + records.keys).map { $0.lowercased() })
        for change in plan where change.source != change.destination {
            let target = change.destination.lastPathComponent
            guard occupied.insert(target.lowercased()).inserted else { throw RenameError.conflict(target) }
        }
    }

    func undoBatchRename(_ plan: [RenameChange]) throws {
        try applyBatchRename(plan.map {
            RenameChange(id: $0.id, source: $0.destination, destination: $0.source, inode: $0.inode)
        })
    }

    func applyBatchRename(_ plan: [RenameChange]) throws {
        var records = try LibraryOrganization.load(from: organizationURL)
        try checkRenameTargets(plan, records: records)
        let current = Dictionary(uniqueKeysWithValues: documents.map { ($0.id, $0.url) })
        for change in plan {
            let source = change.source.lastPathComponent
            guard current[change.id] == change.source, records[source]?.documentID == change.id,
                  try renameIdentity(at: change.source) == change.inode else { throw RenameError.stale }
            if change.source != change.destination {
                records[change.destination.lastPathComponent] = records.removeValue(forKey: source)
            }
        }

        var moved: [RenameChange] = []
        do {
            for change in plan where change.source != change.destination {
                try fileManager.moveItem(at: change.source, to: change.destination)
                moved.append(change)
            }
            try LibraryOrganization.save(records, to: organizationURL)
        } catch {
            var failed = false
            for change in moved.reversed() {
                do { try fileManager.moveItem(at: change.destination, to: change.source) }
                catch { failed = true }
            }
            if failed { refresh(); throw RenameError.rollback }
            throw error
        }
        for change in moved {
            bookmarkStore.moveBookmarks(from: change.source, to: change.destination)
            readerStateStore.moveState(from: change.source, to: change.destination)
        }
        refresh()
    }

    @discardableResult
    func rename(_ document: LibraryDocument, to proposedName: String) throws -> LibraryDocument {
        guard documents.contains(where: { $0.url == document.url }) else { throw CocoaError(.fileNoSuchFile) }
        let fileName = try PDFConverter.fileName(proposedName)
        let destination = documentsDirectory.appendingPathComponent(fileName)
        if destination.standardizedFileURL == document.url.standardizedFileURL { return document }
        guard !fileManager.fileExists(atPath: destination.path) else { throw LibraryOrganizationError.nameAlreadyExists }

        var records = try LibraryOrganization.load(from: organizationURL)
        var metadata = records.removeValue(forKey: document.url.lastPathComponent) ?? LibraryMetadata()
        metadata.documentID = metadata.documentID ?? document.id
        records[fileName] = metadata

        try fileManager.moveItem(at: document.url, to: destination)
        do {
            try LibraryOrganization.save(records, to: organizationURL)
        } catch {
            try? fileManager.moveItem(at: destination, to: document.url)
            throw error
        }
        bookmarkStore.moveBookmarks(from: document.url, to: destination)
        readerStateStore.moveState(from: document.url, to: destination)
        refresh()
        guard let renamed = documents.first(where: { $0.url.standardizedFileURL == destination.standardizedFileURL }) else {
            throw CocoaError(.fileReadUnknown)
        }
        return renamed
    }

    @discardableResult
    func recoverVersion(_ id: UUID, of item: LibraryDocument) throws -> LibraryDocument {
        guard document(id: item.id)?.url == item.url else { throw CocoaError(.fileNoSuchFile) }
        let data = try VersionHistory(directory: documentsDirectory).data(id, from: item)
        let name = String(item.displayName.prefix(40)) + " Recovered.pdf"
        let destination = Self.uniqueDestination(named: name, in: documentsDirectory, fileManager: fileManager)
        var records = try LibraryOrganization.load(from: organizationURL)
        guard records[item.url.lastPathComponent]?.documentID == item.id else { throw CocoaError(.fileNoSuchFile) }
        var metadata = LibraryMetadata()
        metadata.documentID = UUID()
        records[destination.lastPathComponent] = metadata
        try data.write(to: destination, options: [.withoutOverwriting, .completeFileProtection])
        do { try LibraryOrganization.save(records, to: organizationURL) }
        catch {
            try? fileManager.removeItem(at: destination)
            throw error
        }
        refresh()
        guard let copy = documents.first(where: { $0.id == metadata.documentID }) else { throw CocoaError(.fileReadUnknown) }
        return copy
    }

    func duplicate(_ document: LibraryDocument) throws -> LibraryDocument {
        guard documents.contains(where: { $0.url == document.url }) else { throw CocoaError(.fileNoSuchFile) }
        let destination = Self.uniqueDestination(
            named: document.displayName + " Copy.pdf",
            in: documentsDirectory,
            fileManager: fileManager
        )
        var records = try LibraryOrganization.load(from: organizationURL)
        var metadata = records[document.url.lastPathComponent] ?? LibraryMetadata()
        metadata.documentID = UUID()
        try fileManager.copyItem(at: document.url, to: destination)
        do {
            records[destination.lastPathComponent] = metadata
            try LibraryOrganization.save(records, to: organizationURL)
        } catch {
            try? fileManager.removeItem(at: destination)
            throw error
        }
        refresh()
        guard let copy = documents.first(where: { $0.url.standardizedFileURL == destination.standardizedFileURL }) else {
            try? fileManager.removeItem(at: destination)
            throw CocoaError(.fileReadUnknown)
        }
        return copy
    }

    /// Removes a just-created library copy without creating a Recently Deleted record.
    /// Intended for a short-lived Undo action where the copy did not exist beforehand.
    func discardNewDocument(_ document: LibraryDocument) throws {
        guard documents.contains(where: { $0.id == document.id }),
              document.url.deletingLastPathComponent().standardizedFileURL == documentsDirectory.standardizedFileURL else {
            throw CocoaError(.fileNoSuchFile)
        }
        let previous = try LibraryOrganization.load(from: organizationURL)
        var records = previous
        records.removeValue(forKey: document.url.lastPathComponent)
        try VersionHistory(directory: documentsDirectory).clear(document.id)
        let staging = documentsDirectory.appendingPathComponent(".discard-\(UUID().uuidString).pdf")
        try fileManager.moveItem(at: document.url, to: staging)
        do {
            try LibraryOrganization.save(records, to: organizationURL)
        } catch {
            try? fileManager.moveItem(at: staging, to: document.url)
            throw error
        }
        bookmarkStore.removeBookmarks(for: document.url)
        readerStateStore.removeState(for: document.url)
        try? fileManager.removeItem(at: staging)
        refresh()
    }

    func delete(_ document: LibraryDocument) {
        defer { refresh() }
        do {
            let previous = try LibraryOrganization.load(from: organizationURL)
            var metadata = previous[document.url.lastPathComponent] ?? LibraryMetadata()
            metadata.documentID = metadata.documentID ?? document.id
            let record = DeletedDocument(id: UUID(), originalFilename: document.url.lastPathComponent,
                deletedAt: Date(), metadata: metadata,
                bookmarks: Array(bookmarkStore.bookmarks(for: document.url, pageCount: document.pageCount)),
                readerState: readerStateStore.snapshot(for: document.url))
            try trash.archive(record, from: document.url)
            var records = previous
            records.removeValue(forKey: record.originalFilename)
            do { try LibraryOrganization.save(records, to: organizationURL) }
            catch {
                try fileManager.moveItem(at: trash.pdf(record.id), to: document.url)
                try? trash.remove(record.id)
                throw error
            }
            bookmarkStore.removeBookmarks(for: document.url)
            readerStateStore.removeState(for: document.url)
            try? TapDraftStore.clear(document.id)
        } catch {
            errorMessage = "Folik couldn’t move \(document.displayName) to Recently Deleted. \(error.localizedDescription)"
        }
    }

    @discardableResult
    func restoreDeleted(_ item: DeletedDocument) throws -> URL {
        defer { refresh() }
        let record = try trash.read(item.id)
        let destination = Self.uniqueDestination(named: record.originalFilename, in: documentsDirectory, fileManager: fileManager)
        let previous = try LibraryOrganization.load(from: organizationURL)
        var records = previous
        var metadata = record.metadata
        metadata.documentID = metadata.documentID ?? UUID()
        records[destination.lastPathComponent] = metadata
        // Save metadata first: an interruption after moving the PDF cannot lose its organization.
        try LibraryOrganization.save(records, to: organizationURL)
        let oldState = readerStateStore.snapshot(for: destination)
        let oldBookmarks = bookmarkStore.bookmarks(for: destination, pageCount: Int.max)
        readerStateStore.restore(record.readerState, for: destination)
        bookmarkStore.save(Set(record.bookmarks), for: destination)
        do { try fileManager.moveItem(at: trash.pdf(record.id), to: destination) }
        catch {
            readerStateStore.restore(oldState, for: destination)
            bookmarkStore.save(oldBookmarks, for: destination)
            try LibraryOrganization.save(previous, to: organizationURL)
            throw error
        }
        try? trash.remove(record.id)
        return destination
    }

    func permanentlyDelete(_ item: DeletedDocument) throws {
        defer { refresh() }
        let record = try trash.read(item.id)
        if let id = record.metadata.documentID {
            try VersionHistory(directory: documentsDirectory).clear(id)
        }
        try trash.remove(item.id)
    }

    func delete(_ documents: [LibraryDocument]) {
        performBatch { for document in documents { delete(document) } }
    }

    func dismissReadingResume() {
        if let readingResume { readerStateStore.dismissResume(for: readingResume.document.url) }
        readingResume = nil
    }

    /// Batches synchronous metadata mutations without repeatedly scanning the library.
    func performBatch(_ operation: () throws -> Void) rethrows {
        bulkMutationDepth += 1
        defer {
            bulkMutationDepth -= 1
            if bulkMutationDepth == 0 { refresh() }
        }
        try operation()
    }

    func refreshInBackground() async {
        _ = await refreshLibrary()
    }

    /// Also used by Shortcuts, which waits for the shared library to finish reconciling.
    func refreshLibrary() async -> Bool {
        needsFullRefresh = true
        isRefreshing = true
        return await reconcileInventory()
    }

    /// Poll only while active. Directory change events alone can miss edits to an existing PDF.
    func monitorFolderWhileActive() async {
        while !Task.isCancelled {
            _ = await reconcileInventory()
            do {
                try await Task.sleep(for: .seconds(3), tolerance: .milliseconds(500))
            } catch {
                return
            }
        }
    }

    private func reconcileInventory() async -> Bool {
        inventoryRevision += 1
        if let pendingRefresh { return await pendingRefresh.value }
        let task = Task { @MainActor in
            defer {
                self.pendingRefresh = nil
                self.needsFullRefresh = false
                self.isRefreshing = false
            }
            while true {
                let revision = self.inventoryRevision
                let directory = self.documentsDirectory
                let previous = self.inventoryCache
                let priority: TaskPriority = self.needsFullRefresh ? .userInitiated : .utility
                do {
                    let snapshot = try await Task.detached(priority: priority) {
                        try LibraryInventory.read(directory: directory, previous: previous)
                    }.value
                    // A refresh request or mutation during enumeration invalidates the snapshot.
                    guard revision == self.inventoryRevision else { continue }
                    if self.needsFullRefresh || self.needsInventoryApply || snapshot.documents != previous {
                        try self.applyInventory(snapshot)
                    }
                    self.loggedAutomaticRefreshFailure = false
                    return true
                } catch {
                    guard revision == self.inventoryRevision else { continue }
                    // Automatic checks retry without showing an alert each time.
                    if self.needsFullRefresh {
                        self.errorMessage = "Folik couldn’t load your library. \(error.localizedDescription)"
                    } else if !self.loggedAutomaticRefreshFailure {
                        Self.logger.error("Automatic library refresh failed: \(error.localizedDescription, privacy: .private)")
                        self.loggedAutomaticRefreshFailure = true
                    }
                    return false
                }
            }
        }
        pendingRefresh = task
        return await task.value
    }

    /// Used by synchronous metadata operations and deterministic fixture setup.
    /// Unchanged PDFs reuse their metadata instead of being reopened.
    func refresh() {
        guard bulkMutationDepth == 0 else { return }
        inventoryRevision += 1
        do {
            try applyInventory(LibraryInventory.read(directory: documentsDirectory, previous: inventoryCache))
        } catch {
            errorMessage = "Folik couldn’t load your library. \(error.localizedDescription)"
        }
    }

    private func applyInventory(_ snapshot: LibraryInventorySnapshot) throws {
        inventoryRefreshCount += 1
        lastParsedPDFCount = snapshot.parsedPDFCount
        // Parsed PDF metadata may still be reusable even if the sidecar update fails.
        needsInventoryApply = true
        inventoryCache = snapshot.documents
        let discovered = snapshot.documents
        var resolvedSuccessfully = false
        defer {
            // A damaged organization file must not hide otherwise readable PDFs.
            if !resolvedSuccessfully, documents != discovered { documents = discovered }
        }
        let inventory = try trash.inventory()
        recentlyDeleted = inventory.documents
        unreadableDeletedCount = inventory.unreadable
        var records = try LibraryOrganization.load(from: organizationURL)
        let previous = records
        for archived in recentlyDeleted {
            let source = documentsDirectory.appendingPathComponent(archived.originalFilename)
            if !fileManager.fileExists(atPath: source.path) {
                records.removeValue(forKey: archived.originalFilename)
                bookmarkStore.removeBookmarks(for: source)
                readerStateStore.removeState(for: source)
            }
        }
        var usedIDs: Set<UUID> = []
        let resolved = discovered.map { document in
            let filename = document.url.lastPathComponent
            var metadata = records[filename] ?? LibraryMetadata()
            let identifier: UUID
            if let existing = metadata.documentID, usedIDs.insert(existing).inserted {
                identifier = existing
            } else if metadata.documentID == nil, usedIDs.insert(document.id).inserted {
                // Reuse the discovery ID if this PDF was already shown during a failed save.
                identifier = document.id
                metadata.documentID = identifier
            } else {
                identifier = UUID()
                metadata.documentID = identifier
                usedIDs.insert(identifier)
            }
            records[filename] = metadata
            return LibraryDocument(
                id: identifier,
                url: document.url,
                pageCount: document.pageCount,
                fileSize: document.fileSize,
                modifiedAt: document.modifiedAt
            )
        }
        resolvedSuccessfully = true
        inventoryCache = resolved
        if documents != resolved { documents = resolved }
        if records != previous { try LibraryOrganization.save(records, to: organizationURL) }
        organization = records
        readingResume = readerStateStore.mostRecent(in: documents)
        needsInventoryApply = false
    }

    #if DEBUG
    func prepareUITestFixture() {
        if ProcessInfo.processInfo.arguments.contains("--store-screenshots-102") {
            do { try prepareStoreScreenshots102() } catch { errorMessage = error.localizedDescription }
            return
        }
        UserDefaults.standard.set(false, forKey: "folik.libraryGridLayout")
        do {
            try fileManager.createDirectory(at: documentsDirectory, withIntermediateDirectories: true)
            for url in try fileManager.contentsOfDirectory(
                at: documentsDirectory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) where url.pathExtension.localizedCaseInsensitiveCompare("pdf") == .orderedSame {
                try fileManager.removeItem(at: url)
            }

            try? fileManager.removeItem(at: trash.root)
            try? fileManager.removeItem(at: organizationURL)
            let fixtureURL = documentsDirectory.appendingPathComponent("Folik UI Test.pdf")
            bookmarkStore.removeBookmarks(for: fixtureURL)
            readerStateStore.removeState(for: fixtureURL)
            let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
            let searchPageCount = ProcessInfo.processInfo.arguments.contains("--ui-test-search-many-pages") ? 6 : 2
            try renderer.writePDF(to: fixtureURL) { context in
                for pageNumber in 1...searchPageCount {
                    context.beginPage()
                    if ProcessInfo.processInfo.arguments.contains("--tap-fill-fixture") {
                        for (index, label) in ["Name:", "Date:", "Signature:"].enumerated() {
                            let y = 150 + index * 80
                            (label as NSString).draw(at: CGPoint(x: 50, y: y - 20), withAttributes: [.font: UIFont.systemFont(ofSize: 18)])
                            UIColor.black.setFill()
                            UIRectFill(CGRect(x: 160, y: y, width: 300, height: 1))
                        }
                        UIRectFrame(CGRect(x: 50, y: 380, width: 20, height: 20))
                        continue
                    }
                    NSString(string: "Folik searchable test page \(pageNumber)").draw(
                        at: CGPoint(x: 72, y: 96),
                        withAttributes: [.font: UIFont.systemFont(ofSize: 24, weight: .semibold)]
                    )
                }
            }
            if !ProcessInfo.processInfo.arguments.contains("--tap-fill-fixture"),
               let document = PDFDocument(url: fixtureURL), let page = document.page(at: 0) {
                let field = PDFAnnotation(
                    bounds: CGRect(x: 72, y: 590, width: 320, height: 40),
                    forType: .widget,
                    withProperties: nil
                )
                field.widgetFieldType = .text
                field.fieldName = "Full name"
                field.widgetStringValue = ""
                field.setValue(NSNumber(value: 1 << 1), forAnnotationKey: .widgetFieldFlags)
                field.font = UIFont.systemFont(ofSize: 16)
                field.backgroundColor = .white
                field.color = .systemBlue
                let border = PDFBorder()
                border.lineWidth = 1.5
                field.border = border
                page.addAnnotation(field)
                if ProcessInfo.processInfo.arguments.contains("--review-warnings") {
                    field.widgetStringValue = "7"
                    field.font = UIFont(name: "Helvetica", size: 5)
                    field.setValue(NSNumber(value: 5), forAnnotationKey: TextBoxLayout.preferredSizeKey)
                    let sig = PDFAnnotation(bounds: CGRect(x: 72, y: 510, width: 320, height: 40), forType: .widget, withProperties: nil)
                    sig.widgetFieldType = .signature
                    sig.fieldName = "Signature"
                    page.addAnnotation(sig)
                }
                if ProcessInfo.processInfo.arguments.contains("--review-fields") {
                    let email = PDFAnnotation(bounds: CGRect(x: 72, y: 510, width: 320, height: 40), forType: .widget, withProperties: nil)
                    email.widgetFieldType = .text
                    email.fieldName = "Email"
                    email.widgetStringValue = ""
                    page.addAnnotation(email)
                }
                let highlight = PDFAnnotation(
                    bounds: CGRect(x: 68, y: 680, width: 330, height: 34),
                    forType: .highlight,
                    withProperties: nil
                )
                highlight.color = FolikTheme.annotationYellow
                highlight.contents = "Searchable heading"
                page.addAnnotation(highlight)
                if ProcessInfo.processInfo.arguments.contains("--review-warnings") {
                    // Raw PDFKit writes the 5 pt default appearance as a name, which reopens at 12 pt.
                    guard let data = document.dataRepresentation() else { throw CocoaError(.fileWriteUnknown) }
                    try PDFAcroFormRepair.repair(data).write(to: fixtureURL, options: .atomic)
                } else if !document.write(to: fixtureURL) {
                    throw CocoaError(.fileWriteUnknown)
                }
            }
            if ProcessInfo.processInfo.arguments.contains("--ui-test-image-only") {
                let scanURL = documentsDirectory.appendingPathComponent("Scan.pdf")
                let image = UIGraphicsImageRenderer(size: CGSize(width: 612, height: 792)).image { context in
                    UIColor.white.setFill()
                    context.fill(CGRect(x: 0, y: 0, width: 612, height: 792))
                    NSString(string: "Paper invoice 4827").draw(at: CGPoint(x: 72, y: 96), withAttributes: [.font: UIFont.systemFont(ofSize: 28)])
                    if ProcessInfo.processInfo.arguments.contains("--ui-test-form-suggestions") {
                        NSString(string: "Customer name:").draw(
                            at: CGPoint(x: 72, y: 252),
                            withAttributes: [.font: UIFont.systemFont(ofSize: 20, weight: .medium)]
                        )
                        UIColor.black.setStroke()
                        context.cgContext.setLineWidth(2)
                        context.cgContext.stroke(CGRect(x: 245, y: 244, width: 270, height: 38))
                        context.cgContext.stroke(CGRect(x: 72, y: 332, width: 24, height: 24))
                        NSString(string: "Subscribe to updates").draw(
                            at: CGPoint(x: 110, y: 330),
                            withAttributes: [.font: UIFont.systemFont(ofSize: 19)]
                        )
                    }
                }
                try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).writePDF(to: scanURL) { context in
                    context.beginPage()
                    image.draw(in: CGRect(x: 0, y: 0, width: 612, height: 792))
                }
            }
            if ProcessInfo.processInfo.arguments.contains("--ui-test-library-pair") {
                let secondURL = documentsDirectory.appendingPathComponent("Second.pdf")
                bookmarkStore.removeBookmarks(for: secondURL)
                readerStateStore.removeState(for: secondURL)
                try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).writePDF(to: secondURL) { context in
                    context.beginPage()
                    NSString(string: "SECOND LIBRARY DOCUMENT").draw(at: CGPoint(x: 72, y: 96), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
                }
            }
            if ProcessInfo.processInfo.arguments.contains("--ui-test-shared-inbox") {
                try prepareSharedInboxUITestFixture()
            }
            refresh()
        } catch {
            errorMessage = "Folik couldn’t prepare its UI test document. \(error.localizedDescription)"
        }
    }

    private func prepareSharedInboxUITestFixture() throws {
        guard let inbox = SharedPDFInbox.defaultInboxDirectory(fileManager: fileManager) else {
            throw SharedPDFInboxError.unavailable
        }
        try fileManager.createDirectory(at: inbox, withIntermediateDirectories: true)
        for url in try SharedPDFInbox.pendingFiles(in: inbox, fileManager: fileManager) {
            try fileManager.removeItem(at: url)
        }
        let sharedPDF = inbox.appendingPathComponent("Shared from Files.pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).writePDF(to: sharedPDF) { context in
            context.beginPage()
            NSString(string: "Shared privately with Folik").draw(
                at: CGPoint(x: 72, y: 96),
                withAttributes: [.font: UIFont.systemFont(ofSize: 24, weight: .semibold)]
            )
        }
    }

    private func prepareStoreScreenshots102() throws {
        try fileManager.createDirectory(at: documentsDirectory, withIntermediateDirectories: true)
        for url in try fileManager.contentsOfDirectory(at: documentsDirectory, includingPropertiesForKeys: nil)
            where url.pathExtension.lowercased() == "pdf" { try fileManager.removeItem(at: url) }
        try? fileManager.removeItem(at: trash.root)
        UserDefaults.standard.set(false, forKey: "folik.libraryGridLayout")
        UserDefaults.standard.set("name", forKey: "folik.librarySortOrder")
        let samples: [(String, String, UIColor, Int)] = [
            ("Project Brief", "A considered space for creative work.", UIColor(red: 0.12, green: 0.24, blue: 0.56, alpha: 1), 4),
            ("Meeting Notes", "Good ideas. Clear next steps.", UIColor(red: 0.18, green: 0.40, blue: 0.35, alpha: 1), 2),
            ("Travel Plans", "A few days somewhere new.", UIColor(red: 0.68, green: 0.34, blue: 0.20, alpha: 1), 3),
            ("Studio Invoice", "Thoughtful work, simply documented.", UIColor(red: 0.43, green: 0.27, blue: 0.51, alpha: 1), 1)
        ]
        var metadata: [String: LibraryMetadata] = [:]
        for (name, subtitle, color, pages) in samples {
            let url = documentsDirectory.appendingPathComponent(name + ".pdf")
            bookmarkStore.removeBookmarks(for: url)
            readerStateStore.removeState(for: url)
            try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).writePDF(to: url) { context in
                for page in 0..<pages {
                    context.beginPage()
                    UIColor(red: 0.97, green: 0.96, blue: 0.93, alpha: 1).setFill()
                    context.fill(CGRect(x: 0, y: 0, width: 612, height: 792))
                    color.setFill(); context.fill(CGRect(x: 0, y: 0, width: 612, height: 310))
                    func text(_ value: String, _ y: CGFloat, _ size: CGFloat, _ ink: UIColor, bold: Bool = false) {
                        (value as NSString).draw(in: CGRect(x: 48, y: y, width: 520, height: 90), withAttributes: [.font: bold ? UIFont.boldSystemFont(ofSize: size) : UIFont.systemFont(ofSize: size), .foregroundColor: ink])
                    }
                    text("HARBOR STUDIO   /   SEPTEMBER 2026", 42, 13, .white)
                    text(name, 120, 46, .white, bold: true)
                    text(subtitle, 235, 19, .white)
                    text(page == 0 ? "Overview" : "The details", 355, 25, color, bold: true)
                    text("A little planning makes room for great work.", 401, 18, .darkGray)
                    text("01    Gather inspiration and define the direction.", 471, 17, .darkGray)
                    text("02    Bring the details together in one place.", 518, 17, .darkGray)
                    text("03    Review, refine, and share the next steps.", 565, 17, .darkGray)
                    text("SAMPLE DOCUMENT                                      \(page + 1) / \(pages)", 729, 11, color)
                }
            }
            metadata[url.lastPathComponent] = LibraryMetadata(folder: name == "Travel Plans" ? "Personal" : "Studio", tags: name == "Project Brief" ? ["Planning"] : [], isFavorite: name == "Project Brief")
        }
        try LibraryOrganization.save(metadata, to: organizationURL)
        let recent = documentsDirectory.appendingPathComponent("Project Brief.pdf")
        readerStateStore.save(ReaderState(pageIndex: 1, layout: .continuous), for: recent)
        readerStateStore.markOpened(recent)
        refresh()
    }

    func prepareUITestScanFixture() async -> LibraryDocument? {
        let pages = [
            (CGSize(width: 600, height: 900), UIColor.systemYellow, "Scanned portrait page"),
            (CGSize(width: 900, height: 600), UIColor.systemBlue, "Scanned landscape page")
        ].map { size, color, title in
            UIGraphicsImageRenderer(size: size).jpegData(withCompressionQuality: 0.92) { context in
                color.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                NSString(string: title).draw(
                    at: CGPoint(x: 48, y: 72),
                    withAttributes: [
                        .font: UIFont.systemFont(ofSize: 34, weight: .bold),
                        .foregroundColor: UIColor.black
                    ]
                )
            }
        }
        return await importScannedPages(pages, createdAt: Date(timeIntervalSince1970: 1_700_000_000))
    }
    #endif

    nonisolated private static func copyPDFs(_ sourceURLs: [URL], to directory: URL) throws -> [URL] {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        return try sourceURLs.compactMap { sourceURL in
            guard sourceURL.pathExtension.localizedCaseInsensitiveCompare("pdf") == .orderedSame else {
                return nil
            }
            let didAccess = sourceURL.startAccessingSecurityScopedResource()
            defer { if didAccess { sourceURL.stopAccessingSecurityScopedResource() } }

            if sourceURL.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL {
                return sourceURL
            }
            let destination = uniqueDestination(
                named: sourceURL.lastPathComponent,
                in: directory,
                fileManager: fileManager
            )
            try fileManager.copyItem(at: sourceURL, to: destination)
            return destination
        }
    }

    nonisolated private static func uniqueDestination(
        named fileName: String,
        in directory: URL,
        fileManager: FileManager,
        reserved: Set<URL> = []
    ) -> URL {
        let original = directory.appendingPathComponent(fileName)
        guard fileManager.fileExists(atPath: original.path) || reserved.contains(original) else { return original }

        let source = URL(fileURLWithPath: fileName)
        let stem = source.deletingPathExtension().lastPathComponent
        let ext = source.pathExtension
        var copyNumber = 2
        while true {
            let candidateName = ext.isEmpty ? "\(stem) \(copyNumber)" : "\(stem) \(copyNumber).\(ext)"
            let candidate = directory.appendingPathComponent(candidateName)
            if !fileManager.fileExists(atPath: candidate.path) && !reserved.contains(candidate) { return candidate }
            copyNumber += 1
        }
    }

    nonisolated private static func scanFileName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Scan \(formatter.string(from: date)).pdf"
    }
}
