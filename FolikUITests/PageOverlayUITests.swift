import XCTest

final class PageOverlayUITests: XCTestCase {
    @MainActor func testReaderPreviewsSeparateCopy() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture"]
        app.launch()
        let fixture = app.buttons["library.document.Folik UI Test.pdf"]
        XCTAssertTrue(fixture.waitForExistence(timeout: 12))
        fixture.tap()
        let export = app.buttons["reader.export"]
        XCTAssertTrue(export.wait(for: \.isEnabled, toEqual: true, timeout: 12))
        export.tap()
        XCTAssertTrue(app.navigationBars["Share PDF"].waitForExistence(timeout: 5))
        let link = app.buttons["reader.share.overlays"]
        for _ in 0..<3 where !link.isHittable { app.swipeUp() }
        XCTAssertTrue(link.isHittable)
        link.tap()
        let preview = app.buttons["overlays.preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        preview.tap()
        let share = app.buttons["overlays.share"]
        XCTAssertTrue(share.waitForExistence(timeout: 12))
        XCTAssertTrue(share.isHittable)
        XCTAssertTrue(app.buttons["overlays.save"].isHittable)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Overlay preview"
        capture.lifetime = .keepAlways
        add(capture)
    }
}
