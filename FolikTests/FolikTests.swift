import Combine
import PDFKit
import UIKit
import XCTest
@testable import Folik

@MainActor
final class DocumentLibraryTests: XCTestCase {
    private var workspace: URL!
    private var libraryDirectory: URL!

    override func setUpWithError() throws {
        workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("FolikTests-\(UUID().uuidString)", isDirectory: true)
        libraryDirectory = workspace.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let workspace {
            try? FileManager.default.removeItem(at: workspace)
        }
        workspace = nil
        libraryDirectory = nil
    }

    func testImportReadsMetadataAndCopiesIntoLibrary() async throws {
        let source = workspace.appendingPathComponent("Field Notes.pdf")
        try PDFTestFixture.write(to: source, pages: ["First", "Second"])
        let library = DocumentLibrary(documentsDirectory: libraryDirectory)

        let imported = await library.importDocuments(at: [source])

        let document = try XCTUnwrap(imported.first)
        XCTAssertEqual(imported.count, 1)
        XCTAssertEqual(document.displayName, "Field Notes")
        XCTAssertEqual(document.pageCount, 2)
        XCTAssertGreaterThan(document.fileSize, 0)
        XCTAssertEqual(document.url.deletingLastPathComponent(), libraryDirectory)
        XCTAssertTrue(FileManager.default.fileExists(atPath: document.url.path))
    }

    func testDuplicateImportsReceiveStableCopyNames() async throws {
        let source = workspace.appendingPathComponent("Report.pdf")
        try PDFTestFixture.write(to: source, pages: ["Report"])
        let library = DocumentLibrary(documentsDirectory: libraryDirectory)

        _ = await library.importDocuments(at: [source])
        _ = await library.importDocuments(at: [source])

        XCTAssertEqual(Set(library.documents.map(\.url.lastPathComponent)), ["Report.pdf", "Report 2.pdf"])
    }

    func testDuplicatePreservesPDFAndOrganizationWithoutCopyingReadingProgress() throws {
        let source = libraryDirectory.appendingPathComponent("Report.pdf")
        try FileManager.default.createDirectory(at: libraryDirectory, withIntermediateDirectories: true)
        try PDFTestFixture.write(to: source, pages: ["Report"])
        let sourceBytes = try Data(contentsOf: source)
        let library = DocumentLibrary(documentsDirectory: libraryDirectory)
        let original = try XCTUnwrap(library.documents.first)
        try library.organize(original, folder: "Work", tags: ["review"])
        try library.setFavorite(true, for: [original])

        let copy = try library.duplicate(original)

        XCTAssertEqual(copy.url.lastPathComponent, "Report Copy.pdf")
        XCTAssertEqual(try Data(contentsOf: copy.url), sourceBytes)
        XCTAssertEqual(library.metadata(for: copy).folder, "Work")
        XCTAssertEqual(library.metadata(for: copy).tags, ["review"])
        XCTAssertTrue(library.metadata(for: copy).isFavorite)
        XCTAssertNotEqual(copy.id, original.id)
        let reopened = DocumentLibrary(documentsDirectory: libraryDirectory)
        XCTAssertEqual(reopened.documents.first { $0.url.lastPathComponent == "Report.pdf" }?.id, original.id)
        XCTAssertEqual(reopened.documents.first { $0.url.lastPathComponent == "Report Copy.pdf" }?.id, copy.id)
    }

    func testDiscardNewDuplicateRestoresExactLibraryStateWithoutTrashRecord() throws {
        let source = libraryDirectory.appendingPathComponent("Report.pdf")
        try FileManager.default.createDirectory(at: libraryDirectory, withIntermediateDirectories: true)
        try PDFTestFixture.write(to: source, pages: ["Report"])
        let library = DocumentLibrary(documentsDirectory: libraryDirectory)
        let original = try XCTUnwrap(library.documents.first)
        try library.organize(original, folder: "Work", tags: ["review"])
        let copy = try library.duplicate(original)

        try library.discardNewDocument(copy)

        XCTAssertEqual(library.documents.map(\.url.lastPathComponent), ["Report.pdf"])
        XCTAssertTrue(library.recentlyDeleted.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.url.path))
        XCTAssertEqual(library.metadata(for: original).folder, "Work")
        XCTAssertEqual(library.metadata(for: original).tags, ["review"])
    }

    func testNonPDFInputIsIgnored() async throws {
        let source = workspace.appendingPathComponent("notes.txt")
        try Data("Not a PDF".utf8).write(to: source)
        let library = DocumentLibrary(documentsDirectory: libraryDirectory)

        let imported = await library.importDocuments(at: [source])

        XCTAssertTrue(imported.isEmpty)
        XCTAssertTrue(library.documents.isEmpty)
        XCTAssertNil(library.errorMessage)
    }

    func testScannedImagesCreateAReadableLocalPDFWithPageOrientation() async throws {
        let library = DocumentLibrary(documentsDirectory: libraryDirectory)
        let portrait = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 900)).jpegData(
            withCompressionQuality: 0.9
        ) { context in
            UIColor.systemYellow.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 900))
            NSString(string: "Folik portrait receipt").draw(
                at: CGPoint(x: 48, y: 72),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 42, weight: .bold),
                    .foregroundColor: UIColor.black
                ]
            )
        }
        let landscape = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 600)).jpegData(
            withCompressionQuality: 0.9
        ) { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 900, height: 600))
            NSString(string: "Folik landscape invoice").draw(
                at: CGPoint(x: 48, y: 72),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 42, weight: .bold),
                    .foregroundColor: UIColor.white
                ]
            )
        }

        let imported = await library.importScannedPages(
            [portrait, landscape],
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )

        let document = try XCTUnwrap(imported)
        XCTAssertTrue(document.displayName.hasPrefix("Scan "))
        XCTAssertEqual(document.pageCount, 2)
        XCTAssertEqual(document.url.deletingLastPathComponent(), libraryDirectory)
        let pdf = try XCTUnwrap(PDFDocument(url: document.url))
        XCTAssertEqual(pdf.pageCount, 2)
        XCTAssertEqual(pdf.page(at: 0)?.bounds(for: .mediaBox).size, CGSize(width: 612, height: 792))
        XCTAssertEqual(pdf.page(at: 1)?.bounds(for: .mediaBox).size, CGSize(width: 792, height: 612))
        let searchableText = pdf.string?.lowercased() ?? ""
        XCTAssertTrue(searchableText.contains("portrait receipt"), searchableText)
        XCTAssertTrue(searchableText.contains("landscape invoice"), searchableText)
    }

    func testEmptyScanShowsRecoverableErrorWithoutCreatingAFile() async {
        let library = DocumentLibrary(documentsDirectory: libraryDirectory)

        let imported = await library.importScannedPages([])

        XCTAssertNil(imported)
        XCTAssertEqual(
            library.errorMessage,
            "No scanned pages were available. Try scanning the document again."
        )
        XCTAssertTrue(library.documents.isEmpty)
    }

    func testDeleteRemovesTheLocalCopy() async throws {
        let source = workspace.appendingPathComponent("Disposable.pdf")
        try PDFTestFixture.write(to: source, pages: ["Disposable"])
        let suiteName = "FolikLibraryBookmarkTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let bookmarkStore = BookmarkStore(defaults: defaults)
        let readerStateStore = ReaderStateStore(defaults: defaults)
        let library = DocumentLibrary(
            documentsDirectory: libraryDirectory,
            bookmarkStore: bookmarkStore,
            readerStateStore: readerStateStore
        )
        let imported = await library.importDocuments(at: [source])
        let document = try XCTUnwrap(imported.first)
        bookmarkStore.save([0], for: document.url)
        readerStateStore.save(ReaderState(pageIndex: 0, layout: .singlePage), for: document.url)

        library.delete(document)

        XCTAssertTrue(library.documents.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: document.url.path))
        XCTAssertTrue(bookmarkStore.bookmarks(for: document.url, pageCount: 1).isEmpty)
        XCTAssertEqual(readerStateStore.state(for: document.url, pageCount: 1), ReaderState(pageIndex: 0, layout: .continuous))
    }

    func testRenamePreservesOrganizationBookmarksFavoriteAndReaderState() async throws {
        let source = workspace.appendingPathComponent("Original.pdf")
        try PDFTestFixture.write(to: source, pages: ["One", "Two"])
        let suiteName = "FolikRenameTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let bookmarkStore = BookmarkStore(defaults: defaults)
        let readerStateStore = ReaderStateStore(defaults: defaults)
        let library = DocumentLibrary(
            documentsDirectory: libraryDirectory,
            bookmarkStore: bookmarkStore,
            readerStateStore: readerStateStore
        )
        let imported = await library.importDocuments(at: [source])
        let original = try XCTUnwrap(imported.first)
        try library.organize(original, folder: "Work", tags: ["draft"])
        try library.setFavorite(true, for: [original])
        bookmarkStore.save([1], for: original.url)
        readerStateStore.save(ReaderState(pageIndex: 1, layout: .twoUp), for: original.url)
        let documentID = original.id

        let renamed = try library.rename(original, to: "Final Report")

        XCTAssertEqual(renamed.id, documentID)
        XCTAssertEqual(renamed.url.lastPathComponent, "Final Report.pdf")
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.url.path))
        XCTAssertEqual(library.metadata(for: renamed).folder, "Work")
        XCTAssertEqual(library.metadata(for: renamed).tags, ["draft"])
        XCTAssertTrue(library.metadata(for: renamed).isFavorite)
        XCTAssertEqual(bookmarkStore.bookmarks(for: renamed.url, pageCount: 2), [1])
        XCTAssertEqual(readerStateStore.state(for: renamed.url, pageCount: 2), ReaderState(pageIndex: 1, layout: .twoUp))
        let reopened = DocumentLibrary(
            documentsDirectory: libraryDirectory,
            bookmarkStore: bookmarkStore,
            readerStateStore: readerStateStore
        )
        XCTAssertEqual(reopened.document(id: documentID)?.url.lastPathComponent, "Final Report.pdf")
    }

    func testRenameRejectsAnExistingNameWithoutChangingFiles() async throws {
        let first = workspace.appendingPathComponent("First.pdf")
        let second = workspace.appendingPathComponent("Second.pdf")
        try PDFTestFixture.write(to: first, pages: ["First"])
        try PDFTestFixture.write(to: second, pages: ["Second"])
        let library = DocumentLibrary(documentsDirectory: libraryDirectory)
        _ = await library.importDocuments(at: [first, second])
        let firstDocument = try XCTUnwrap(library.documents.first { $0.displayName == "First" })

        XCTAssertThrowsError(try library.rename(firstDocument, to: "Second"))
        XCTAssertEqual(Set(library.documents.map(\.url.lastPathComponent)), ["First.pdf", "Second.pdf"])
    }
}

@MainActor
final class DocumentSessionTests: XCTestCase {
    private var workspace: URL!

    override func setUpWithError() throws {
        workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("FolikSessionTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let workspace {
            try? FileManager.default.removeItem(at: workspace)
        }
        workspace = nil
    }

    func testSessionLoadsPagesAndBoundsNavigation() throws {
        let url = workspace.appendingPathComponent("Guide.pdf")
        try PDFTestFixture.write(to: url, pages: ["One", "Two"])
        let session = DocumentSession(item: PDFTestFixture.item(for: url))

        XCTAssertEqual(session.pageCount, 2)
        XCTAssertEqual(session.pageLabel, "1 of 2")

        session.goToPage(99)
        guard case .goToPage(let index) = session.command?.action else {
            return XCTFail("Expected a page-navigation command")
        }
        XCTAssertEqual(index, 1)
    }

    func testReaderPositionAndLayoutPersistPerDocument() throws {
        let suiteName = "FolikReaderStateTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = ReaderStateStore(defaults: defaults)
        let url = workspace.appendingPathComponent("Guide.pdf")
        try PDFTestFixture.write(to: url, pages: ["One", "Two", "Three"])
        store.save(ReaderState(pageIndex: 2, layout: .twoUp), for: url)

        let session = DocumentSession(item: PDFTestFixture.item(for: url), readerStateStore: store)

        XCTAssertEqual(session.pageIndex, 2)
        XCTAssertEqual(session.layout, .twoUp)
        guard case .restore(let pageIndex, let layout) = session.command?.action else {
            return XCTFail("Expected a reader-state restoration command")
        }
        XCTAssertEqual(pageIndex, 2)
        XCTAssertEqual(layout, .twoUp)
        session.reportPage(session.document?.page(at: 1))
        session.setLayout(.singlePage)
        XCTAssertEqual(store.state(for: url, pageCount: 3), ReaderState(pageIndex: 1, layout: .singlePage))
    }

    func testContinueReadingTracksOpensPreservesDismissalAndMigratesRename() throws {
        let suite = "FolikResume-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ReaderStateStore(defaults: defaults)
        let first = workspace.appendingPathComponent("First.pdf")
        let second = workspace.appendingPathComponent("Second.pdf")
        try PDFTestFixture.write(to: first, pages: ["1", "2"])
        try PDFTestFixture.write(to: second, pages: ["1"])
        let documents = [PDFTestFixture.item(for: first), PDFTestFixture.item(for: second)]
        store.save(ReaderState(pageIndex: 1, layout: .singlePage), for: first)
        XCTAssertNil(store.mostRecent(in: documents), "Old reading state must not invent an open date")
        store.markOpened(first, at: Date(timeIntervalSince1970: 100))
        store.markOpened(second, at: Date(timeIntervalSince1970: 200))
        store.save(ReaderState(pageIndex: 1, layout: .twoUp), for: first)
        XCTAssertEqual(store.mostRecent(in: documents)?.document.url, second)
        store.dismissResume(for: second)
        XCTAssertNil(ReaderStateStore(defaults: defaults).mostRecent(in: documents))
        store.markOpened(first, at: Date(timeIntervalSince1970: 300))
        XCTAssertEqual(store.mostRecent(in: documents)?.pageIndex, 1)
        let renamed = workspace.appendingPathComponent("Renamed.pdf")
        try FileManager.default.moveItem(at: first, to: renamed)
        store.moveState(from: first, to: renamed)
        XCTAssertEqual(store.mostRecent(in: [PDFTestFixture.item(for: renamed)])?.pageIndex, 1)
        store.removeState(for: renamed)
        XCTAssertNil(store.mostRecent(in: [PDFTestFixture.item(for: renamed)]))
    }

    func testReaderStateClampsStalePageIndexes() throws {
        let suiteName = "FolikReaderBoundsTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = ReaderStateStore(defaults: defaults)
        let url = workspace.appendingPathComponent("Short.pdf")
        try PDFTestFixture.write(to: url, pages: ["One", "Two"])
        store.save(ReaderState(pageIndex: 99, layout: .continuous), for: url)

        let session = DocumentSession(item: PDFTestFixture.item(for: url), readerStateStore: store)

        XCTAssertEqual(session.pageIndex, 1)
        XCTAssertEqual(store.state(for: url, pageCount: 2).pageIndex, 1)
    }

    func testBookmarksPersistPerDocumentWithoutModifyingPDF() throws {
        let suiteName = "FolikBookmarkTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = BookmarkStore(defaults: defaults)
        let firstURL = workspace.appendingPathComponent("Guide.pdf")
        let secondURL = workspace.appendingPathComponent("Notes.pdf")
        try PDFTestFixture.write(to: firstURL, pages: ["One", "Two"])
        try PDFTestFixture.write(to: secondURL, pages: ["Only"])
        let originalModificationDate = try firstURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate

        let session = DocumentSession(item: PDFTestFixture.item(for: firstURL), bookmarkStore: store)
        session.toggleCurrentPageBookmark()

        XCTAssertEqual(session.bookmarkedPageIndices, [0])
        XCTAssertFalse(session.isModified)
        XCTAssertEqual(
            try firstURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
            originalModificationDate
        )

        let reopened = DocumentSession(item: PDFTestFixture.item(for: firstURL), bookmarkStore: store)
        let otherDocument = DocumentSession(item: PDFTestFixture.item(for: secondURL), bookmarkStore: store)
        XCTAssertEqual(reopened.bookmarkedPageIndices, [0])
        XCTAssertTrue(otherDocument.bookmarkedPageIndices.isEmpty)
    }

    func testBookmarkStoreDropsPageIndexesOutsideDocumentBounds() throws {
        let suiteName = "FolikBookmarkBoundsTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = BookmarkStore(defaults: defaults)
        let url = workspace.appendingPathComponent("Short.pdf")
        try PDFTestFixture.write(to: url, pages: ["One", "Two"])
        store.save([-1, 0, 8], for: url)

        let session = DocumentSession(item: PDFTestFixture.item(for: url), bookmarkStore: store)

        XCTAssertEqual(session.bookmarkedPageIndices, [0])
        XCTAssertEqual(store.bookmarks(for: url, pageCount: 2), [0])
    }

    func testIncrementalSearchFindsTextWithoutBlockingTheCaller() async throws {
        let url = workspace.appendingPathComponent("Searchable.pdf")
        try PDFTestFixture.write(to: url, pages: ["A quiet haystack", "Folik needle appears in useful context", "Another needle result"])
        let session = DocumentSession(item: PDFTestFixture.item(for: url))

        session.search(for: "needle")
        XCTAssertTrue(session.isSearching)

        let deadline = ContinuousClock.now + .seconds(3)
        while session.isSearching && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }

        XCTAssertFalse(session.isSearching)
        XCTAssertEqual(session.searchMatches.count, 2)
        XCTAssertEqual(session.searchMatches.first?.pageIndex, 1)
        XCTAssertTrue(session.searchMatches.first?.excerpt.contains("useful context") == true)
        XCTAssertEqual(session.searchProgress, 1)
        XCTAssertEqual(session.selectedSearchMatchIndex, 0)

        session.moveToSearchMatch(offset: -1)
        XCTAssertEqual(session.selectedSearchMatchIndex, 1)
    }

    func testSelectionAvailabilityPublishesOnlyWhenItsValueChanges() throws {
        let url = workspace.appendingPathComponent("Selection.pdf")
        try PDFTestFixture.write(to: url, pages: ["Selectable text"])
        let session = DocumentSession(item: PDFTestFixture.item(for: url))
        let selection = try XCTUnwrap(
            session.document?.findString("Selectable", withOptions: .caseInsensitive).first
        )
        var reportedValues: [Bool] = []
        let observation = session.$hasTextSelection
            .dropFirst()
            .sink { reportedValues.append($0) }

        session.reportSelection(selection)
        session.reportSelection(selection)
        session.reportSelection(nil)
        session.reportSelection(nil)

        XCTAssertEqual(reportedValues, [true, false])
        withExtendedLifetime(observation) {}
    }

    func testFormFieldChangesPersistAfterReopeningDocument() throws {
        let url = workspace.appendingPathComponent("Application.pdf")
        try PDFTestFixture.writeForm(to: url)
        let session = DocumentSession(item: PDFTestFixture.item(for: url))

        let field = try XCTUnwrap(session.formFields.first)
        XCTAssertEqual(field.title, "Full name")
        XCTAssertEqual(field.kind, .text)
        XCTAssertTrue(session.canFillForms)
        XCTAssertFalse(field.isFilled)

        field.annotation.widgetStringValue = "Joseph Spears"
        session.noteFormEditing()

        XCTAssertTrue(session.isModified)
        XCTAssertEqual(session.completedFormFieldCount, 1)

        session.persistChanges()
        XCTAssertFalse(session.isModified)

        let reopened = try XCTUnwrap(PDFDocument(url: url))
        let savedField = try XCTUnwrap(reopened.page(at: 0)?.annotations.first(where: { $0.fieldName == "Full name" }))
        XCTAssertEqual(savedField.widgetStringValue, "Joseph Spears")
    }

    func testFillableCopyAuthorsStandardWidgetsAndPreservesSource() throws {
        let sourceURL = workspace.appendingPathComponent("Scanned Source.pdf")
        try PDFTestFixture.write(to: sourceURL, pages: ["Scanned application background"])
        let sourceData = try Data(contentsOf: sourceURL)
        let preview = try FillablePDFPreparation.prepare(sourceData)
        XCTAssertEqual(preview.data, sourceData)
        XCTAssertEqual(preview.pageCount, 1)

        let copyURL = workspace.appendingPathComponent("Scanned Source Fillable.pdf")
        try preview.data.write(to: copyURL)
        let session = DocumentSession(item: PDFTestFixture.item(for: copyURL))

        session.beginFormFieldPlacement(.text, label: "Full name", isRequired: true)
        XCTAssertTrue(session.isPlacementActive)
        session.placeAnnotation(pageIndex: 0, point: CGPoint(x: 220, y: 620))

        session.beginFormFieldPlacement(.multilineText, label: "Comments", isRequired: false)
        session.placeAnnotation(pageIndex: 0, point: CGPoint(x: 230, y: 500))

        session.beginFormFieldPlacement(.checkbox, label: "I agree", isRequired: true)
        session.placeAnnotation(pageIndex: 0, point: CGPoint(x: 90, y: 420))

        session.beginFormFieldPlacement(.date, label: "Date", isRequired: false)
        session.placeAnnotation(pageIndex: 0, point: CGPoint(x: 180, y: 360))

        session.beginFormFieldPlacement(.signature, label: "Signature", isRequired: false)
        session.placeAnnotation(pageIndex: 0, point: CGPoint(x: 230, y: 270))

        XCTAssertEqual(session.formFields.count, 5)
        XCTAssertEqual(session.formFields.first(where: { $0.title == "Full name" })?.kind, .text)
        XCTAssertTrue(session.formFields.first(where: { $0.title == "Full name" })?.isRequired == true)
        XCTAssertFalse(session.formFields.first(where: { $0.title == "Full name" })?.isFilled == true)
        XCTAssertEqual(session.remainingRequiredFormFieldCount, 2)
        XCTAssertEqual(session.formFields.first(where: { $0.title == "Comments" })?.kind, .multilineText)
        XCTAssertEqual(session.formFields.first(where: { $0.title == "I agree" })?.kind, .checkbox)
        XCTAssertEqual(session.formFields.first(where: { $0.title == "Date" })?.kind, .text)
        XCTAssertEqual(session.formFields.first(where: { $0.title == "Signature" })?.kind, .signature)
        XCTAssertFalse(session.isPlacementActive)

        let nameField = try XCTUnwrap(session.formFields.first(where: { $0.title == "Full name" }))
        let originalBounds = nameField.annotation.bounds
        session.beginFormLayoutEditing()
        session.selectAnnotation(nameField.annotation, pageIndex: nameField.pageIndex)
        XCTAssertTrue(session.isFormLayoutEditingEnabled)
        XCTAssertTrue(session.selectedAnnotationCanMove)
        XCTAssertTrue(session.selectedAnnotationCanResize)
        session.moveSelectedAnnotation(horizontal: 12, vertical: -12)
        session.resizeSelectedAnnotation(by: 10)
        XCTAssertNotEqual(nameField.annotation.bounds, originalBounds)
        session.finishAnnotationEditing()

        let commentsField = try XCTUnwrap(session.formFields.first(where: { $0.title == "Comments" }))
        session.deleteAuthoredFormField(commentsField)
        XCTAssertEqual(session.formFields.count, 4)
        XCTAssertFalse(session.formFields.contains(where: { $0.title == "Comments" }))

        var reopened = try XCTUnwrap(PDFDocument(url: copyURL))
        XCTAssertEqual(
            (0..<reopened.pageCount).flatMap { reopened.page(at: $0)?.annotations.filter { $0.type == "Widget" } ?? [] }.count,
            4
        )

        session.undoAnnotationAction()
        XCTAssertEqual(session.formFields.count, 5)
        XCTAssertTrue(session.formFields.contains(where: { $0.title == "Comments" }))

        reopened = try XCTUnwrap(PDFDocument(url: copyURL))
        XCTAssertTrue(PDFTestFixture.hasCanonicalFormFieldTree(reopened))
        XCTAssertEqual(
            (0..<reopened.pageCount).flatMap { reopened.page(at: $0)?.annotations.filter { $0.type == "Widget" } ?? [] }.count,
            5
        )
        XCTAssertEqual(try Data(contentsOf: sourceURL), sourceData)
    }

    func testAuthoredFormFieldNamesRemainIndependent() throws {
        let url = workspace.appendingPathComponent("Repeated Fields.pdf")
        try PDFTestFixture.write(to: url, pages: ["Two names"])
        let session = DocumentSession(item: PDFTestFixture.item(for: url))

        session.beginFormFieldPlacement(.text, label: "Name", isRequired: false)
        session.placeAnnotation(pageIndex: 0, point: CGPoint(x: 180, y: 620))
        session.beginFormFieldPlacement(.text, label: "Name", isRequired: false)
        session.placeAnnotation(pageIndex: 0, point: CGPoint(x: 180, y: 560))

        XCTAssertEqual(Set(session.formFields.compactMap { $0.annotation.fieldName }), ["Name", "Name 2"])
        XCTAssertEqual(session.formFields.map(\.title), ["Name", "Name"])
    }

    func testCaptionedRuleAndUnrelatedDivider() {
        let fields = FormFieldSuggestionEngine.inferSuggestions(pageIndex: 0,
            pageBounds: CGRect(x: 0, y: 0, width: 500, height: 500),
            lines: [.init(text: "Volunteer Signature", normalizedBounds: CGRect(x: 0.1, y: 0.37, width: 0.31, height: 0.025)),
                    .init(text: "Date", normalizedBounds: CGRect(x: 0.7, y: 0.37, width: 0.08, height: 0.025))],
            rectangleBounds: [], rules: [CGRect(x: 50, y: 200, width: 400, height: 1),
                                        CGRect(x: 30, y: 440, width: 180, height: 1)])
        XCTAssertEqual(fields.map(\.kind), [.signature, .date])
        XCTAssertTrue(fields.allSatisfy { $0.bounds.minY == 201 })
    }

    func testSerializedFontLength() {
        let prefix = "%PDF-1.4\n1 0 obj\n<< /Type /Catalog >>\nendobj\n"
        let body = prefix + "2 0 obj\n<< /Length1 4 >> \nstream\nABCD\nendstream\nendobj\n"
        let xref = "xref\n0 3\n0000000000 65535 f \n0000000009 00000 n \n" + String(format: "%010d", prefix.utf8.count) + " 00000 n \n"
        let pdf = body + xref + "trailer\n<< /Size 3 /Root 1 0 R >>\nstartxref\n\(body.utf8.count)\n%%EOF\n"
        let fixed = PDFAcroFormRepair.repair(Data(pdf.utf8))
        XCTAssertTrue(String(decoding: fixed, as: UTF8.self).contains("/Length 4"))
        XCTAssertEqual(PDFAcroFormRepair.repair(fixed), fixed)
        for invalid in [pdf.replacingOccurrences(of: "ABCD", with: "ABC"),
                        pdf.replacingOccurrences(of: "/Size 3", with: "/Size 3 /Encrypt 3 0 R")] {
            XCTAssertEqual(PDFAcroFormRepair.repair(Data(invalid.utf8)), Data(invalid.utf8))
        }
    }

    func testTapFillManualSizeRoundTrip() throws {
        let url = workspace.appendingPathComponent("ManualSize.pdf")
        let bounds = CGRect(x: 0, y: 0, width: 320, height: 420)
        try UIGraphicsPDFRenderer(bounds: bounds).pdfData { $0.beginPage() }.write(to: url)
        let session = DocumentSession(item: PDFTestFixture.item(for: url))
        let source = try XCTUnwrap(session.document)
        var field = FormFieldSuggestion(pageIndex: 0, kind: .text, label: "Name",
            bounds: CGRect(x: 20, y: 40, width: 200, height: 48), reason: "Manual")
        field.tapTextSize = 20
        field.tapInk = .blue
        field.tapAlignment = .right
        let draft = TapDraft(fields: [field], answers: [field.id: .text("Peggy Jay")], dates: [:], position: 0)
        let restored = try JSONDecoder().decode(TapDraft.self, from: JSONEncoder().encode(draft))
        XCTAssertEqual(restored.fields.first?.tapTextSize, 20)
        XCTAssertTrue(session.applyTapFill(restored.fields, answers: restored.answers, source: source))
        let reopened = try XCTUnwrap(PDFDocument(url: url))
        let saved = try XCTUnwrap(reopened.page(at: 0)?.annotations.first)
        let preview = XCTAttachment(image: try XCTUnwrap(reopened.page(at: 0)).thumbnail(of: CGSize(width: 640, height: 840), for: .cropBox))
        preview.name = "Manual size saved PDF"
        preview.lifetime = .keepAlways
        add(preview)
        XCTAssertEqual(saved.alignment, .right)
        var blue: CGFloat = 0
        XCTAssertTrue(try XCTUnwrap(saved.fontColor).getRed(nil, green: nil, blue: &blue, alpha: nil))
        XCTAssertGreaterThan(blue, 0.8)
        XCTAssertEqual(saved.contents, "Peggy Jay")
        XCTAssertEqual(try XCTUnwrap(saved.font).pointSize, 20, accuracy: 0.1)
        field.tapTextSize = nil
        let auto = try XCTUnwrap(restored.answers[field.id]?.annotation(for: field))
        XCTAssertEqual(auto.font?.pointSize, 16)
    }

    func testTapFillUsesAvailableLinesBeforeShrinking() throws {
        let field = FormFieldSuggestion(pageIndex: 0, kind: .text, label: "Address",
            bounds: CGRect(x: 10, y: 10, width: 150, height: 80), reason: "Manual")
        let answer = TapAnswer.text("1234 River Road, Apartment 32, Springfield, Illinois 62701")
        let mark = try XCTUnwrap(answer.annotation(for: field))
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(mark.font).pointSize, 12)
        XCTAssertTrue(field.bounds.contains(mark.bounds))
        XCTAssertGreaterThan(mark.bounds.height, 35)
    }

    func testCompactOptionsAndAlignment() throws {
        let frame = CGRect(x: 0, y: 0, width: 300, height: 400)
        let found = FormFieldSuggestionEngine.inferSuggestions(pageIndex: 0, pageBounds: frame,
            lines: [.init(text: "Yes", normalizedBounds: CGRect(x: 0.14, y: 0.5, width: 0.1, height: 0.03))],
            rectangleBounds: [CGRect(x: 30, y: 201, width: 9, height: 9)])
        XCTAssertTrue(found.contains { $0.kind == .checkbox })
        let field = FormFieldSuggestion(pageIndex: 0, kind: .text, label: "Email", bounds: frame, reason: "Detected box")
        let mark = try XCTUnwrap(TapAnswer.text("Robin").annotation(for: field))
        XCTAssertEqual(field.keyboard, .emailAddress)
        var phone = field
        phone.label = "Phone number"
        XCTAssertEqual(phone.keyboard, .phonePad)
        phone.label = "Zip code"
        XCTAssertEqual(phone.keyboard, .numbersAndPunctuation)
        XCTAssertLessThan(mark.bounds.height, 40)
        XCTAssertEqual(mark.bounds.midY, frame.midY, accuracy: 1)
    }

    func testAutomaticLines() async throws {
        for scanned in [false, true] {
            let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
            func draw() {
                UIColor.white.setFill()
                UIRectFill(bounds)
                UIColor.black.setFill()
                for (label, x, y, start, width) in [("Name:", 36, 100, 102, 192), ("Date:", 320, 100, 380, 128),
                                                    ("Signature:", 36, 200, 140, 230), ("Email:", 36, 300, 110, 210)] {
                    (label as NSString).draw(at: CGPoint(x: x, y: y - 19), withAttributes: [.font: UIFont.systemFont(ofSize: 17)])
                    UIRectFill(CGRect(x: start, y: y, width: width, height: 1))
                }
                ("alex@example.org" as NSString).draw(at: CGPoint(x: 116, y: 281), withAttributes: [.font: UIFont.systemFont(ofSize: 16)])
                UIRectFrame(CGRect(x: 40, y: 350, width: 20, height: 20))
                ("Agree" as NSString).draw(at: CGPoint(x: 70, y: 350), withAttributes: [.font: UIFont.systemFont(ofSize: 18)])
            }
            let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
                context.beginPage()
                if scanned { UIGraphicsImageRenderer(bounds: bounds).image { _ in draw() }.draw(in: bounds) }
                else { draw() }
            }
            let found = try await FormFieldSuggestionEngine.suggestions(in: data)
            XCTAssertEqual(found.count, 4, String(describing: found))
            let url = workspace.appendingPathComponent("Tap-\(scanned).pdf")
            try data.write(to: url)
            let session = DocumentSession(item: PDFTestFixture.item(for: url))
            let source = try XCTUnwrap(session.document)
            let answers: [UUID: TapAnswer] = [
                try XCTUnwrap(found.first { $0.kind == .text }).id: .text("Robin Lee"),
                try XCTUnwrap(found.first { $0.kind == .checkbox }).id: .check,
                try XCTUnwrap(found.first { $0.kind == .signature }).id: .signature(SignatureAsset(kind: .signature, strokes: [], typedText: "Robin Lee"))
            ]
            XCTAssertTrue(session.applyTapFill(found, answers: answers, source: source))
            XCTAssertFalse(session.applyTapFill(found, answers: answers, source: source))
            let saved = try XCTUnwrap(PDFDocument(url: url))
            let page = try XCTUnwrap(saved.page(at: 0))
            XCTAssertEqual(page.annotations.count, 3)
            XCTAssertTrue(page.annotations.contains { $0.userName == "Folik Signature" })
            XCTAssertTrue(page.annotations.contains { $0.type == "Ink" })
            let raster = XCTAttachment(image: page.thumbnail(of: CGSize(width: 1000, height: 1294), for: .cropBox))
            raster.lifetime = .keepAlways
            add(raster)
            session.undoAnnotationAction()
            XCTAssertTrue(session.annotations.isEmpty)
            session.redoAnnotationAction()
            XCTAssertEqual(session.annotations.count, 3)
            XCTAssertTrue(found.contains { abs($0.bounds.minX - 102) < 3 && abs($0.bounds.width - 192) < 4 && abs($0.bounds.minY - 692) < 3 })
            XCTAssertTrue(found.contains { $0.kind == .date && abs($0.bounds.width - 128) < 4 })
            XCTAssertTrue(found.contains { $0.kind == .signature && abs($0.bounds.width - 230) < 4 })
            XCTAssertTrue(found.contains { $0.kind == .checkbox })
            XCTAssertFalse(found.contains { $0.bounds.contains(CGPoint(x: 145, y: 501)) })
        }
    }

    func testFormFieldSuggestionsInferBoxesLabelsAndCheckboxes() {
        let pageBounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let lines = [
            ScannedPDFWriter.RecognizedLine(
                text: "Customer name:",
                normalizedBounds: CGRect(x: 0.1, y: 0.78, width: 0.2, height: 0.035)
            ),
            ScannedPDFWriter.RecognizedLine(
                text: "Subscribe to updates",
                normalizedBounds: CGRect(x: 0.19, y: 0.50, width: 0.25, height: 0.03)
            ),
            ScannedPDFWriter.RecognizedLine(
                text: "Date:",
                normalizedBounds: CGRect(x: 0.1, y: 0.35, width: 0.08, height: 0.03)
            )
        ]
        let suggestions = FormFieldSuggestionEngine.inferSuggestions(
            pageIndex: 0,
            pageBounds: pageBounds,
            lines: lines,
            rectangleBounds: [
                CGRect(x: 205, y: 612, width: 270, height: 38),
                CGRect(x: 62, y: 392, width: 24, height: 24)
            ]
        )

        XCTAssertTrue(suggestions.contains { $0.label == "Customer name" && $0.kind == .text })
        XCTAssertTrue(suggestions.contains { $0.label == "Subscribe to updates" && $0.kind == .checkbox })
        XCTAssertTrue(suggestions.contains { $0.label == "Date" && $0.kind == .date })
        XCTAssertTrue(suggestions.allSatisfy { pageBounds.contains($0.bounds) })
    }

    func testCompatibilityFormClassifiesStandardWidgetsAndGroupsRadioOptions() throws {
        let url = workspace.appendingPathComponent("Compatibility.pdf")
        try PDFTestFixture.writeCompatibilityForm(to: url)
        let session = DocumentSession(item: PDFTestFixture.item(for: url))

        XCTAssertEqual(session.formFields.count, 7)
        XCTAssertEqual(session.formFieldCount, 6)
        XCTAssertEqual(session.fillableFormFieldCount, 5)
        XCTAssertEqual(session.completedFormFieldCount, 1)
        XCTAssertEqual(session.requiredFormFieldCount, 2)
        XCTAssertEqual(session.remainingRequiredFormFieldCount, 2)
        XCTAssertEqual(session.formFields.first(where: { $0.title == "Full name" })?.kind, .text)
        XCTAssertEqual(session.formFields.first(where: { $0.title == "Comments" })?.kind, .multilineText)
        XCTAssertEqual(session.formFields.first(where: { $0.title == "Subscribe" })?.kind, .checkbox)
        XCTAssertEqual(session.formFields.filter { $0.title == "Contact preference" }.map(\.kind), [.radio, .radio])
        XCTAssertEqual(session.formFields.first(where: { $0.title == "Favorite color" })?.kind, .choice)

        let signature = try XCTUnwrap(session.formFields.first(where: { $0.title == "Approval" }))
        XCTAssertEqual(signature.kind, .signature)
        XCTAssertFalse(signature.isEditable)
        XCTAssertEqual(
            signature.limitation,
            "Use Annotations > Add > Signature for a visual signature. Certificate signing isn't supported."
        )
    }

    func testButtonChoiceAndMultilineValuesPersistAndReopen() throws {
        let url = workspace.appendingPathComponent("Compatibility.pdf")
        try PDFTestFixture.writeCompatibilityForm(to: url)
        let session = DocumentSession(item: PDFTestFixture.item(for: url))

        let comments = try XCTUnwrap(session.formFields.first(where: { $0.title == "Comments" }))
        let checkbox = try XCTUnwrap(session.formFields.first(where: { $0.title == "Subscribe" }))
        let email = try XCTUnwrap(session.formFields
            .filter { $0.title == "Contact preference" }
            .min { $0.annotation.bounds.minX < $1.annotation.bounds.minX })
        let choice = try XCTUnwrap(session.formFields.first(where: { $0.title == "Favorite color" }))

        comments.annotation.widgetStringValue = "Line one\nLine two"
        checkbox.annotation.buttonWidgetState = .onState
        email.annotation.buttonWidgetState = .onState
        choice.annotation.widgetStringValue = "Blue"
        session.noteFormEditing()

        XCTAssertTrue(session.isModified)
        XCTAssertEqual(session.completedFormFieldCount, 4)
        session.persistChanges()

        let reopened = try XCTUnwrap(PDFDocument(url: url))
        let annotations = (0..<reopened.pageCount).flatMap { reopened.page(at: $0)?.annotations ?? [] }
        XCTAssertEqual(annotations.first(where: { $0.fieldName == "Comments" })?.widgetStringValue, "Line one\nLine two")
        XCTAssertEqual(annotations.first(where: { $0.fieldName == "Subscribe" })?.buttonWidgetState, .onState)
        XCTAssertEqual(annotations
            .filter { $0.fieldName == "Contact preference" }
            .min { $0.bounds.minX < $1.bounds.minX }?.buttonWidgetState, .onState)
        XCTAssertEqual(annotations.first(where: { $0.fieldName == "Favorite color" })?.widgetStringValue, "Blue")
        XCTAssertTrue(PDFTestFixture.hasCanonicalFormFieldTree(reopened))
    }

    func testRevertRestoresButtonStatesAndChoiceValues() throws {
        let url = workspace.appendingPathComponent("Compatibility.pdf")
        try PDFTestFixture.writeCompatibilityForm(to: url)
        let session = DocumentSession(item: PDFTestFixture.item(for: url))
        let checkbox = try XCTUnwrap(session.formFields.first(where: { $0.title == "Subscribe" }))
        let choice = try XCTUnwrap(session.formFields.first(where: { $0.title == "Favorite color" }))

        checkbox.annotation.buttonWidgetState = .onState
        choice.annotation.widgetStringValue = "Blue"
        session.noteFormEditing()
        session.revertFormChanges()

        XCTAssertFalse(session.isModified)
        XCTAssertEqual(checkbox.annotation.buttonWidgetState, .offState)
        XCTAssertEqual(choice.annotation.widgetStringValue, "Red")
        XCTAssertEqual(session.completedFormFieldCount, 1)
    }

    func testNextIncompleteFieldPrioritizesRequiredLogicalFields() throws {
        let url = workspace.appendingPathComponent("Compatibility.pdf")
        try PDFTestFixture.writeCompatibilityForm(to: url)
        let session = DocumentSession(item: PDFTestFixture.item(for: url))

        session.goToNextIncompleteFormField()
        guard case .goToAnnotation(let first, _) = session.command?.action else {
            return XCTFail("Expected navigation to the first required field")
        }
        XCTAssertEqual(first.fieldName, "Full name")

        first.widgetStringValue = "Joseph Spears"
        session.noteFormEditing()
        session.goToNextIncompleteFormField()
        guard case .goToAnnotation(let second, _) = session.command?.action else {
            return XCTFail("Expected navigation to the remaining required field")
        }
        XCTAssertEqual(second.fieldName, "Contact preference")
    }

    func testXFAOnlyFormReportsAnExplicitCompatibilityNotice() throws {
        let url = workspace.appendingPathComponent("XFA.pdf")
        try PDFTestFixture.writeXFAForm(to: url)
        let session = DocumentSession(item: PDFTestFixture.item(for: url))

        XCTAssertTrue(session.formFields.isEmpty)
        XCTAssertEqual(session.formFieldCount, 0)
        XCTAssertEqual(session.formCompatibilityNotice, "This PDF uses an XFA form, which iOS cannot fill.")
    }

    func testInkAnnotationPersistsAndDeletionCanBeUndone() throws {
        let url = workspace.appendingPathComponent("Annotated.pdf")
        try PDFTestFixture.write(to: url, pages: ["Draw here"])
        let session = DocumentSession(item: PDFTestFixture.item(for: url))
        session.inkColor = .red
        session.inkLineWidth = 5

        session.addInkAnnotation(
            pageIndex: 0,
            points: [CGPoint(x: 80, y: 500), CGPoint(x: 120, y: 530), CGPoint(x: 170, y: 510)]
        )

        XCTAssertEqual(session.annotations.count, 1)
        XCTAssertEqual(session.annotations.first?.title, "Drawing")
        XCTAssertFalse(session.isModified)
        var reopened = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(reopened.page(at: 0)?.annotations.filter { $0.type == "Ink" }.count, 1)

        let item = try XCTUnwrap(session.annotations.first)
        session.deleteAnnotation(item)
        XCTAssertTrue(session.annotations.isEmpty)
        XCTAssertTrue(session.canUndoAnnotation)
        reopened = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(reopened.page(at: 0)?.annotations.filter { $0.type == "Ink" }.count, 0)

        session.undoAnnotationAction()
        XCTAssertEqual(session.annotations.count, 1)
        XCTAssertTrue(session.canRedoAnnotation)
        reopened = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(reopened.page(at: 0)?.annotations.filter { $0.type == "Ink" }.count, 1)

        session.redoAnnotationAction()
        XCTAssertTrue(session.annotations.isEmpty)
        session.undoAnnotationAction()
        XCTAssertEqual(session.annotations.count, 1)
    }

    func testSmallFormControlsAndLongSignature() throws {
        let url = workspace.appendingPathComponent("Fit.pdf")
        try PDFTestFixture.write(to: url, pages: ["Review"])
        let session = DocumentSession(item: PDFTestFixture.item(for: url))
        let page = try XCTUnwrap(session.document?.page(at: 0))
        session.beginFormFieldPlacement(.checkbox, label: "Agree", isRequired: false)
        session.placeAnnotation(pageIndex: 0, point: CGPoint(x: 40, y: 400))
        let check = try XCTUnwrap(session.formFields.first?.annotation)
        session.beginFormLayoutEditing()
        session.selectAnnotation(check, pageIndex: 0)
        session.resizeSelectedAnnotation(by: -10)
        XCTAssertLessThan(check.bounds.width, 30)
        session.beginFormFieldPlacement(.text, label: "Email", isRequired: false)
        session.placeAnnotation(pageIndex: 0, point: CGPoint(x: 300, y: 300))
        let field = try XCTUnwrap(session.formFields.first { $0.kind == .text })
        let email = "alexandra.williams-johnson@northwest-example.org"
        field.annotation.widgetStringValue = email
        session.noteFormEditing()
        XCTAssertLessThan((email as NSString).size(withAttributes: [.font: try XCTUnwrap(field.annotation.font)]).width, field.annotation.bounds.width)
        let name = "Alexandra Williams-Johnson Rodriguez"
        session.beginSignaturePlacement(SignatureAsset(kind: .signature, strokes: [], typedText: name))
        session.placeAnnotation(pageIndex: 0, point: CGPoint(x: 300, y: 200))
        let signature = try XCTUnwrap(page.annotations.last)
        session.beginAnnotationEditing()
        session.selectAnnotation(signature, pageIndex: 0)
        session.resizeSelectedAnnotation(by: -10)
        XCTAssertLessThan((name as NSString).size(withAttributes: [.font: try XCTUnwrap(signature.font)]).width, signature.bounds.width)
        let reopened = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0))
        XCTAssertTrue(reopened.annotations.contains { $0.widgetStringValue == email })
        let shot = XCTAttachment(image: reopened.thumbnail(of: CGSize(width: 1224, height: 1584), for: .cropBox))
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testTransparentTextEditsSurviveResizeUndoAndReopen() throws {
        let url = workspace.appendingPathComponent("Transparent.pdf")
        let rect = CGRect(x: 0, y: 0, width: 612, height: 792)
        try UIGraphicsPDFRenderer(bounds: rect).writePDF(to: url) { context in
            context.beginPage()
            context.cgContext.setFillColor(UIColor.yellow.cgColor)
            context.cgContext.fill(rect)
        }
        let session = DocumentSession(item: PDFTestFixture.item(for: url))
        let page = try XCTUnwrap(session.document?.page(at: 0))
        session.beginAnnotationPlacement(.textBox, text: "Original address")
        session.placeAnnotation(pageIndex: 0, point: CGPoint(x: 300, y: 400))
        let box = try XCTUnwrap(page.annotations.first)
        session.beginAnnotationEditing()
        session.selectAnnotation(box, pageIndex: 0)
        session.editTextBox(box, text: "12 Birch St", size: 12, transparent: true)
        XCTAssertEqual(box.font?.pointSize, 12)
        XCTAssertEqual(box.color.cgColor.alpha, 0)
        session.undoAnnotationAction()
        XCTAssertEqual(box.contents, "Original address")
        XCTAssertEqual(box.border?.lineWidth, 1)
        session.redoAnnotationAction()
        session.resizeSelectedAnnotation(by: 5)
        session.moveSelectedAnnotation(horizontal: 1, vertical: 0)
        XCTAssertEqual(box.bounds.midX, 301, accuracy: 0.01)
        let saved = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0)?.annotations.first)
        XCTAssertEqual(saved.contents, "12 Birch St")
        XCTAssertEqual(saved.font?.pointSize, 12)
        XCTAssertEqual(TextBoxLayout.preferredSize(saved), 12)
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 612, height: 792, bitsPerComponent: 8,
            bytesPerRow: 612 * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let reopened = try XCTUnwrap(PDFDocument(url: url))
        try XCTUnwrap(reopened.page(at: 0)).draw(with: .mediaBox, to: bitmap)
        let pixels = try XCTUnwrap(bitmap.data).assumingMemoryBound(to: UInt8.self)
        let offset = (392 * 612 + Int(saved.bounds.maxX - 5)) * 4
        XCTAssertGreaterThan(pixels[offset], 220)
        XCTAssertGreaterThan(pixels[offset + 1], 220)
        XCTAssertLessThan(pixels[offset + 2], 40)
        XCTAssertTrue(TextBoxLayout.isTransparent(saved))
        XCTAssertEqual(saved.border?.lineWidth ?? 0, 0)
    }

    func testCompactTextBoxFitsAfterResizeAndReopen() throws {
        let url = workspace.appendingPathComponent("Compact.pdf")
        try PDFTestFixture.write(to: url, pages: ["Review"])
        let session = DocumentSession(item: PDFTestFixture.item(for: url))
        let page = try XCTUnwrap(session.document?.page(at: 0))
        session.beginAnnotationPlacement(.textBox, text: "OK")
        session.placeAnnotation(pageIndex: 0, point: CGPoint(x: 100, y: 500))
        let short = try XCTUnwrap(page.annotations.first)
        XCTAssertLessThan(short.bounds.width, 48)
        XCTAssertLessThan(short.bounds.height, 32)

        let text = "Please check the attached details before signing.\nLine two\nLine three\nLine four\nFinal gyp"
        session.beginAnnotationPlacement(.textBox, text: text)
        session.placeAnnotation(pageIndex: 0, point: .zero)
        let box = try XCTUnwrap(page.annotations.last)
        let original = box.bounds
        XCTAssertGreaterThan(original.height, 76)
        session.beginAnnotationEditing()
        session.selectAnnotation(short, pageIndex: 0)
        session.resizeSelectedAnnotation(by: -5)
        XCTAssertLessThan(short.bounds.width, 32)
        XCTAssertLessThan(short.bounds.height, 22)
        XCTAssertLessThan(try XCTUnwrap(short.font).pointSize, 16)
        session.undoAnnotationAction()
        XCTAssertEqual(short.font?.pointSize, 16)
        session.redoAnnotationAction()
        XCTAssertLessThan(try XCTUnwrap(short.font).pointSize, 16)
        session.resizeSelectedAnnotation(by: 5)
        XCTAssertEqual(short.font?.pointSize, 16)
        session.resizeSelectedAnnotation(by: -5)
        session.selectAnnotation(box, pageIndex: 0)
        session.resizeSelectedAnnotation(by: -10)
        XCTAssertLessThan(box.bounds.width, original.width)
        let reopened = try XCTUnwrap(PDFDocument(url: url))
        let saved = try XCTUnwrap(reopened.page(at: 0)?.annotations.last)
        XCTAssertEqual(saved.contents, text)
        XCTAssertTrue(page.bounds(for: .cropBox).contains(saved.bounds))
        let font = try XCTUnwrap(saved.font)
        let required = (text as NSString).boundingRect(
            with: CGSize(width: saved.bounds.width - 4, height: .greatestFiniteMagnitude),
            options: .usesLineFragmentOrigin, attributes: [.font: font], context: nil
        )
        XCTAssertGreaterThanOrEqual(saved.bounds.height, required.height + 4)
        let image = try XCTUnwrap(reopened.page(at: 0)).thumbnail(of: CGSize(width: 1224, height: 1584), for: .cropBox)
        let attachment = XCTAttachment(image: image)
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testNotesTextBoxesAndShapesPersistAfterPlacement() throws {
        let url = workspace.appendingPathComponent("Placed Annotations.pdf")
        try PDFTestFixture.write(to: url, pages: ["Place here"])
        let session = DocumentSession(item: PDFTestFixture.item(for: url))

        session.beginAnnotationPlacement(.note, text: "Review this paragraph")
        session.placeAnnotation(pageIndex: 0, point: CGPoint(x: 90, y: 650))
        session.beginAnnotationPlacement(.textBox, text: "Approved for release")
        session.placeAnnotation(pageIndex: 0, point: CGPoint(x: 300, y: 560))
        session.beginAnnotationPlacement(.rectangle)
        session.placeAnnotation(pageIndex: 0, point: CGPoint(x: 280, y: 430))
        session.beginAnnotationPlacement(.circle)
        session.placeAnnotationAtCurrentPageCenter()

        XCTAssertEqual(session.annotations.map(\.title), ["Note", "Text box", "Shape", "Shape"])
        XCTAssertEqual(session.annotations.first?.excerpt, "Review this paragraph")
        XCTAssertTrue(session.canUndoAnnotation)

        let reopened = try XCTUnwrap(PDFDocument(url: url))
        let types = reopened.page(at: 0)?.annotations.compactMap(\.type) ?? []
        XCTAssertEqual(types.filter { $0 != "Popup" }, ["Text", "FreeText", "Square", "Circle"])
        XCTAssertEqual(reopened.page(at: 0)?.annotations.first?.contents, "Review this paragraph")

        let note = try XCTUnwrap(session.annotations.first(where: { $0.title == "Note" }))
        session.deleteAnnotation(note)
        let withoutNote = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertFalse(withoutNote.page(at: 0)?.annotations.contains(where: { $0.type == "Text" }) == true)
        XCTAssertFalse(withoutNote.page(at: 0)?.annotations.contains(where: { $0.type == "Popup" }) == true)
        session.undoAnnotationAction()
        XCTAssertTrue(session.annotations.contains(where: { $0.title == "Note" }))
    }

    func testStampResizePreservesPublishedPathsAndHistory() throws {
        let url = workspace.appendingPathComponent("Stamp history.pdf")
        try PDFTestFixture.write(to: url, pages: ["Review"])
        let session = DocumentSession(item: PDFTestFixture.item(for: url))
        session.beginStampPlacement(.approved)
        session.placeAnnotation(pageIndex: 0, point: CGPoint(x: 300, y: 430))
        let old = try XCTUnwrap(session.annotations.first?.annotation)
        let strokes = try XCTUnwrap(old.paths?.map { $0.bounds })
        XCTAssertGreaterThan(strokes.count, 4)
        session.beginAnnotationEditing()
        session.selectAnnotation(old, pageIndex: 0)
        session.moveSelectedAnnotation(horizontal: 12, vertical: -12)
        let moved = old.bounds
        session.resizeSelectedAnnotation(by: 10)
        let resized = try XCTUnwrap(session.selectedAnnotation?.annotation)
        XCTAssertFalse(resized === old)
        XCTAssertEqual(old.paths?.map { $0.bounds }, strokes)
        XCTAssertEqual(resized.paths?.count, strokes.count)
        XCTAssertGreaterThan(try XCTUnwrap(resized.paths?.first?.bounds.width), strokes[0].width)
        session.undoAnnotationAction()
        XCTAssertTrue(session.annotations.first?.annotation === old)
        XCTAssertEqual(old.bounds, moved)
        session.undoAnnotationAction()
        XCTAssertNotEqual(old.bounds, moved)
        session.redoAnnotationAction()
        session.redoAnnotationAction()
        XCTAssertTrue(session.annotations.first?.annotation === resized)
        let reopened = try XCTUnwrap(PDFDocument(url: url))
        let stamps = try XCTUnwrap(reopened.page(at: 0)?.annotations.filter { $0.userName == "Folik Stamp" })
        XCTAssertEqual(stamps.count, 1)
        XCTAssertEqual(stamps.first?.contents, "APPROVED")
        XCTAssertEqual(stamps.first?.paths?.count, strokes.count)
        XCTAssertEqual(try XCTUnwrap(stamps.first?.bounds.width), moved.width + 20, accuracy: 0.01)
    }

    func testStandardStampPersistsAndCanBeMovedAndResized() throws {
        let url = workspace.appendingPathComponent("Stamped Review.pdf")
        try PDFTestFixture.write(to: url, pages: ["Review this document"])
        let session = DocumentSession(item: PDFTestFixture.item(for: url))

        session.beginStampPlacement(.approved)
        session.placeAnnotation(pageIndex: 0, point: CGPoint(x: 300, y: 430))

        let stamp = try XCTUnwrap(session.annotations.first)
        XCTAssertEqual(stamp.title, "Approved")
        XCTAssertEqual(stamp.annotation.type, "Ink")
        XCTAssertEqual(stamp.annotation.contents, "APPROVED")
        XCTAssertTrue(session.canMoveAnnotation(stamp.annotation))

        let originalBounds = stamp.annotation.bounds
        session.beginAnnotationEditing()
        session.selectAnnotation(stamp.annotation, pageIndex: 0)
        XCTAssertTrue(session.selectedAnnotationCanResize)
        session.moveSelectedAnnotation(horizontal: 12, vertical: -12)
        session.resizeSelectedAnnotation(by: 10)

        let reopened = try XCTUnwrap(PDFDocument(url: url))
        let persisted = try XCTUnwrap(reopened.page(at: 0)?.annotations.first { $0.type == "Ink" })
        XCTAssertEqual(persisted.userName, "Folik Stamp")
        XCTAssertEqual(persisted.contents, "APPROVED")
        XCTAssertEqual(persisted.bounds.origin.x, originalBounds.origin.x + 2, accuracy: 0.01)
        XCTAssertEqual(persisted.bounds.origin.y, originalBounds.origin.y - 22, accuracy: 0.01)
        XCTAssertEqual(persisted.bounds.width, originalBounds.width + 20, accuracy: 0.01)
        XCTAssertEqual(persisted.bounds.height, originalBounds.height + 20, accuracy: 0.01)
    }

    func testSelectedAnnotationMovesResizesAndParticipatesInHistory() throws {
        let url = workspace.appendingPathComponent("Transformed Annotation.pdf")
        try PDFTestFixture.write(to: url, pages: ["Transform here"])
        let session = DocumentSession(item: PDFTestFixture.item(for: url))
        session.beginAnnotationPlacement(.rectangle)
        session.placeAnnotation(pageIndex: 0, point: CGPoint(x: 250, y: 430))

        let shape = try XCTUnwrap(session.annotations.first)
        let originalBounds = shape.annotation.bounds
        session.beginAnnotationEditing()
        session.selectAnnotation(shape.annotation, pageIndex: 0)
        XCTAssertTrue(session.canMoveAnnotation(shape.annotation))
        XCTAssertTrue(session.selectedAnnotationCanResize)

        let circle = PDFAnnotation(bounds: .zero, forType: .circle, withProperties: nil)
        let markup = PDFAnnotation(bounds: .zero, forType: .highlight, withProperties: nil)
        XCTAssertTrue(session.canMoveAnnotation(circle))
        XCTAssertFalse(session.canMoveAnnotation(markup))

        session.moveSelectedAnnotation(horizontal: 12, vertical: -12)
        let movedBounds = shape.annotation.bounds
        XCTAssertEqual(movedBounds.origin.x, originalBounds.origin.x + 12, accuracy: 0.01)
        XCTAssertEqual(movedBounds.origin.y, originalBounds.origin.y - 12, accuracy: 0.01)

        session.undoAnnotationAction()
        XCTAssertEqual(shape.annotation.bounds, originalBounds)
        session.redoAnnotationAction()
        XCTAssertEqual(shape.annotation.bounds, movedBounds)

        session.resizeSelectedAnnotation(by: 10)
        let resizedBounds = shape.annotation.bounds
        XCTAssertEqual(resizedBounds.width, movedBounds.width + 20, accuracy: 0.01)
        XCTAssertEqual(resizedBounds.height, movedBounds.height + 20, accuracy: 0.01)

        let reopened = try XCTUnwrap(PDFDocument(url: url))
        let persistedShape = try XCTUnwrap(reopened.page(at: 0)?.annotations.first { $0.type == "Square" })
        XCTAssertEqual(persistedShape.bounds.width, resizedBounds.width, accuracy: 0.01)
        XCTAssertEqual(persistedShape.bounds.height, resizedBounds.height, accuracy: 0.01)
    }

    func testAnnotationAppearanceChangesPersistAndParticipateInHistory() throws {
        let url = workspace.appendingPathComponent("Styled Annotation.pdf")
        try PDFTestFixture.write(to: url, pages: ["Style this annotation"])
        let session = DocumentSession(item: PDFTestFixture.item(for: url))
        session.beginAnnotationPlacement(.rectangle)
        session.placeAnnotationAtCurrentPageCenter()

        let shape = try XCTUnwrap(session.annotations.first)
        session.beginAnnotationEditing()
        session.selectAnnotation(shape.annotation, pageIndex: 0)
        XCTAssertTrue(session.selectedAnnotationCanChangeColor)
        XCTAssertTrue(session.selectedAnnotationCanChangeLineWidth)
        XCTAssertTrue(session.selectedAnnotationUsesColor(.blue))
        XCTAssertEqual(try XCTUnwrap(session.selectedAnnotationLineWidth), 3, accuracy: 0.01)

        session.setSelectedAnnotationColor(.red)
        XCTAssertTrue(session.selectedAnnotationUsesColor(.red))
        session.setSelectedAnnotationLineWidth(6)
        XCTAssertEqual(try XCTUnwrap(shape.annotation.border?.lineWidth), 6, accuracy: 0.01)

        session.undoAnnotationAction()
        XCTAssertEqual(try XCTUnwrap(shape.annotation.border?.lineWidth), 3, accuracy: 0.01)
        XCTAssertTrue(session.selectedAnnotationUsesColor(.red))
        session.undoAnnotationAction()
        XCTAssertTrue(session.selectedAnnotationUsesColor(.blue))
        session.redoAnnotationAction()
        session.redoAnnotationAction()

        let reopened = try XCTUnwrap(PDFDocument(url: url))
        let persisted = try XCTUnwrap(reopened.page(at: 0)?.annotations.first { $0.type == "Square" })
        XCTAssertEqual(try XCTUnwrap(persisted.border?.lineWidth), 6, accuracy: 0.01)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        XCTAssertTrue(persisted.color.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        XCTAssertEqual(red, 0.86, accuracy: 0.02)
        XCTAssertEqual(green, 0.25, accuracy: 0.02)
        XCTAssertEqual(blue, 0.24, accuracy: 0.02)
        XCTAssertNil(persisted.interiorColor)
    }

    func testTextMarkupRemainsAnchoredToItsSourceText() throws {
        let url = workspace.appendingPathComponent("Anchored Markup.pdf")
        try PDFTestFixture.write(to: url, pages: ["Anchored highlight"])
        let document = try XCTUnwrap(PDFDocument(url: url))
        let page = try XCTUnwrap(document.page(at: 0))
        let highlight = PDFAnnotation(
            bounds: CGRect(x: 72, y: 650, width: 180, height: 28),
            forType: .highlight,
            withProperties: nil
        )
        page.addAnnotation(highlight)
        XCTAssertTrue(document.write(to: url))

        let session = DocumentSession(item: PDFTestFixture.item(for: url))
        let markup = try XCTUnwrap(session.annotations.first)
        let originalBounds = markup.annotation.bounds
        session.beginAnnotationEditing()
        session.selectAnnotation(markup.annotation, pageIndex: 0)

        XCTAssertFalse(session.selectedAnnotationCanMove)
        XCTAssertFalse(session.selectedAnnotationCanResize)
        session.moveSelectedAnnotation(horizontal: 12, vertical: 12)
        XCTAssertEqual(markup.annotation.bounds, originalBounds)
    }

    func testDrawnSignatureIsSavedPlacedResizedAndReopened() throws {
        let store = SignatureStore(directoryURL: workspace.appendingPathComponent("Signatures", isDirectory: true))
        let asset = SignatureAsset(
            kind: .signature,
            strokes: [SignatureStroke(points: [
                SignaturePoint(x: 0.05, y: 0.70),
                SignaturePoint(x: 0.35, y: 0.25),
                SignaturePoint(x: 0.62, y: 0.72),
                SignaturePoint(x: 0.95, y: 0.35)
            ])],
            typedText: nil
        )
        let url = workspace.appendingPathComponent("Signed Drawing.pdf")
        try PDFTestFixture.write(to: url, pages: ["Sign here"])
        let session = DocumentSession(item: PDFTestFixture.item(for: url), signatureStore: store)

        session.saveSignatureAsset(asset)
        XCTAssertEqual(session.savedSignature, asset)
        session.beginSignaturePlacement(asset)
        session.placeAnnotationAtCurrentPageCenter()

        let signature = try XCTUnwrap(session.annotations.first(where: { $0.title == "Signature" }))
        XCTAssertEqual(signature.annotation.type, "Ink")
        XCTAssertEqual(signature.annotation.paths?.count, 1)
        let originalPathBounds = try XCTUnwrap(signature.annotation.paths?.first?.bounds)

        session.beginAnnotationEditing()
        session.selectAnnotation(signature.annotation, pageIndex: 0)
        session.resizeSelectedAnnotation(by: 10)
        let resizedPathBounds = try XCTUnwrap(signature.annotation.paths?.first?.bounds)
        XCTAssertGreaterThan(resizedPathBounds.width, originalPathBounds.width)
        session.undoAnnotationAction()
        let undonePathBounds = try XCTUnwrap(signature.annotation.paths?.first?.bounds)
        XCTAssertEqual(undonePathBounds.width, originalPathBounds.width, accuracy: 0.01)

        let reopened = try XCTUnwrap(PDFDocument(url: url))
        let persisted = try XCTUnwrap(reopened.page(at: 0)?.annotations.first { $0.userName == "Folik Signature" })
        XCTAssertEqual(persisted.type, "Ink")
        XCTAssertEqual(persisted.paths?.count, 1)

        let restoredSession = DocumentSession(item: PDFTestFixture.item(for: url), signatureStore: store)
        XCTAssertEqual(restoredSession.savedSignature, asset)
#if !targetEnvironment(simulator)
        let attributes = try FileManager.default.attributesOfItem(atPath: store.fileURL(for: .signature).path)
        XCTAssertEqual(attributes[.protectionKey] as? FileProtectionType, .completeUnlessOpen)
#else
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.fileURL(for: .signature).path))
#endif
    }

    func testDrawnSignaturesRenderInsideTappedBoundsAfterReopening() throws {
        for kind in [SignatureKind.signature, .initials] {
            for useSample in [false, true] {
                let url = workspace.appendingPathComponent("Tapped-\(kind).pdf")
                let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
                if useSample {
                    try SampleForm.data().write(to: url)
                } else {
                    try renderer.writePDF(to: url) { $0.beginPage() }
                }
                let originalPage = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0))
                let session = DocumentSession(item: PDFTestFixture.item(for: url))
                let asset = SignatureAsset(kind: kind, strokes: [SignatureStroke(points: [
                    SignaturePoint(x: 0.1, y: 0.8), SignaturePoint(x: 0.5, y: 0.2),
                    SignaturePoint(x: 0.9, y: 0.8)
                ])], typedText: nil)
                // Deliberately off center: a duplicated page offset must not pass unnoticed.
                let tap = CGPoint(x: 360, y: 240)
                session.beginSignaturePlacement(asset)
                session.placeAnnotation(pageIndex: 0, point: tap)
                let placed = try XCTUnwrap(session.annotations.first { $0.annotation.type == "Ink" })
                session.beginAnnotationEditing()
                session.selectAnnotation(placed.annotation, pageIndex: 0)
                for stage in 0..<5 {
                    switch stage {
                    case 1: session.moveSelectedAnnotation(horizontal: -80, vertical: 100)
                    case 2: session.resizeSelectedAnnotation(by: 12)
                    case 3: session.undoAnnotationAction()
                    case 4: session.redoAnnotationAction()
                    default: break
                    }
                    let expectedCenter = stage == 0 ? tap : CGPoint(x: tap.x - 80, y: tap.y + 100)
                    let page = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0))
                    let annotation = try XCTUnwrap(page.annotations.first { $0.type == "Ink" })
                    XCTAssertEqual(annotation.bounds.midX, expectedCenter.x, accuracy: 0.01)
                    XCTAssertEqual(annotation.bounds.midY, expectedCenter.y, accuracy: 0.01)
                    let pathBounds = try XCTUnwrap(annotation.paths?.first?.bounds)
                    XCTAssertTrue(CGRect(origin: .zero, size: annotation.bounds.size).contains(pathBounds))

                    func bitmap() throws -> CGContext {
                        try XCTUnwrap(CGContext(data: nil, width: 612, height: 792, bitsPerComponent: 8,
                            bytesPerRow: 612 * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                    }
                    let rendered = try bitmap()
                    rendered.setFillColor(UIColor.white.cgColor)
                    rendered.fill(CGRect(x: 0, y: 0, width: 612, height: 792))
                    page.draw(with: .mediaBox, to: rendered)
                    let baseline = try bitmap()
                    baseline.setFillColor(UIColor.white.cgColor)
                    baseline.fill(CGRect(x: 0, y: 0, width: 612, height: 792))
                    originalPage.draw(with: .mediaBox, to: baseline)
                    let originalPixels = try XCTUnwrap(baseline.data).assumingMemoryBound(to: UInt8.self)
                    let expected = try bitmap()
                    expected.setFillColor(UIColor.white.cgColor)
                    expected.fill(annotation.bounds.insetBy(dx: -3, dy: -3))
                    let pixels = try XCTUnwrap(rendered.data).assumingMemoryBound(to: UInt8.self)
                    let mask = try XCTUnwrap(expected.data).assumingMemoryBound(to: UInt8.self)
                    var inkPixels = 0
                    var misplacedPixels = 0
                    for offset in stride(from: 0, to: 612 * 792 * 4, by: 4) where pixels[offset] < 128 && originalPixels[offset] >= 128 {
                        inkPixels += 1
                        if mask[offset + 3] == 0 { misplacedPixels += 1 }
                    }
                    XCTAssertGreaterThan(inkPixels, 20, "The saved signature must be visible")
                    XCTAssertEqual(misplacedPixels, 0, "All visible strokes must stay inside the tapped signature bounds")
                }
            }
        }
    }

    func testTypedInitialsAreSavedAsEditableFreeText() throws {
        let store = SignatureStore(directoryURL: workspace.appendingPathComponent("Initials", isDirectory: true))
        let asset = SignatureAsset(kind: .initials, strokes: [], typedText: "JS")
        let url = workspace.appendingPathComponent("Signed Initials.pdf")
        try PDFTestFixture.write(to: url, pages: ["Initial here"])
        let session = DocumentSession(item: PDFTestFixture.item(for: url), signatureStore: store)

        session.saveSignatureAsset(asset)
        session.beginSignaturePlacement(asset)
        session.placeAnnotation(pageIndex: 0, point: CGPoint(x: 420, y: 180))

        let initials = try XCTUnwrap(session.annotations.first(where: { $0.title == "Initials" }))
        XCTAssertEqual(initials.annotation.type, "FreeText")
        XCTAssertEqual(initials.annotation.contents, "JS")
        let reopened = try XCTUnwrap(PDFDocument(url: url))
        let persisted = try XCTUnwrap(reopened.page(at: 0)?.annotations.first { $0.userName == "Folik Initials" })
        XCTAssertEqual(persisted.contents, "JS")
    }

    func testLegacySignatureMigratesToProtectedFileStorage() throws {
        let defaultsName = "FolikTests.Migration.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let asset = SignatureAsset(kind: .signature, strokes: [], typedText: "Joseph Spears")
        let legacyKey = "com.x3nllc.Folik.saved-signature-v1"
        defaults.set(try JSONEncoder().encode(asset), forKey: legacyKey)
        let store = SignatureStore(
            directoryURL: workspace.appendingPathComponent("Migrated Signatures", isDirectory: true),
            legacyDefaults: defaults
        )

        XCTAssertEqual(store.load(.signature), asset)
        XCTAssertNil(defaults.data(forKey: legacyKey))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.fileURL(for: .signature).path))
    }

    func testUnchangedFieldNotificationsDoNotShowUnsavedChanges() throws {
        let source = workspace.appendingPathComponent("Saved Form.pdf")
        try PDFTestFixture.writeCompatibilityForm(to: source)
        let session = DocumentSession(item: PDFTestFixture.item(for: source))
        session.noteFormEditing()
        XCTAssertFalse(session.isModified)
        let field = try XCTUnwrap(session.formFields.first(where: { $0.title == "Full name" }))
        field.annotation.widgetStringValue = "Saved value"
        session.noteFormEditing()
        XCTAssertTrue(session.isModified)
        XCTAssertTrue(session.persistChanges())
        session.noteFormEditing()
        XCTAssertFalse(session.isModified)
        XCTAssertEqual(session.saveStatus, "Saved on this device")
    }

    func testLargeDocumentAnnotationBurstBenchmark() throws {
        let source = workspace.appendingPathComponent("Annotation Benchmark.pdf")
        try PDFTestFixture.write(to: source, pages: (1...150).map { "Page \($0) " + String(repeating: "Representative document text. ", count: 30) })
        let session = DocumentSession(item: PDFTestFixture.item(for: source), annotationSaveDelay: .milliseconds(250))
        let start = CFAbsoluteTimeGetCurrent()
        for index in 0..<30 {
            session.addInkAnnotation(pageIndex: index % 3, points: [CGPoint(x: 20, y: 30 + index), CGPoint(x: 100, y: 50 + index)])
        }
        XCTAssertEqual(session.successfulSaveCount, 0)
        XCTAssertTrue(session.persistChanges())
        XCTAssertEqual(session.successfulSaveCount, 1)
        let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000
        print("FOLIK_BENCHMARK annotation_burst_ms=\(elapsed)")
        let reopened = try XCTUnwrap(PDFDocument(url: source))
        XCTAssertEqual((0..<3).reduce(0) { $0 + (reopened.page(at: $1)?.annotations.count ?? 0) }, 30)
    }

    func testSharingCommitsActiveFieldBeforeCreatingCopy() async throws {
        let source = workspace.appendingPathComponent("Active Field.pdf")
        try PDFTestFixture.writeCompatibilityForm(to: source)
        let session = DocumentSession(item: PDFTestFixture.item(for: source))
        let field = try XCTUnwrap(session.formFields.first(where: { $0.title == "Full name" }))
        var committed = false
        session.commitPendingEdits = {
            field.annotation.widgetStringValue = "Latest unsaved value"
            committed = true
        }
        let exported = try await session.prepareShare(mode: .editable)
        defer { try? FileManager.default.removeItem(at: exported) }
        XCTAssertTrue(committed)
        XCTAssertNotEqual(exported, source)
        let reopened = try XCTUnwrap(PDFDocument(url: exported))
        XCTAssertEqual(reopened.page(at: 0)?.annotations.first(where: { $0.fieldName == "Full name" })?.widgetStringValue, "Latest unsaved value")
        XCTAssertFalse(session.isModified)
        XCTAssertFalse(session.isSaving)
        XCTAssertEqual(session.saveStatus, "Saved on this device")
    }

    func testFailedSaveStopsSharingAndCanBeRetried() async throws {
        let folder = workspace.appendingPathComponent("Recoverable", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = folder.appendingPathComponent("Form.pdf")
        try PDFTestFixture.writeCompatibilityForm(to: source)
        let session = DocumentSession(item: PDFTestFixture.item(for: source))
        let field = try XCTUnwrap(session.formFields.first(where: { $0.title == "Full name" }))
        field.annotation.widgetStringValue = "Keep this change"
        session.noteFormEditing()
        try FileManager.default.removeItem(at: folder)
        do {
            _ = try await session.prepareShare(mode: .editable)
            XCTFail("Sharing must stop when the document cannot be saved")
        } catch { }
        XCTAssertTrue(session.saveFailed)
        XCTAssertTrue(session.isModified)
        XCTAssertFalse(session.isSaving)
        XCTAssertEqual(field.annotation.widgetStringValue, "Keep this change")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let exported = try await session.prepareShare(mode: .editable)
        defer { try? FileManager.default.removeItem(at: exported) }
        XCTAssertFalse(session.saveFailed)
        XCTAssertFalse(session.isModified)
        let reopened = try XCTUnwrap(PDFDocument(url: exported))
        XCTAssertEqual(reopened.page(at: 0)?.annotations.first(where: { $0.fieldName == "Full name" })?.widgetStringValue, "Keep this change")
    }

    func testEditableAndFlattenedExportsPreserveOriginal() throws {
        let source = workspace.appendingPathComponent("Completed Application.pdf")
        try PDFTestFixture.writeCompatibilityForm(to: source)
        let sourceSession = DocumentSession(item: PDFTestFixture.item(for: source))
        let name = try XCTUnwrap(sourceSession.formFields.first(where: { $0.title == "Full name" }))
        name.annotation.widgetStringValue = "Joseph Spears"
        sourceSession.noteFormEditing()
        sourceSession.beginAnnotationPlacement(.rectangle)
        sourceSession.placeAnnotationAtCurrentPageCenter()
        sourceSession.persistChanges()

        let sourceBefore = try XCTUnwrap(PDFDocument(url: source))
        let sourceAnnotationCount = (0..<sourceBefore.pageCount).reduce(0) {
            $0 + (sourceBefore.page(at: $1)?.annotations.count ?? 0)
        }
        let editableURL = try DocumentExporter.export(sourceURL: source, mode: .editable)
        let flattenedURL = try DocumentExporter.export(sourceURL: source, mode: .flattened)

        XCTAssertNotEqual(editableURL, source)
        XCTAssertNotEqual(flattenedURL, source)
        let editable = try XCTUnwrap(PDFDocument(url: editableURL))
        XCTAssertEqual(editable.pageCount, sourceBefore.pageCount)
        XCTAssertGreaterThan(editable.page(at: 0)?.annotations.count ?? 0, 0)
        XCTAssertEqual(
            editable.page(at: 0)?.annotations.first(where: { $0.fieldName == "Full name" })?.widgetStringValue,
            "Joseph Spears"
        )

        let flattened = try XCTUnwrap(PDFDocument(url: flattenedURL))
        XCTAssertEqual(flattened.pageCount, sourceBefore.pageCount)
        XCTAssertEqual(
            (0..<flattened.pageCount).reduce(0) { $0 + (flattened.page(at: $1)?.annotations.count ?? 0) },
            0
        )
        let sourceAfter = try XCTUnwrap(PDFDocument(url: source))
        XCTAssertEqual(
            (0..<sourceAfter.pageCount).reduce(0) { $0 + (sourceAfter.page(at: $1)?.annotations.count ?? 0) },
            sourceAnnotationCount
        )
    }

    func testOfficialIRSW9TextCheckboxSaveReopenAndFlatten() throws {
        let fixtureURL = try XCTUnwrap(
            Bundle(for: Self.self).url(
                forResource: "IRS-Form-W-9-2024",
                withExtension: "pdf",
                subdirectory: "Fixtures"
            ) ?? Bundle(for: Self.self).url(forResource: "IRS-Form-W-9-2024", withExtension: "pdf")
        )
        let workingURL = workspace.appendingPathComponent("Real W-9.pdf")
        try FileManager.default.copyItem(at: fixtureURL, to: workingURL)
        let session = DocumentSession(item: PDFTestFixture.item(for: workingURL))

        XCTAssertEqual(session.pageCount, 6)
        XCTAssertEqual(session.fillableFormFieldCount, 23)
        XCTAssertTrue(session.canFillForms)
        XCTAssertEqual(
            session.formCompatibilityNotice,
            "This PDF also contains XFA content. Only its standard fields are editable."
        )
        let textField = try XCTUnwrap(session.formFields.first(where: { $0.kind == .text }))
        XCTAssertFalse(textField.title.hasPrefix("topmostSubform"))
        let textFieldName = try XCTUnwrap(textField.annotation.fieldName)
        textField.annotation.widgetStringValue = "Folik Real PDF Test"
        let checkbox = try XCTUnwrap(session.formFields.first(where: { $0.kind == .checkbox }))
        let checkboxName = try XCTUnwrap(checkbox.annotation.fieldName)
        checkbox.annotation.buttonWidgetState = .onState
        session.noteFormEditing()
        session.persistChanges()

        let reopened = try XCTUnwrap(PDFDocument(url: workingURL))
        let widgets = (0..<reopened.pageCount).flatMap { reopened.page(at: $0)?.annotations ?? [] }
        XCTAssertEqual(widgets.first(where: { $0.fieldName == textFieldName })?.widgetStringValue, "Folik Real PDF Test")
        XCTAssertEqual(widgets.first(where: { $0.fieldName == checkboxName })?.buttonWidgetState, .onState)

        let flattenedURL = try DocumentExporter.export(sourceURL: workingURL, mode: .flattened)
        let flattened = try XCTUnwrap(PDFDocument(url: flattenedURL))
        XCTAssertEqual(
            (0..<flattened.pageCount).reduce(0) { $0 + (flattened.page(at: $1)?.annotations.count ?? 0) },
            0
        )
    }

    func testPageOrganizerCreatesReorderedRotatedDuplicateCopyWithoutChangingOriginal() throws {
        let source = workspace.appendingPathComponent("Source Pages.pdf")
        try PDFTestFixture.write(to: source, pages: ["One", "Two", "Three"])
        let draft = PageOrganizerDraft(sourceURL: source)

        draft.rotate(indices: [0], by: 90)
        draft.duplicate(indices: [1])
        draft.move(from: IndexSet(integer: 3), to: 1)
        draft.delete(indices: [2])
        XCTAssertEqual(draft.pageCount, 3)
        draft.undo()
        XCTAssertEqual(draft.pageCount, 4)

        let organizedURL = try draft.saveOrganizedCopy()
        XCTAssertNotEqual(organizedURL, source)
        let original = try XCTUnwrap(PDFDocument(url: source))
        XCTAssertEqual(original.pageCount, 3)
        XCTAssertEqual((0..<3).compactMap { original.page(at: $0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) }, ["One", "Two", "Three"])
        XCTAssertEqual(original.page(at: 0)?.rotation, 0)

        let organized = try XCTUnwrap(PDFDocument(url: organizedURL))
        XCTAssertEqual(organized.pageCount, 4)
        XCTAssertEqual(
            (0..<4).compactMap { organized.page(at: $0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) },
            ["One", "Three", "Two", "Two"]
        )
        XCTAssertEqual(organized.page(at: 0)?.rotation, 90)
    }

    func testPageOrganizerExtractsSelectionAndNeverDeletesEveryPage() throws {
        let source = workspace.appendingPathComponent("Extract Source.pdf")
        try PDFTestFixture.write(to: source, pages: ["Alpha", "Beta", "Gamma"])
        let draft = PageOrganizerDraft(sourceURL: source)

        draft.delete(indices: [0, 1, 2])
        XCTAssertEqual(draft.pageCount, 3)
        let extractedURL = try draft.extract(indices: [0, 2])
        let extracted = try XCTUnwrap(PDFDocument(url: extractedURL))
        XCTAssertEqual(extracted.pageCount, 2)
        XCTAssertEqual(
            (0..<2).compactMap { extracted.page(at: $0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) },
            ["Alpha", "Gamma"]
        )
    }

    func testPageOrganizerPreservesFormWidgetsInSavedCopy() throws {
        let source = workspace.appendingPathComponent("Organized Form.pdf")
        try PDFTestFixture.writeCompatibilityForm(to: source)
        let draft = PageOrganizerDraft(sourceURL: source)
        draft.move(from: IndexSet(integer: 1), to: 0)
        let organizedURL = try draft.saveOrganizedCopy()

        let organized = try XCTUnwrap(PDFDocument(url: organizedURL))
        let widgets = (0..<organized.pageCount).flatMap { organized.page(at: $0)?.annotations.filter { $0.type == "Widget" } ?? [] }
        XCTAssertEqual(widgets.count, 7)
        XCTAssertTrue(PDFTestFixture.hasCanonicalFormFieldTree(organized))
    }

    func testPageOrganizerInsertsBlankPageAndUndoes() throws {
        let source = workspace.appendingPathComponent("Blank Source.pdf")
        try PDFTestFixture.write(to: source, pages: ["First", "Second"])
        let draft = PageOrganizerDraft(sourceURL: source)

        draft.insertBlankPage(after: 0)
        XCTAssertEqual(draft.pageCount, 3)
        XCTAssertTrue(draft.page(at: 1)?.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        XCTAssertTrue(draft.canUndo)

        draft.undo()
        XCTAssertEqual(draft.pageCount, 2)
        XCTAssertEqual(draft.page(at: 1)?.string?.trimmingCharacters(in: .whitespacesAndNewlines), "Second")
    }

    func testPageOrganizerTracksUnsavedChangesAcrossUndoAndSave() throws {
        let source = workspace.appendingPathComponent("Draft State.pdf")
        try PDFTestFixture.write(to: source, pages: ["First", "Second"])
        let draft = PageOrganizerDraft(sourceURL: source)

        XCTAssertFalse(draft.hasUnsavedChanges)
        draft.rotate(indices: [0], by: 90)
        XCTAssertTrue(draft.hasUnsavedChanges)
        draft.undo()
        XCTAssertFalse(draft.hasUnsavedChanges)

        draft.duplicate(indices: [0])
        XCTAssertTrue(draft.hasUnsavedChanges)
        _ = try draft.saveOrganizedCopy()
        XCTAssertFalse(draft.hasUnsavedChanges)
        draft.rotate(indices: [0], by: 90)
        XCTAssertTrue(draft.hasUnsavedChanges)
        draft.undo()
        XCTAssertFalse(draft.hasUnsavedChanges)
    }

    func testPageOrganizerAppendsPagesFromAnotherPDF() throws {
        let source = workspace.appendingPathComponent("Merge Source.pdf")
        let imported = workspace.appendingPathComponent("Imported Pages.pdf")
        try PDFTestFixture.write(to: source, pages: ["Source"])
        try PDFTestFixture.write(to: imported, pages: ["Imported One", "Imported Two"])
        let draft = PageOrganizerDraft(sourceURL: source)

        draft.appendPages(from: imported)

        XCTAssertEqual(draft.pageCount, 3)
        XCTAssertEqual(
            (0..<3).compactMap { draft.page(at: $0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) },
            ["Source", "Imported One", "Imported Two"]
        )
        XCTAssertEqual(PDFDocument(url: imported)?.pageCount, 2)
    }
}

private enum PDFTestFixture {
    static func write(to url: URL, pages: [String]) throws {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        try renderer.writePDF(to: url) { context in
            for text in pages {
                context.beginPage()
                text.draw(
                    at: CGPoint(x: 72, y: 96),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 24)]
                )
            }
        }
    }

    static func writeForm(to url: URL) throws {
        try write(to: url, pages: ["Folik Form Fixture"])
        let document = try XCTUnwrap(PDFDocument(url: url))
        let page = try XCTUnwrap(document.page(at: 0))
        let field = PDFAnnotation(
            bounds: CGRect(x: 72, y: 590, width: 320, height: 40),
            forType: .widget,
            withProperties: nil
        )
        field.widgetFieldType = .text
        field.fieldName = "Full name"
        field.widgetStringValue = ""
        field.font = UIFont.systemFont(ofSize: 16)
        field.backgroundColor = .white
        field.color = .systemBlue
        let border = PDFBorder()
        border.lineWidth = 1.5
        field.border = border
        page.addAnnotation(field)
        guard document.write(to: url) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    static func writeCompatibilityForm(to url: URL) throws {
        try write(to: url, pages: ["Folik AcroForm Compatibility", "Signature and choice fields"])
        let document = try XCTUnwrap(PDFDocument(url: url))
        let firstPage = try XCTUnwrap(document.page(at: 0))
        let secondPage = try XCTUnwrap(document.page(at: 1))

        let fullName = textField(name: "Full name", bounds: CGRect(x: 72, y: 620, width: 300, height: 36))
        fullName.setValue(NSNumber(value: 1 << 1), forAnnotationKey: .widgetFieldFlags)
        firstPage.addAnnotation(fullName)
        let comments = textField(name: "Comments", bounds: CGRect(x: 72, y: 500, width: 360, height: 92))
        comments.isMultiline = true
        firstPage.addAnnotation(comments)

        let checkbox = widget(name: "Subscribe", type: .button, bounds: CGRect(x: 72, y: 450, width: 28, height: 28))
        checkbox.widgetControlType = .checkBoxControl
        checkbox.buttonWidgetStateString = "Yes"
        checkbox.buttonWidgetState = .offState
        firstPage.addAnnotation(checkbox)

        let email = widget(name: "Contact preference", type: .button, bounds: CGRect(x: 72, y: 400, width: 28, height: 28))
        email.widgetControlType = .radioButtonControl
        email.setValue(NSNumber(value: (1 << 15) | (1 << 1)), forAnnotationKey: .widgetFieldFlags)
        email.buttonWidgetStateString = "Email"
        email.buttonWidgetState = .offState
        firstPage.addAnnotation(email)
        let phone = widget(name: "Contact preference", type: .button, bounds: CGRect(x: 160, y: 400, width: 28, height: 28))
        phone.widgetControlType = .radioButtonControl
        phone.setValue(NSNumber(value: (1 << 15) | (1 << 1)), forAnnotationKey: .widgetFieldFlags)
        phone.buttonWidgetStateString = "Phone"
        phone.buttonWidgetState = .offState
        firstPage.addAnnotation(phone)

        let choice = widget(name: "Favorite color", type: .choice, bounds: CGRect(x: 72, y: 620, width: 240, height: 36))
        choice.choices = ["Red", "Blue", "Green"]
        choice.values = ["red", "blue", "green"]
        choice.widgetStringValue = "Red"
        secondPage.addAnnotation(choice)

        let signature = widget(name: "Approval", type: .signature, bounds: CGRect(x: 72, y: 520, width: 300, height: 70))
        secondPage.addAnnotation(signature)

        guard document.write(to: url) else { throw CocoaError(.fileWriteUnknown) }
    }

    static func hasCanonicalFormFieldTree(_ document: PDFDocument) -> Bool {
        guard let documentRef = document.documentRef, let catalog = documentRef.catalog else {
            return false
        }
        var acroForm: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(catalog, "AcroForm", &acroForm), let acroForm else {
            return false
        }
        var fields: CGPDFArrayRef?
        return CGPDFDictionaryGetArray(acroForm, "Fields", &fields) && fields.map(CGPDFArrayGetCount) ?? 0 > 0
    }

    static func writeXFAForm(to url: URL) throws {
        let xfa = "<xdp:xdp xmlns:xdp=\"http://ns.adobe.com/xdp/\"><template/></xdp:xdp>"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R /AcroForm 4 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] >>",
            "<< /Fields [] /XFA 5 0 R >>",
            "<< /Length \(xfa.utf8.count) >>\nstream\n\(xfa)\nendstream"
        ]
        var pdf = "%PDF-1.7\n"
        var offsets = [0]
        for (index, object) in objects.enumerated() {
            offsets.append(pdf.utf8.count)
            pdf += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let xrefOffset = pdf.utf8.count
        pdf += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets.dropFirst() {
            pdf += String(format: "%010d 00000 n \n", offset)
        }
        pdf += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xrefOffset)\n%%EOF\n"
        try Data(pdf.utf8).write(to: url)
    }

    private static func textField(name: String, bounds: CGRect) -> PDFAnnotation {
        let field = widget(name: name, type: .text, bounds: bounds)
        field.widgetStringValue = ""
        field.font = UIFont.systemFont(ofSize: 16)
        return field
    }

    private static func widget(
        name: String,
        type: PDFAnnotationWidgetSubtype,
        bounds: CGRect
    ) -> PDFAnnotation {
        let field = PDFAnnotation(bounds: bounds, forType: .widget, withProperties: nil)
        field.widgetFieldType = type
        field.fieldName = name
        field.backgroundColor = .white
        field.color = .systemBlue
        let border = PDFBorder()
        border.lineWidth = 1.5
        field.border = border
        return field
    }

    static func item(for url: URL) -> LibraryDocument {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return LibraryDocument(
            url: url,
            pageCount: PDFDocument(url: url)?.pageCount ?? 0,
            fileSize: Int64(values?.fileSize ?? 0),
            modifiedAt: values?.contentModificationDate ?? .distantPast
        )
    }
}
