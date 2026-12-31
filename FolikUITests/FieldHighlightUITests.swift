import XCTest

@MainActor
final class FieldHighlightUITests: XCTestCase {
    func testSampleHighlightToggle() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture", "--ui-test-empty-library"]
        app.launch()
        let sample = app.buttons["library.sample"]
        XCTAssertTrue(sample.waitForExistence(timeout: 10))
        if !sample.isHittable { app.swipeUp() }
        sample.tap()
        let fill = app.buttons["reader.fill"]
        XCTAssertTrue(fill.waitForExistence(timeout: 10))
        fill.tap()
        let toggle = app.switches["fill.highlights"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 6))
        XCTAssertEqual(toggle.value as? String, "0")
        if toggle.frame.maxY > app.frame.maxY - 40 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.88))
                .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.53)))
        }
        XCTAssertTrue(app.frame.contains(toggle.frame))
        XCTAssertTrue(toggle.wait(for: \.isHittable, toEqual: true, timeout: 4))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: toggle)
        wait(for: [enabled], timeout: 3)
        let legend = XCTAttachment(screenshot: app.screenshot())
        legend.name = "Highlight legend"; legend.lifetime = .keepAlways; add(legend)
        let done = app.buttons["reader.done"]
        if done.exists { done.tap() } else { app.buttons["reader.fill.close"].tap() }
        XCTAssertTrue(fill.waitForExistence(timeout: 5))
        let page = XCTAttachment(screenshot: app.screenshot())
        page.name = "Highlighted sample"; page.lifetime = .keepAlways; add(page)
    }
}
