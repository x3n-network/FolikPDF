import XCTest

final class WordExportUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testLibraryDocumentExportsEditableWordAndOpensFilesSaver() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture"]
        app.launch()
        XCTAssertTrue(app.buttons["Document actions"].waitForExistence(timeout: 8))
        app.buttons["Document actions"].firstMatch.tap()
        app.buttons["Tools"].tap()
        app.buttons["Export to Word"].tap()
        XCTAssertTrue(app.navigationBars["Export to Word"].waitForExistence(timeout: 5))
        let convert = app.buttons["word.convert"]
        let enabled = NSPredicate(format: "enabled == true")
        expectation(for: enabled, evaluatedWith: convert)
        waitForExpectations(timeout: 10)
        convert.tap()
        let save = app.buttons["word.save"]
        if !save.isHittable { app.swipeUp() }
        XCTAssertTrue(save.waitForExistence(timeout: 15))
        if !save.isHittable { app.swipeUp() }
        XCTAssertTrue(app.staticTexts["word.excerpt"].exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Offline Word conversion review"
        attachment.lifetime = .keepAlways
        add(attachment)
        save.tap()
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 5))
        app.buttons["Save"].tap()
        if app.buttons["Replace"].waitForExistence(timeout: 2) { app.buttons["Replace"].tap() }
        XCTAssertTrue(app.staticTexts["word.saved"].waitForExistence(timeout: 8) || app.otherElements["word.saved"].waitForExistence(timeout: 2))
        app.navigationBars["Export to Word"].buttons["Done"].tap()
        XCTAssertTrue(app.buttons["library.document.Folik UI Test.pdf"].waitForExistence(timeout: 5))
    }

    func testToolsExposesOfflineWordConversionWithoutSelectingSource() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture"]
        app.launch()
        app.buttons["library.addDocument"].tap()
        let word = app.buttons["tools.word"]
        if !word.isHittable { app.swipeUp() }
        XCTAssertTrue(word.waitForExistence(timeout: 5))
        word.tap()
        XCTAssertTrue(app.buttons["word.choose"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["word.convert"].isEnabled)
    }

    func testLayoutModeDoesNotOfferPageImageConversionAndChangingModeInvalidatesResult() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture"]
        app.launch()
        app.buttons["Document actions"].firstMatch.tap()
        app.buttons["Tools"].tap()
        app.buttons["Export to Word"].tap()
        XCTAssertTrue(app.buttons["word.convert"].waitForExistence(timeout: 8))
        app.swipeUp()
        app.buttons["word.mode"].tap()
        XCTAssertFalse(app.buttons["Match appearance"].exists)
        app.buttons["Editable layout"].tap()
        app.buttons["word.convert"].tap()
        let save = app.buttons["word.save"]
        for _ in 0..<4 {
            if save.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(save.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["word.excerpt"].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Editable reconstructed layout review"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        for _ in 0..<4 {
            if app.buttons["word.mode"].isHittable { break }
            app.swipeDown()
        }
        app.buttons["word.mode"].tap()
        app.buttons["Plain text"].tap()
        XCTAssertFalse(app.buttons["word.save"].exists)
        XCTAssertFalse(app.otherElements["word.saved"].exists)
    }
}
