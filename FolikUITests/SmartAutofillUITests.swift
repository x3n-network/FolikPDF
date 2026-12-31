import XCTest

final class SmartAutofillUITests: XCTestCase {
    @MainActor func testReviewBeforeApplyingProfile() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture", "--open-first-document", "--open-forms-panel", "--review-fields"]
        app.launch()
        XCTAssertTrue(app.buttons["fill.review"].waitForExistence(timeout: 10))
        app.buttons["fill.review"].tap()
        XCTAssertTrue(app.buttons["review.autofill"].waitForExistence(timeout: 4))
        app.buttons["review.autofill"].tap()
        app.buttons["autofill.profiles"].tap()
        app.buttons["info.add"].tap()
        let email = app.textFields["info.Email"]
        email.tap(); email.typeText("ada@example.org")
        app.buttons["info.save"].tap()
        let suggestion = app.textFields["autofill.answer.Email"]
        XCTAssertTrue(suggestion.waitForExistence(timeout: 4))
        XCTAssertEqual(suggestion.value as? String, "ada@example.org")
        let snapshot = XCTAttachment(screenshot: app.screenshot())
        snapshot.name = "Smart Autofill review"
        snapshot.lifetime = .keepAlways
        add(snapshot)
        let toggle = app.switches["autofill.include.Email"]
        let control = toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.91, dy: 0.5))
        control.tap()
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertFalse(app.buttons["autofill.apply"].isEnabled)
        control.tap()
        XCTAssertEqual(toggle.value as? String, "1")
        suggestion.tap(); suggestion.typeText(".test")
        app.buttons["autofill.apply"].tap()
        let result = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'review.row.' AND label CONTAINS 'ada@example.org.test'"))
        XCTAssertTrue(result.firstMatch.waitForExistence(timeout: 5))
    }
}
