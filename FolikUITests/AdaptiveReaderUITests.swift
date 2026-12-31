import XCTest

@MainActor
final class AdaptiveReaderUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        // Tests that exercise expanded layouts opt into landscape themselves.
        // Never inherit a preceding accessibility/rotation test's viewport.
        XCUIDevice.shared.orientation = .portrait
    }

    func testLandscapeFullScreenReclaimsPDFSpaceAndRestoresControls() {
        verifyFullScreen(orientation: .landscapeLeft)
    }

    func testPortraitFullScreenReclaimsPDFSpaceAndRestoresControls() {
        verifyFullScreen(orientation: .portrait)
    }

    func testPortraitPageTapTogglesFullScreenWithoutChangingPage() {
        let (app, pdf) = openReadingPage()
        let pageStatus = app.staticTexts["reader.pageStatus"]
        let exit = app.buttons["reader.exitFullScreen"]
        XCTAssertEqual(pageStatus.label, "Page 2 of 2")
        interior(of: pdf).tap()
        XCTAssertTrue(exit.waitForExistence(timeout: 5))
        XCTAssertFalse(pageStatus.exists)
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Tap-Full-Screen-PDF"
        capture.lifetime = .keepAlways
        add(capture)
        interior(of: pdf).tap()
        XCTAssertTrue(pageStatus.waitForExistence(timeout: 5))
        XCTAssertEqual(pageStatus.label, "Page 2 of 2")
        XCTAssertFalse(exit.exists)
    }

    func testPageDoubleTapDoesNotToggleFullScreen() {
        let (app, pdf) = openReadingPage()
        interior(of: pdf).doubleTap()
        assertReadingControlsStayVisible(in: app)
    }

    func testPageTapDoesNotToggleFullScreenInFillOrDrawing() {
        let (app, pdf) = openReadingPage()
        app.buttons["reader.fill"].tap()
        let companion = app.descendants(matching: .any)["reader.companion"]
        let fillDone = app.buttons["reader.done"]
        if companion.exists {
            let close = app.buttons["reader.fill.close"]
            XCTAssertTrue(close.isHittable)
            interior(of: pdf).tap()
            assertReadingControlsStayVisible(in: app)
            XCTAssertTrue(close.isHittable)
            close.tap()
        } else {
            XCTAssertTrue(fillDone.waitForExistence(timeout: 5))
            // The system may dismiss compact Fill on a background tap. That tap
            // belongs to the sheet presentation, not to PDFKit.
            let point = pdf.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.22))
            point.tap()
            assertReadingControlsStayVisible(in: app, behindSheet: true)
            if fillDone.exists { fillDone.tap() }
            XCTAssertTrue(app.staticTexts["reader.pageStatus"].exists)
        }
        let annotations = app.buttons["reader.panel.annotations"]
        if annotations.isHittable {
            annotations.tap()
        } else {
            app.buttons["More"].tap()
            app.collectionViews.buttons["Annotations"].tap()
        }
        let draw = app.buttons["reader.annotation.draw"]
        XCTAssertTrue(draw.waitForExistence(timeout: 5))
        draw.tap()
        let drawingDone = app.buttons["reader.drawing.done"]
        XCTAssertTrue(drawingDone.waitForExistence(timeout: 5))
        interior(of: pdf).tap()
        assertReadingControlsStayVisible(in: app)
        XCTAssertTrue(drawingDone.isHittable)
    }

    private func openReadingPage() -> (XCUIApplication, XCUIElement) {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture", "--open-first-document"]
        app.launch()
        let pdf = app.descendants(matching: .any)["reader.pdf"]
        let next = app.buttons["reader.nextPage"]
        XCTAssertTrue(pdf.waitForExistence(timeout: 8))
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        next.tap()
        return (app, pdf)
    }

    private func interior(of pdf: XCUIElement) -> XCUICoordinate {
        pdf.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.43))
    }

    private func assertReadingControlsStayVisible(in app: XCUIApplication, behindSheet: Bool = false) {
        XCTAssertFalse(app.buttons["reader.exitFullScreen"].waitForExistence(timeout: 1))
        if !behindSheet { XCTAssertTrue(app.staticTexts["reader.pageStatus"].exists) }
    }

    private func verifyFullScreen(orientation: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = orientation
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture", "--open-first-document"]
        app.launch()
        let window = app.windows.firstMatch
        let expectedOrientation = NSPredicate { _, _ in
            let frame = window.frame
            return orientation.isLandscape ? frame.width > frame.height : frame.height > frame.width
        }
        wait(for: [XCTNSPredicateExpectation(predicate: expectedOrientation, object: nil)], timeout: 8)
        let pdf = app.descendants(matching: .any)["reader.pdf"]
        let next = app.buttons["reader.nextPage"]
        let pageStatus = app.staticTexts["reader.pageStatus"]
        XCTAssertTrue(pdf.waitForExistence(timeout: 8))
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        next.tap()
        XCTAssertEqual(pageStatus.label, "Page 2 of 2")
        let originalFrame = pdf.frame
        let directFullScreen = app.buttons["reader.enterFullScreen"]
        if directFullScreen.isHittable {
            directFullScreen.tap()
        } else {
            app.buttons["More"].tap()
            let fullScreen = app.collectionViews.buttons["Full Screen"]
            XCTAssertTrue(fullScreen.waitForExistence(timeout: 5))
            XCTAssertTrue(fullScreen.isHittable)
            fullScreen.tap()
        }

        let showControls = app.buttons["reader.exitFullScreen"]
        XCTAssertTrue(showControls.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["reader.fill"].exists)
        XCTAssertFalse(app.buttons["reader.export"].exists)
        XCTAssertFalse(pageStatus.exists)
        let expandedPDF = NSPredicate { _, _ in
            let frame = pdf.frame
            return frame.height > originalFrame.height + 44 || frame.width > originalFrame.width + 44
        }
        wait(for: [XCTNSPredicateExpectation(predicate: expandedPDF, object: nil)], timeout: 5)
        XCTAssertTrue(showControls.isHittable)
        XCTAssertTrue(window.frame.contains(showControls.frame))
        XCTAssertGreaterThanOrEqual(showControls.frame.width, 44)
        XCTAssertGreaterThanOrEqual(showControls.frame.height, 44)
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = orientation.isLandscape ? "Landscape-Full-Screen-PDF" : "Portrait-Full-Screen-PDF"
        capture.lifetime = .keepAlways
        add(capture)

        showControls.tap()
        XCTAssertTrue(pageStatus.waitForExistence(timeout: 5))
        XCTAssertEqual(pageStatus.label, "Page 2 of 2")
        XCTAssertTrue(app.buttons["reader.fill"].isHittable)
        XCTAssertTrue(app.buttons["reader.export"].isHittable)
        XCTAssertTrue(app.buttons["reader.previousPage"].isHittable)
    }

    func testAccessibilitySizeKeepsToolsInReachableSheet() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture", "--ui-test-reader-resize", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        let document = app.buttons["library.document.Folik UI Test.pdf"]
        XCTAssertTrue(document.waitForExistence(timeout: 8)); document.tap()
        XCTAssertTrue(app.buttons["reader.fill"].waitForExistence(timeout: 8))
        app.buttons["reader.fill"].tap()
        let done = app.buttons["reader.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5)); XCTAssertTrue(done.isHittable)
        XCTAssertFalse(app.descendants(matching: .any)["reader.companion"].exists)
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Production-Accessibility-Sheet"; capture.lifetime = .keepAlways; add(capture)
        done.tap()
        XCTAssertTrue(app.buttons["reader.read"].isHittable)
    }

    func testNativeFillLayout() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture", "--open-first-document", "--open-forms-panel"]
        app.launch()
        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = name; shot.lifetime = .keepAlways; add(shot)
        }
        let editor = app.textFields["reader.fill.value"]
        let format = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'reader.form.format.'")).firstMatch
        XCTAssertTrue(app.buttons["fill.review"].waitForExistence(timeout: 10))
        capture("Native-panel")
        if format.exists { format.tap() }
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap(); editor.typeText("Ada")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        capture("Native-edit")
        let center = app.buttons["reader.fill.center"]
        center.tap()
        capture("Native-centered")
        XCTAssertTrue(center.wait(for: \.isSelected, toEqual: true, timeout: 3))
        XCTAssertEqual(editor.value as? String, "Ada")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        capture("Natural-landscape")
        XCTAssertEqual(editor.value as? String, "Ada")
    }

    func testExpandedFillKeepsPDFContextAndDraftAcrossWidthChanges() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture", "--ui-test-reader-continuity", "--ui-test-reader-resize"]
        app.launch()
        let document = app.buttons["library.document.Folik UI Test.pdf"]
        XCTAssertTrue(document.waitForExistence(timeout: 8)); document.tap()
        XCTAssertTrue(app.buttons["reader.probe.seed"].waitForExistence(timeout: 8))
        app.buttons["reader.probe.seed"].tap()
        let snapshot = app.staticTexts["reader.probe.snapshot"]
        let original = snapshot.label
        app.buttons["reader.fill"].tap()
        let editor = app.textFields["reader.fill.value"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields.matching(identifier: "reader.fill.value").count, 1)
        let companion = app.descendants(matching: .any)["reader.companion"]
        XCTAssertTrue(companion.exists)
        let pdf = app.descendants(matching: .any)["reader.pdf"]
        XCTAssertLessThanOrEqual(pdf.frame.maxX, companion.frame.minX + 1)
        let next = app.buttons["reader.fill.nextUnfinished"]
        let bounds = XCTAttachment(string: "companion=\(companion.frame) nextExists=\(next.exists) next=\(next.exists ? next.frame.debugDescription : "missing")\n\(app.debugDescription)")
        bounds.name = "Expanded-pane-bounds"; bounds.lifetime = .keepAlways; add(bounds)
        let fillCapture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        fillCapture.name = "Production-Controlled-Expanded-Fill"; fillCapture.lifetime = .keepAlways; add(fillCapture)
        XCTAssertTrue(next.isHittable)
        XCTAssertTrue(companion.frame.contains(next.frame))
        editor.tap(); editor.typeText("Ada")
        XCTAssertEqual(editor.value as? String, "Ada")
        app.buttons["reader.fill.close"].tap()
        let afterClose = XCTAttachment(string: app.debugDescription)
        afterClose.name = "After-Fill-Close"; afterClose.lifetime = .keepAlways; add(afterClose)
        app.buttons["reader.build"].tap()
        let afterBuild = XCTAttachment(string: app.debugDescription)
        afterBuild.name = "After-Build"; afterBuild.lifetime = .keepAlways; add(afterBuild)
        XCTAssertTrue(app.buttons["reader.form.add"].waitForExistence(timeout: 5))
        let buildCapture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        buildCapture.name = "Production-Controlled-Expanded-Build"; buildCapture.lifetime = .keepAlways; add(buildCapture)
        app.buttons["reader.done"].tap()
        app.buttons["reader.read"].tap()
        app.buttons["reader.probe.inspect"].tap()
        XCTAssertEqual(snapshot.label, original)
        app.buttons["reader.fill"].tap()
        XCTAssertEqual(editor.value as? String, "Ada")
        app.buttons["reader.probe.compact"].tap()
        XCTAssertTrue(app.buttons["reader.done"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["reader.form.field.0:0:Full name"].exists)
        app.buttons["reader.done"].tap()
        app.buttons["reader.probe.expanded"].tap()
        app.buttons["reader.fill"].tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, "Ada")
        editor.tap(); editor.typeText(" Lovelace")
        XCTAssertEqual(editor.value as? String, "Ada Lovelace")
        app.buttons["reader.fill.close"].tap()
        app.buttons["reader.probe.inspect"].tap()
        XCTAssertEqual(snapshot.label, original)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Production-Controlled-Expanded-Read"; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testTaskChangesPreserveNativePDFContext() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture", "--ui-test-reader-continuity"]
        app.launch()
        app.buttons["library.document.Folik UI Test.pdf"].tap()
        let seed = app.buttons["reader.probe.seed"]
        XCTAssertTrue(seed.waitForExistence(timeout: 8))
        seed.tap()
        let snapshot = app.staticTexts["reader.probe.snapshot"]
        XCTAssertTrue(snapshot.waitForExistence(timeout: 3))
        let original = snapshot.label
        XCTAssertTrue(original.contains("scale=1.250"))
        XCTAssertTrue(original.contains("selection=Folik"))
        for task in ["reader.fill", "reader.build"] {
            app.buttons[task].tap()
            let done = app.buttons["reader.done"]
            XCTAssertTrue(done.waitForExistence(timeout: 3))
            done.tap()
            app.buttons["reader.read"].tap()
            app.buttons["reader.probe.inspect"].tap()
            XCTAssertEqual(snapshot.label, original)
        }
    }

    func testReaderRailClearsPageNavigationAndSecondaryToolsRemainReachable() {
        verifyReaderRail()
    }

    func testAccessibilityReaderRailKeepsSecondaryToolsReachable() {
        verifyReaderRail(additionalArguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
    }

    private func verifyReaderRail(additionalArguments: [String] = []) {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture", "--open-first-document"] + additionalArguments
        app.launch()
        let pdf = app.descendants(matching: .any)["reader.pdf"]
        XCTAssertTrue(pdf.waitForExistence(timeout: 8))
        let previous = app.buttons["reader.previousPage"]
        XCTAssertTrue(previous.waitForExistence(timeout: 5))
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Reader-Rail-Clearance"; capture.lifetime = .keepAlways; add(capture)
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "Reader-Rail-Hierarchy"; hierarchy.lifetime = .keepAlways; add(hierarchy)
        let usesRail = app.buttons["reader.fill"].frame.minX >= pdf.frame.maxX
        if usesRail { XCTAssertTrue(app.buttons["More"].exists) }
        for id in ["reader.read", "reader.fill", "reader.build"] {
            XCTAssertTrue(app.buttons[id].exists); XCTAssertTrue(app.buttons[id].isHittable)
        }
        for id in ["reader.read", "reader.fill", "reader.build", "More", "reader.panel.pages", "reader.panel.find", "reader.panel.annotations"] {
            let button = app.buttons[id]
            if button.exists && button.isHittable && button.frame.minX >= pdf.frame.maxX {
                XCTAssertLessThanOrEqual(button.frame.maxY, previous.frame.minY - 8,
                                         "The side rail must remain above the page-navigation strip: \(id)")
            }
        }
        for (title, id) in [("Pages", "reader.panel.pages"), ("Find", "reader.panel.find"), ("Annotations", "reader.panel.annotations")] {
            if usesRail { app.buttons["More"].tap() }
            // System overflow actions expose titles, while horizontal toolbars
            // retain their original directly accessible identifiers.
            let tool = usesRail ? app.collectionViews.buttons[title] : app.buttons[id]
            XCTAssertTrue(tool.waitForExistence(timeout: 3)); XCTAssertTrue(tool.isHittable)
            tool.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
            app.buttons["reader.done"].tap()
        }
        XCTAssertTrue(app.buttons["reader.fill"].isHittable)
        XCTAssertTrue(app.buttons["reader.nextPage"].isHittable)
        app.buttons["reader.nextPage"].tap()
        XCTAssertEqual(app.staticTexts["reader.pageStatus"].label, "Page 2 of 2")
    }

    func testImportingKeepsNativeAddToolbarLabelAndBounds() {
        let app = XCUIApplication()
        // Hold the rendered import state without delaying real PDF work.
        app.launchArguments = ["--ui-test-fixture", "--ui-test-empty-library", "--ui-test-library-importing"]
        app.launch()
        let add = app.buttons["library.addDocument"]
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        XCTAssertEqual(add.label, "Add Document")
        XCTAssertFalse(add.isEnabled)
        XCTAssertLessThanOrEqual(add.frame.width, 100)
        XCTAssertLessThanOrEqual(add.frame.height, 64)
    }

    func testFirstSamplePreservesLibraryNavigationIdentity() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture", "--ui-test-empty-library", "--ui-test-library-identity"]
        app.launch()
        let identity = app.staticTexts["library.navigationIdentity"]
        XCTAssertTrue(identity.waitForExistence(timeout: 8))
        let original = identity.label
        let sample = app.buttons["library.sample"]
        if !sample.isHittable { app.swipeUp() }
        sample.tap()
        XCTAssertTrue(app.buttons["reader.fill"].waitForExistence(timeout: 10))
        let railBack = app.buttons["BackButton"]
        if railBack.exists { railBack.tap() } else { app.navigationBars.buttons["Library"].tap() }
        XCTAssertTrue(identity.waitForExistence(timeout: 5))
        XCTAssertEqual(identity.label, original, "The first document must not replace the navigation root and restart native toolbar transitions.")
    }

    func testSampleOpensDocumentFirstAndFillRemainsExplicit() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture", "--ui-test-empty-library"]
        app.launch()
        let sample = app.buttons["library.sample"]
        XCTAssertTrue(sample.waitForExistence(timeout: 8))
        if !sample.isHittable { app.swipeUp() }
        sample.tap()
        XCTAssertTrue(app.descendants(matching: .any)["reader.pdf"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["reader.fill"].waitForExistence(timeout: 8))
        let opening = XCTAttachment(screenshot: app.screenshot())
        opening.name = "Sample-Initial-Reader"; opening.lifetime = .keepAlways; add(opening)
        XCTAssertFalse(app.navigationBars["Forms"].exists, "Opening a sample must not automatically present a Forms sheet over navigation.")
        XCTAssertFalse(app.descendants(matching: .any)["reader.companion"].exists)
        XCTAssertTrue(app.buttons["reader.fill"].isHittable)
        app.buttons["reader.fill"].tap()
        let done = app.buttons["reader.done"]
        let close = app.buttons["reader.fill.close"]
        XCTAssertTrue(done.waitForExistence(timeout: 5) || close.waitForExistence(timeout: 5))
        if done.exists { done.tap() } else { close.tap() }
        XCTAssertTrue(app.buttons["reader.read"].isHittable)
    }

    func testReaderStartsDocumentFirstWithNativeTaskActions() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture"]
        app.launch()
        let document = app.buttons["library.document.Folik UI Test.pdf"]
        XCTAssertTrue(document.waitForExistence(timeout: 8))
        document.tap()
        XCTAssertTrue(app.descendants(matching: .any)["reader.pdf"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["reader.read"].exists)
        XCTAssertTrue(app.buttons["reader.fill"].exists)
        XCTAssertTrue(app.buttons["reader.build"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["reader.companion"].exists)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Production-Reader-Read"; attachment.lifetime = .keepAlways; add(attachment)
    }
}
