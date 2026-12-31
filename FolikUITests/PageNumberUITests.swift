import XCTest

final class PageNumberUITests: XCTestCase {
    @MainActor func testNumberControlsAndLibraryCopy() {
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
        let numbers = app.switches["overlays.numbers"]
        for _ in 0..<3 where !numbers.isHittable { app.swipeUp() }
        XCTAssertTrue(numbers.isHittable)
        numbers.coordinate(withNormalizedOffset: CGVector(dx: 0.91, dy: 0.5)).tap()
        let live = app.descendants(matching: .any)["numbers.live"].firstMatch
        for _ in 0..<3 where !live.isHittable { app.swipeUp() }
        XCTAssertTrue(live.waitForExistence(timeout: 5))
        XCTAssertTrue(live.label.contains("Page 1 of"), live.label)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Numbers"
        capture.lifetime = .keepAlways
        add(capture)
        app.buttons["overlays.preview"].tap()
        let save = app.buttons["numbers.library"]
        XCTAssertTrue(save.waitForExistence(timeout: 12))
        save.tap()
        XCTAssertTrue(app.alerts["Saved to Library"].waitForExistence(timeout: 8))
    }
}
