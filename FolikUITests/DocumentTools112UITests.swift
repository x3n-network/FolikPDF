import XCTest

final class DocumentTools112UITests: XCTestCase {
    @MainActor func testLibraryShareOptions() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture"]
        app.launch()
        let menu = app.buttons["Document actions"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.tap()
        XCTAssertTrue(app.buttons["Share a copy"].exists)
        app.buttons["Share Options"].tap()
        XCTAssertTrue(app.textFields["share.copyName"].waitForExistence(timeout: 10))
    }
}
