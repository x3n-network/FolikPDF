import XCTest

@MainActor final class LibraryStorageUITests: XCTestCase {
    func testDocumentDetails() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture"]
        app.launch()
        let menu = app.buttons["Document actions"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.tap()
        app.buttons["Document Info"].tap()
        XCTAssertTrue(app.navigationBars["Document Info"].waitForExistence(timeout: 5))
        let size = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'File size'")).firstMatch
        XCTAssertTrue(size.waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Document Info"
        shot.lifetime = .keepAlways
        add(shot)
        let history = app.buttons["Version History"]
        for _ in 0..<5 where !history.isHittable { app.swipeUp() }
        XCTAssertTrue(history.isHittable)
        history.tap()
        XCTAssertTrue(app.navigationBars["Version History"].waitForExistence(timeout: 5))
    }

    func testSkipDuplicateAndInspectStorage() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture", "--ui-test-dropped-pdf"]
        app.launch()
        let skip = app.buttons["Skip Duplicate"]
        XCTAssertTrue(skip.waitForExistence(timeout: 10))
        skip.tap()
        XCTAssertTrue(app.buttons["library.document.Folik UI Test.pdf"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["library.document.Folik UI Test 2.pdf"].exists)
        app.buttons["library.actions"].tap()
        app.buttons["Library Storage"].tap()
        XCTAssertTrue(app.navigationBars["Library Storage"].waitForExistence(timeout: 5))
        let compress = app.buttons["storage.compress"].firstMatch
        XCTAssertTrue(compress.waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Library Storage"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertGreaterThanOrEqual(compress.frame.height, 44)
        XCTAssertTrue(app.frame.contains(compress.frame))
        compress.tap()
        XCTAssertTrue(app.navigationBars["Compress PDF"].waitForExistence(timeout: 6))
    }
}
