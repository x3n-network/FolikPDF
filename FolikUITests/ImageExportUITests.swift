import XCTest

final class ImageExportUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testReaderExportsCurrentAndAllPages() {
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture"]
        app.launch()
        let fixture = app.buttons["library.document.Folik UI Test.pdf"]
        XCTAssertTrue(fixture.waitForExistence(timeout: 10))
        fixture.tap()
        let export = app.buttons["reader.export"]
        waitUntilEnabled(export)
        export.tap()
        XCTAssertTrue(app.navigationBars["Share PDF"].waitForExistence(timeout: 5))
        let tool = app.buttons["tools.exportImages"]
        bringIntoView(tool, in: app)
        tool.tap()

        let run = app.buttons["exportImages.run"]
        waitUntilEnabled(run)
        run.tap()
        checkPreview(app, prefix: "1 image,", capture: "Current page - portrait")
        bringIntoView(app.buttons["exportImages.share"], in: app)
        bringIntoView(app.buttons["exportImages.save"], in: app)

        let again = app.buttons["exportImages.again"]
        bringIntoView(again, in: app)
        again.tap()
        let portraitOnly = ProcessInfo.processInfo.environment["FOLIK_UI_PORTRAIT_ONLY"] == "1"
        if !portraitOnly { XCUIDevice.shared.orientation = .landscapeLeft }
        let scope = app.buttons["exportImages.scope"]
        XCTAssertTrue(scope.waitForExistence(timeout: 5))
        bringIntoView(scope, in: app)
        scope.tap()
        app.buttons["All pages"].tap()
        waitUntilEnabled(run)
        run.tap()
        checkPreview(app, prefix: "2 images,", capture: portraitOnly ? "All pages - portrait" : "All pages - landscape")
    }

    @MainActor
    private func checkPreview(_ app: XCUIApplication, prefix: String, capture: String) {
        let image = app.images["exportImages.preview"]
        XCTAssertTrue(image.waitForExistence(timeout: 15))
        let summary = app.staticTexts["exportImages.summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertTrue(summary.label.hasPrefix(prefix), summary.label)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = capture
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func waitUntilEnabled(_ element: XCUIElement) {
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND enabled == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 12), .completed)
    }

    @MainActor
    private func bringIntoView(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<4 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable)
    }
}
