import XCTest

final class BatchRenameUITests: XCTestCase {
    @MainActor
    func testSelectAllPreviewRenameAndUndo() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture", "--ui-test-library-pair"]
        app.launch()
        let original = app.buttons["library.document.Folik UI Test.pdf"]
        XCTAssertTrue(original.waitForExistence(timeout: 10))
        app.buttons["library.select"].tap()
        app.buttons["Select All"].tap()
        app.buttons["More"].tap()
        app.buttons["Rename PDFs"].tap()
        let name = app.textFields["batchRename.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        let apply = app.buttons["batchRename.apply"]
        XCTAssertFalse(apply.isEnabled)
        name.tap()
        name.typeText("Invoice")
        XCTAssertTrue(app.staticTexts["Invoice 001.pdf"].waitForExistence(timeout: 3))
        let start = app.textFields["batchRename.start"]
        // The accessibility layout stacks the trailing digits below the label.
        start.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.76)).tap()
        start.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + "009")
        XCTAssertEqual(start.value as? String, "009")
        XCTAssertTrue(app.staticTexts["Invoice 009.pdf"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Invoice 010.pdf"].exists)
        if app.keyboards.firstMatch.exists {
            let done = app.buttons["batchRename.done"]
            let keyboard = app.keyboards.firstMatch
            let initialHeight = keyboard.frame.height
            done.tap()
            // iPad can collapse the software keyboard to its accessory bar on the first touch.
            if keyboard.exists, keyboard.frame.height < initialHeight, done.isHittable {
                done.tap()
            }
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 4))
        }
        XCTAssertTrue(apply.isHittable)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Rename"
        capture.lifetime = .keepAlways
        add(capture)
        apply.tap()
        XCTAssertTrue(app.buttons["library.document.Invoice 009.pdf"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["library.document.Invoice 010.pdf"].exists)
        app.buttons["Undo"].tap()
        XCTAssertTrue(original.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["library.document.Second.pdf"].exists)
    }
}
