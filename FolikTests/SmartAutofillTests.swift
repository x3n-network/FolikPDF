import PDFKit
import XCTest
@testable import Folik

@MainActor final class SmartAutofillTests: XCTestCase {
    private let answers = ["Name": "Ada", "Email": "ada@example.org", "Saved text": "Manual"]

    func testMigrationSelectionDeletionAndInvalidFile() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = InfoStore(file: root.appending(path: "answers.json"))
        try JSONEncoder().encode(answers).write(to: store.file)
        var book = try store.load()
        XCTAssertEqual(book.current.answers, answers)
        XCTAssertEqual(try store.load(), book)
        book.add()
        XCTAssertTrue(book.current.answers.isEmpty)
        book.current.name = "Work"
        book.current.answers["Name"] = "Grace"
        try store.save(book)
        var reopened = try store.load()
        XCTAssertEqual(reopened.current.name, "Work")
        XCTAssertEqual(reopened.current.answers, ["Name": "Grace"])
        reopened.deleteCurrent()
        try store.save(reopened)
        XCTAssertEqual(try store.load().current.answers, answers)
        let invalid = Data("{broken".utf8)
        try invalid.write(to: store.file)
        XCTAssertThrowsError(try store.load())
        XCTAssertEqual(try Data(contentsOf: store.file), invalid)
    }

    private func fixture() throws -> (DocumentSession, PDFPage) {
        let url = URL.temporaryDirectory.appending(path: "\(UUID()).pdf")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
            .writePDF(to: url) { $0.beginPage() }
        let session = DocumentSession(item: LibraryDocument(url: url, pageCount: 1, fileSize: 0, modifiedAt: .now))
        return (session, try XCTUnwrap(session.document?.page(at: 0)))
    }

    @discardableResult private func add(_ name: String, to page: PDFPage) -> PDFAnnotation {
        let box = PDFAnnotation(bounds: CGRect(x: 50, y: 700 - page.annotations.count * 50, width: 200, height: 30), forType: .widget, withProperties: nil)
        box.widgetFieldType = .text
        box.fieldName = name
        box.widgetStringValue = ""
        page.addAnnotation(box)
        return box
    }

    func testReviewIsInertThenAppliesOnlyEditedIncludedGroup() throws {
        let (session, page) = try fixture()
        let name = add("Full name", to: page)
        let duplicate = add("Full name", to: page)
        let email = add("Email", to: page)
        add("Saved text", to: page)
        add("Emergency contact name", to: page)
        var rows = session.smartSuggestions(answers)
        XCTAssertEqual(rows.count, 2)
        rows[try XCTUnwrap(rows.firstIndex { $0.title == "Email" })].included = false
        rows[try XCTUnwrap(rows.firstIndex { $0.title == "Full name" })].answer = "Grace"
        XCTAssertEqual(name.widgetStringValue, "")
        XCTAssertFalse(session.isModified)
        XCTAssertEqual(session.applySmartAnswers(rows), 1)
        XCTAssertEqual(name.widgetStringValue, "Grace")
        XCTAssertEqual(duplicate.widgetStringValue, "Grace")
        XCTAssertEqual(email.widgetStringValue, "")
        XCTAssertEqual(answers["Name"], "Ada")
    }

    func testLiveWholeGroupSafetyAndMembership() throws {
        let (session, page) = try fixture()
        let first = add("Email", to: page)
        let second = add("Email", to: page)
        let rows = session.smartSuggestions(answers)
        XCTAssertEqual(rows.count, 1)
        second.widgetStringValue = "Existing"
        XCTAssertTrue(session.smartSuggestions(answers).isEmpty)
        XCTAssertEqual(session.applySmartAnswers(rows), 0)
        XCTAssertEqual(second.widgetStringValue, "Existing")
        second.widgetStringValue = ""
        second.setValue(NSNumber(value: 1 << 13), forAnnotationKey: .widgetFieldFlags)
        XCTAssertTrue(second.isPasswordField)
        XCTAssertTrue(session.smartSuggestions(answers).isEmpty)
        XCTAssertEqual(session.applySmartAnswers(rows), 0)
        second.setValue(NSNumber(value: 0), forAnnotationKey: .widgetFieldFlags)
        second.isReadOnly = true
        XCTAssertEqual(session.applySmartAnswers(rows), 0)
        second.isReadOnly = false
        second.maximumLength = 2
        XCTAssertEqual(session.applySmartAnswers(rows), 0)
        second.maximumLength = 0
        second.widgetFieldType = .choice
        XCTAssertEqual(session.applySmartAnswers(rows), 0)
        page.removeAnnotation(second)
        XCTAssertEqual(session.applySmartAnswers(rows), 0)
        XCTAssertEqual(first.widgetStringValue, "")
        XCTAssertFalse(session.isModified)
    }
}
