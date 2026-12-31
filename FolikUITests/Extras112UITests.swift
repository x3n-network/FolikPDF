import XCTest

@MainActor final class Extras112UITests: XCTestCase {
    private func launch(_ args: String...) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture"] + args
        app.launch()
        return app
    }

    func testSelectionAndZIP() {
        let app = launch("--ui-test-library-pair")
        app.buttons["library.select"].tap()
        app.buttons["Select All"].tap()
        let summary = app.staticTexts["selection.size"]
        XCTAssertTrue(summary.waitForExistence(timeout: 4))
        XCTAssertTrue(summary.label.contains("2 PDFs"))
        XCTAssertTrue(summary.label.contains("KB"))
        app.buttons["More"].tap()
        app.buttons["Share as ZIP"].tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 12))
    }

    func testOpenExisting() {
        let app = launch("--ui-test-dropped-pdf")
        let open = app.buttons["Open Existing"]
        XCTAssertTrue(open.waitForExistence(timeout: 6))
        open.tap()
        XCTAssertTrue(app.buttons["reader.export"].waitForExistence(timeout: 8))
    }

    func testInfoAndRename() {
        let app = launch()
        app.buttons["Document actions"].firstMatch.tap()
        app.buttons["Document Info"].tap()
        let copy = app.buttons["Copy Document Info"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        copy.tap()
        XCTAssertTrue(app.buttons["Copied"].waitForExistence(timeout: 4))
        let history = app.buttons["Version History"]
        for _ in 0..<5 where !history.isHittable { app.swipeUp() }
        history.tap()
        app.buttons["Save Snapshot"].tap()
        let field = app.alerts.textFields.firstMatch
        field.tap(); field.typeText("Draft")
        app.alerts.buttons["Save"].tap()
        app.buttons["Rename Snapshot"].firstMatch.tap()
        XCTAssertEqual(field.value as? String, "Draft")
        field.tap(); field.typeText(" 2")
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Draft 2"].waitForExistence(timeout: 5))
    }

    func testCustomRetry() {
        let app = launch()
        app.buttons["Document actions"].firstMatch.tap()
        app.buttons["Tools"].tap()
        app.buttons["Compress PDF"].tap()
        XCTAssertTrue(app.staticTexts["pdfTool.source"].waitForExistence(timeout: 10))
        app.buttons["Target size, Manual quality"].tap()
        app.buttons["Custom KB"].tap()
        let amount = app.textFields["compression.kb"]
        amount.tap(); amount.typeText("350")
        app.buttons["pdfTool.preview"].tap()
        let retry = app.buttons["compression.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        retry.tap()
        app.buttons["500 KB"].tap()
        XCTAssertTrue(app.buttons["compression.share"].waitForExistence(timeout: 10))
        app.buttons["Back"].tap()
        XCTAssertTrue(app.buttons["Target size, 500 KB"].waitForExistence(timeout: 5))
    }
}
