import XCTest

@MainActor
final class TipJarUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testPortraitCardsAndQuietLaunch() {
        let app = settings(state: "ready")
        checkCards(in: app, revealHeading: true)
        capture("tip-cards", in: app)
    }

    func testLandscapeCards() {
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = settings(state: "ready", orientation: .landscapeLeft)
        checkCards(in: app, requireRow: true)
    }

    func testThankYouAndDone() {
        let app = settings(state: "thankYou")
        let thankYou = element("thankYou", in: app)
        reveal(thankYou, in: app)
        XCTAssertTrue(thankYou.label.contains("Thank you!"))
        let done = app.buttons["settings.tip.done"]
        reveal(done, in: app)
        done.tap()
        checkCards(in: app)
        XCTAssertFalse(thankYou.exists)
    }

    func testReduceMotion() {
        let app = settings(state: "thankYou", extra: ["--ui-test-reduce-motion", "--ui-test-tip-freeze=0.3"])
        reveal(app.buttons["settings.tip.done"], in: app)
        XCTAssertTrue(element("thankYou", in: app).exists)
        XCTAssertFalse(element("particles", in: app).exists)
        capture("thanks-reduce-motion", in: app)
    }

    func testAccessibilityXLUsesHittableVerticalCards() {
        let app = settings(state: "ready", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
        reveal(app.buttons["settings.tip.small"], in: app)
        capture("tip-accessibility-xl", in: app)
        var previousY = -CGFloat.infinity
        for name in ["small", "medium", "large"] {
            let card = app.buttons["settings.tip.\(name)"]
            reveal(card, in: app)
            XCTAssertGreaterThanOrEqual(card.frame.height, 44)
            XCTAssertGreaterThan(card.frame.minY, previousY)
            previousY = card.frame.minY
        }
    }

    func testUnavailableRetryAndPending() {
        let app = settings(state: "unavailable")
        let retry = app.buttons["settings.tip.retry"]
        reveal(retry, in: app)
        XCTAssertTrue(app.staticTexts["Tips aren't available right now."].exists)
        retry.tap()
        XCTAssertTrue(retry.waitForExistence(timeout: 4))
        app.terminate()
        let pending = settings(state: "pending")
        reveal(pending.staticTexts["Waiting for approval"], in: pending)
        XCTAssertFalse(pending.alerts.firstMatch.exists)
    }

    func testCaptureFrozenThankYouFrames() {
        for (index, progress) in ["0.0", "0.15", "0.3", "0.5", "0.75", "1.0"].enumerated() {
            let app = settings(state: "thankYou", extra: ["--ui-test-tip-freeze=\(progress)"])
            reveal(app.buttons["settings.tip.done"], in: app)
            capture("thanks-frame-\(index + 1)", in: app)
            app.terminate()
        }
    }

    private func settings(state: String, orientation: UIDeviceOrientation = .portrait, extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = orientation
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture", "--ui-test-tip-state=\(state)"] + extra
        app.launch()
        let settings = app.buttons["library.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 8))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertFalse(app.sheets.firstMatch.exists)
        XCTAssertFalse(element("heading", in: app).exists)
        let window = app.windows.firstMatch
        let oriented = NSPredicate { _, _ in
            orientation.isLandscape ? window.frame.width > window.frame.height : window.frame.height > window.frame.width
        }
        wait(for: [XCTNSPredicateExpectation(predicate: oriented, object: nil)], timeout: 8)
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        return app
    }

    private func checkCards(in app: XCUIApplication, requireRow: Bool = true, revealHeading: Bool = false) {
        if revealHeading { reveal(element("heading", in: app), in: app) }
        var frames: [CGRect] = []
        for (tier, title, price) in [("small", "Say thanks", "$1.99"), ("medium", "Buy a coffee", "$4.99"), ("large", "Big thanks", "$9.99")] {
            let card = app.buttons["settings.tip.\(tier)"]
            reveal(card, in: app)
            XCTAssertEqual(card.label, "\(title), \(price), optional tip")
            XCTAssertGreaterThanOrEqual(card.frame.height, 44)
            frames.append(card.frame)
        }
        if requireRow {
            XCTAssertEqual(frames[0].minY, frames[2].minY, accuracy: 2)
            XCTAssertEqual(frames[0].width, frames[2].width, accuracy: 2)
            XCTAssertLessThan(frames[0].maxX, frames[1].minX)
            XCTAssertLessThan(frames[1].maxX, frames[2].minX)
        }
    }

    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["settings.tip.\(id)"].firstMatch
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let lists = app.collectionViews.allElementsBoundByIndex
        let area = lists.last ?? app
        let start = area.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78))
        let end = area.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.54))
        for _ in 0..<18 {
            if element.exists && element.isHittable { break }
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(element.isHittable, "Could not reveal \(element)", file: file, line: line)
    }

    private func capture(_ name: String, in app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
