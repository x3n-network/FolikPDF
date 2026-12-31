import XCTest

@MainActor
final class QuickShareUITests: XCTestCase {
    func testCompressAndShareWithoutSaving() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture"]
        app.launch()
        app.buttons["Document actions"].tap()
        app.buttons["Tools"].tap()
        app.buttons["Compress PDF"].tap()
        XCTAssertTrue(app.staticTexts["pdfTool.source"].waitForExistence(timeout: 10))
        app.buttons["Target size, Manual quality"].tap()
        for label in ["100 KB", "250 KB", "500 KB"] { XCTAssertTrue(app.buttons[label].exists) }
        guard app.buttons["250 KB"].exists else { return }
        let choice = app.buttons["250 KB"]
        XCTAssertTrue(choice.wait(for: \.isHittable, toEqual: true, timeout: 5))
        choice.tap()
        XCTAssertTrue(app.buttons["Target size, 250 KB"].waitForExistence(timeout: 5))
        XCTAssertTrue(choice.waitForNonExistence(timeout: 5))
        app.buttons["pdfTool.preview"].tap()
        let share = app.buttons["compression.share"]
        XCTAssertTrue(share.waitForExistence(timeout: 10))
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Compression"
        capture.lifetime = .keepAlways
        add(capture)
        app.buttons["Original"].tap()
        XCTAssertFalse(share.isEnabled)
        app.buttons["Result"].tap()
        share.tap()
        let activity = app.otherElements["ActivityListView"]
        XCTAssertTrue(activity.waitForExistence(timeout: 10))
        if app.buttons["Close"].firstMatch.isHittable {
            app.buttons["Close"].firstMatch.tap()
        } else {
            activity.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.04))
                .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.99)))
        }
        XCTAssertTrue(activity.waitForNonExistence(timeout: 5))
        app.buttons["Back"].tap()
        app.navigationBars["Compress PDF"].buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["library.document.Folik UI Test.pdf"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["library.document.Folik UI Test Compressed.pdf"].exists)
    }

    func testReaderCurrentPage() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture", "--open-first-document"]
        app.launch()
        app.buttons["reader.nextPage"].tap()
        XCTAssertTrue(app.staticTexts["Page 2 of 2"].waitForExistence(timeout: 5))
        app.buttons["reader.export"].tap()
        let current = app.buttons["reader.share.currentPage"]
        if !current.isHittable { app.swipeUp() }
        XCTAssertTrue(current.waitForExistence(timeout: 3))
        guard current.exists else { return }
        current.tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 10))
    }
}
