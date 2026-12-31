import XCTest

final class ContinueWorkingUITests: XCTestCase {
    @MainActor
    func testResumeOpenedPDF() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture", "--ui-test-library-pair"]
        app.launch()
        let row = app.buttons["library.document.Folik UI Test.pdf"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let back = app.navigationBars.buttons["Library"]
        XCTAssertTrue(back.waitForExistence(timeout: 8))
        back.tap()
        let resume = app.buttons["library.resume"]
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        XCTAssertTrue(resume.label.contains("Unfinished form"))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Continue Working"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["library.document.Second.pdf"].tap()
        XCTAssertTrue(back.waitForExistence(timeout: 8))
        back.tap()
        let recent = app.buttons["library.recent.Folik UI Test.pdf"]
        XCTAssertTrue(recent.waitForExistence(timeout: 5))
        XCTAssertTrue(resume.label.contains("Second"))
        recent.tap()
        XCTAssertTrue(back.waitForExistence(timeout: 8))
    }

    @MainActor
    func testPinAndLaunchTemplates() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture", "--ui-test-library-pair"]
        app.launch()
        let edit = app.buttons["library.quick.edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        edit.tap()
        let pin = app.buttons["library.pin.templates"]
        XCTAssertTrue(pin.waitForExistence(timeout: 5))
        if pin.isSelected { pin.tap() }
        pin.tap()
        app.buttons["library.quick.done"].tap()
        let quick = app.buttons["library.quick.templates"]
        XCTAssertTrue(quick.waitForExistence(timeout: 5))
        quick.tap()
        XCTAssertTrue(app.navigationBars["Form Templates"].waitForExistence(timeout: 5))
    }
}
