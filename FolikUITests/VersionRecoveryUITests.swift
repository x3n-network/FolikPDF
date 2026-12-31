import XCTest

final class VersionRecoveryUITests: XCTestCase {
    @MainActor
    func testRecoverFromLayoutMenu() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture", "--open-first-document", "--start-annotation-editing", "--add-editable-test-annotation"]
        app.launch()
        let layout = app.buttons["Page layout"]
        XCTAssertTrue(layout.waitForExistence(timeout: 10))
        layout.tap()
        app.buttons["Version History"].tap()
        let recover = app.buttons["versions.recover"].firstMatch
        XCTAssertTrue(recover.waitForExistence(timeout: 6))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "History"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertGreaterThanOrEqual(recover.frame.height, 44)
        XCTAssertGreaterThanOrEqual(app.buttons["Compare with Current"].firstMatch.frame.height, 44)
        recover.tap()
        XCTAssertTrue(app.alerts["Copy Saved"].waitForExistence(timeout: 5))
    }
}
