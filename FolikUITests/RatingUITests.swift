import XCTest

@MainActor final class RatingUITests: XCTestCase {
    func testFifthTaskReturnsToLibrary() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture", "--ui-test-rating-ready"]
        app.launch()
        app.buttons["Document actions"].firstMatch.tap()
        app.buttons["Tools"].tap()
        app.buttons["Compress PDF"].tap()
        XCTAssertTrue(app.staticTexts["pdfTool.source"].waitForExistence(timeout: 10))
        app.buttons["pdfTool.preview"].tap()
        app.buttons["office.save"].tap()
        XCTAssertTrue(app.navigationBars["Folik UI Test Compressed"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 2))
        app.navigationBars.buttons["Library"].tap()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 5))
        let later = app.buttons["Not Now"].firstMatch
        XCTAssertTrue(later.waitForExistence(timeout: 8))
    }

    func testSettingsLinks() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture"]
        app.launch()
        app.buttons["library.settings"].tap()
        let rows = app.descendants(matching: .any)
        let feedback = rows["settings.feedback"].firstMatch
        for _ in 0..<5 where !feedback.isHittable { app.swipeUp() }
        XCTAssertTrue(feedback.isHittable)
        let rate = rows["settings.rate"].firstMatch
        XCTAssertTrue(rate.isHittable)
        XCTAssertEqual(rate.label, "Rate FolikPDF")
    }
}
