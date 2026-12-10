import XCTest

@MainActor
final class TipJarUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testPortraitCardsAndQuietLaunch() {
        let app = settings(state: "ready")
        checkCards(in: app, searchBothDirections: true)
        frameCardCapture(in: app)
        capture("tip-cards", in: app)
        XCTAssertTrue(element("heading", in: app).exists)
    }

    func testDarkCards() {
        let appearance = XCUIDevice.shared.appearance
        defer { XCUIDevice.shared.appearance = appearance }
        XCUIDevice.shared.appearance = .dark
        let app = settings(state: "ready")
        checkCards(in: app, searchBothDirections: true)
        frameCardCapture(in: app)
        capture("tip-cards-dark", in: app)
    }

    func testLandscapeCards() {
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = settings(state: "ready", orientation: .landscapeLeft)
        checkCards(in: app, requireRow: true)
    }

    func testThankYouAndDone() {
        let app = settings(state: "ready")
        let medium = app.buttons["settings.tip.medium"]
        reveal(medium, in: app, searchBothDirections: true)
        medium.tap()
        let thankYou = element("thankYou", in: app)
        reveal(thankYou, in: app, searchBothDirections: true)
        XCTAssertTrue(thankYou.label.contains("Thank you!"))
        let done = app.buttons["settings.tip.done"]
        reveal(done, in: app)
        done.tap()
        checkCards(in: app)
        XCTAssertFalse(thankYou.exists)
    }

    func testReduceMotion() {
        let app = settings(state: "thankYou", extra: ["--ui-test-reduce-motion", "--ui-test-tip-freeze=0.3"])
        reveal(app.buttons["settings.tip.done"], in: app, searchBothDirections: true)
        XCTAssertTrue(element("thankYou", in: app).exists)
        XCTAssertFalse(element("particles", in: app).exists)
        capture("thanks-reduce-motion", in: app)
    }

    func testAccessibilityXLUsesHittableVerticalCards() {
        let app = settings(state: "ready", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
        let offers = [("small", "Say thanks", "$1.99"), ("medium", "Buy a coffee", "$4.99"), ("large", "Big thanks", "$9.99")]
        let cards = offers.map { app.buttons["settings.tip.\($0.0)"] }
        for (index, offer) in offers.enumerated() {
            let (tier, title, price) = offer
            let card = cards[index]
            // Approach from the top. Reversing after a fixed number of drags can turn
            // back before the first card when the preceding Settings rows grow at AX XL.
            reveal(card, in: app)
            // The title and pill share one button and one accessibility activation target.
            XCTAssertEqual(card.label, "\(title), \(price), optional tip")
            XCTAssertGreaterThanOrEqual(card.frame.height, 44)
            if index > 0 {
                XCTAssertLessThan(cards[index - 1].frame.maxY, card.frame.minY)
            }
            if index == 0 || index == offers.count - 1 {
                if let list = app.collectionViews.allElementsBoundByIndex.last {
                    // Start in the form gutter, not on a tip button: the short drag can
                    // otherwise activate a simulated purchase instead of scrolling.
                    let clipped = card.frame.maxY - list.frame.maxY + 20
                    if clipped > 0 {
                        let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.74))
                        let end = start.withOffset(CGVector(dx: 0, dy: -min(max(clipped, 48), list.frame.height * 0.45)))
                        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
                    }
                }
                XCTAssertTrue(card.exists)
                XCTAssertFalse(element("thankYou", in: app).exists)
                capture("tip-accessibility-xl-\(tier)", in: app)
            }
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
        captureFrames(["0.0", "0.09", "0.23", "0.41", "0.64", "1.0"], prefix: "thanks-frame", tier: "small")
    }

    func testCaptureDarkThankYouFrames() {
        let appearance = XCUIDevice.shared.appearance
        defer { XCUIDevice.shared.appearance = appearance }
        XCUIDevice.shared.appearance = .dark
        captureFrames(["0.09", "0.23", "0.41", "1.0"], prefix: "thanks-dark-frame", tier: "large")
    }

    private func captureFrames(_ progressValues: [String], prefix: String, tier: String) {
        for (index, progress) in progressValues.enumerated() {
            let app = settings(state: "thankYou", extra: ["--ui-test-tip-freeze=\(progress)", "--ui-test-tip-tier=\(tier)"])
            let done = app.buttons["settings.tip.done"]
            reveal(done, in: app, searchBothDirections: true)
            capture("\(prefix)-\(index + 1)", in: app)
            if progress == "0.23" {
                done.tap()
                XCTAssertTrue(app.buttons["settings.tip.medium"].waitForExistence(timeout: 5))
            }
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

    private func checkCards(in app: XCUIApplication, requireRow: Bool = true, searchBothDirections: Bool = false) {
        var frames: [CGRect] = []
        for (tier, title, price) in [("small", "Say thanks", "$1.99"), ("medium", "Buy a coffee", "$4.99"), ("large", "Big thanks", "$9.99")] {
            let card = app.buttons["settings.tip.\(tier)"]
            reveal(card, in: app, searchBothDirections: searchBothDirections)
            XCTAssertEqual(card.label, "\(title), \(price), optional tip")
            XCTAssertEqual(card.value as? String, ["small": "Small Tip", "medium": "Medium Tip", "large": "Large Tip"][tier])
            // XCTest's .any tree also includes non-accessible layout nodes. The art must
            // not appear as an image inside the card's single accessibility button.
            XCTAssertTrue(card.images.allElementsBoundByIndex.allSatisfy { $0.label.isEmpty }, card.debugDescription)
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

    private func reveal(_ element: XCUIElement, in app: XCUIApplication, searchBothDirections: Bool = false,
                        file: StaticString = #filePath, line: UInt = #line) {
        let lists = app.collectionViews.allElementsBoundByIndex
        let area = lists.last ?? app
        let start = area.coordinate(withNormalizedOffset: searchBothDirections ? CGVector(dx: 0.31, dy: 0.72) : CGVector(dx: 0.5, dy: 0.78))
        let end = area.coordinate(withNormalizedOffset: searchBothDirections ? CGVector(dx: 0.31, dy: 0.49) : CGVector(dx: 0.5, dy: 0.54))
        for attempt in 0..<20 {
            let exists = element.exists
            if exists && element.isHittable { break }
            // A drag can pass the compact card row in a short sheet.
            let goBack = searchBothDirections && (exists ? element.frame.midY < area.frame.midY : attempt >= 14)
            let from = goBack ? end : start
            let to = goBack ? start : end
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(element.isHittable, "Could not reveal \(element)", file: file, line: line)
    }

    private func frameCardCapture(in app: XCUIApplication) {
        guard let list = app.collectionViews.allElementsBoundByIndex.last else { return }
        let heading = element("heading", in: app)
        let last = app.buttons["settings.tip.large"]
        guard heading.exists, last.exists else { return }
        let midpoint = (heading.frame.minY + last.frame.maxY) / 2
        let delta = midpoint - list.frame.midY
        guard delta > 24 else { return }
        let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        let end = start.withOffset(CGVector(dx: 0, dy: -min(delta, list.frame.height * 0.5)))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    private func capture(_ name: String, in app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
