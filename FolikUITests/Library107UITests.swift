import XCTest

final class Library107UITests: XCTestCase {
    @MainActor
    func testLibraryMenuCanRefreshAnEmptyLibrary() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture", "--ui-test-empty-library"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 8))
        let menu = app.buttons["library.actions"]
        XCTAssertTrue(menu.waitForExistence(timeout: 4))
        menu.tap()
        let refresh = app.buttons["Refresh Library"]
        XCTAssertTrue(refresh.waitForExistence(timeout: 4))
        refresh.tap()
        XCTAssertTrue(app.staticTexts["Library refreshed"].waitForExistence(timeout: 4))
    }

    @MainActor
    func testBatchTaggingPreservesExistingFolderAndTags() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture", "--ui-test-library-pair"]
        app.launch()
        let original = app.buttons["library.document.Folik UI Test.pdf"]
        let second = app.buttons["library.document.Second.pdf"]
        XCTAssertTrue(original.waitForExistence(timeout: 8))
        XCTAssertTrue(second.waitForExistence(timeout: 4))
        // Use single-document editing to seed the first visible document with existing labels.
        let firstRow = original.frame.minY < second.frame.minY ? original : second
        let actions = app.buttons["Document actions"].firstMatch
        actions.tap()
        app.buttons["Organize"].tap()
        let folder = app.textFields["organization.folder"]
        XCTAssertTrue(folder.waitForExistence(timeout: 4))
        folder.tap()
        folder.typeText("Work")
        let tags = app.textFields["organization.tags"]
        tags.tap()
        tags.typeText("existing")
        app.buttons["organization.save"].tap()
        XCTAssertTrue(firstRow.label.contains("Folder: Work"))
        app.buttons["library.select"].tap()
        app.buttons["Select All"].tap()
        app.buttons["More"].tap()
        app.buttons["Organize"].tap()
        XCTAssertTrue(app.navigationBars["Organize 2 Documents"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["organization.save"].isEnabled)
        tags.tap()
        tags.typeText("batch")
        app.buttons["organization.save"].tap()
        let done = app.buttons["library.select"]
        if done.label == "Done" { done.tap() }
        XCTAssertTrue(firstRow.label.contains("Folder: Work"))
        XCTAssertTrue(firstRow.label.contains("existing"))
        XCTAssertTrue(original.label.contains("batch"))
        XCTAssertTrue(second.label.contains("batch"))
        let undo = app.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 2))
        undo.tap()
        XCTAssertFalse(original.label.contains("batch"))
        XCTAssertFalse(second.label.contains("batch"))
        XCTAssertTrue(firstRow.label.contains("Folder: Work"))
        XCTAssertTrue(firstRow.label.contains("existing"))
    }

    @MainActor
    func testSettingsExplainsWhenToImportOrRefreshInShortcuts() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture"]
        app.launch()
        let settings = app.buttons["library.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        let guide = app.buttons["settings.shortcutsGuide"]
        for _ in 0..<4 where !guide.isHittable { app.swipeUp() }
        XCTAssertTrue(guide.isHittable)
        guide.tap()
        XCTAssertTrue(app.navigationBars["Library Shortcuts"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Import PDFs"].exists)
        XCTAssertTrue(app.staticTexts["Refresh Library"].exists)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "after the last copy or delete")).firstMatch.exists)
    }
}
