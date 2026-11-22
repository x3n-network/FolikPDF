import UIKit
import XCTest

final class LibraryFolderUITests: XCTestCase {
    @MainActor
    func testExternalPDFChangesWhileFolikStaysOpen() throws {
        let (app, folder) = try launchWithFolder()
        let url = folder.appendingPathComponent("External Test.pdf")
        let row = app.buttons["library.document.External Test.pdf"]
        defer { try? FileManager.default.removeItem(at: url) }

        try writePDF(pages: 1, to: url)
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue(row.label.contains("1 page"), row.label)

        // Write to the existing file to exercise edits that do not change the directory listing.
        try writePDF(pages: 3, to: url)
        expectation(for: NSPredicate(format: "label CONTAINS %@", "3 pages"), evaluatedWith: row)
        waitForExpectations(timeout: 8)

        try FileManager.default.removeItem(at: url)
        XCTAssertTrue(row.waitForNonExistence(timeout: 8))
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    func testExternalPDFChangesOnReturnWithoutRelaunch() throws {
        let (app, folder) = try launchWithFolder()
        let source = folder.appendingPathComponent("Folik UI Test.pdf")
        let destination = folder.appendingPathComponent("Externally Renamed.pdf")
        defer { try? FileManager.default.removeItem(at: destination) }

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.state == .runningBackground || app.state == .runningBackgroundSuspended || app.wait(for: .runningBackground, timeout: 5))
        try FileManager.default.moveItem(at: source, to: destination)
        app.activate()

        XCTAssertTrue(app.buttons["library.document.Externally Renamed.pdf"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["library.document.Folik UI Test.pdf"].exists)
    }

    @MainActor
    private func launchWithFolder() throws -> (XCUIApplication, URL) {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture"]
        app.launch()
        XCTAssertTrue(app.buttons["library.document.Folik UI Test.pdf"].waitForExistence(timeout: 8))

        // Act as an external writer to Folik's real Files-exposed folder on the simulator.
        let containers = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).deletingLastPathComponent()
        let folder = try FileManager.default.contentsOfDirectory(at: containers, includingPropertiesForKeys: nil)
            .first { directory in
                let metadata = directory.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")
                guard let data = try? Data(contentsOf: metadata),
                      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return false }
                return plist["MCMMetadataIdentifier"] as? String == "com.x3nllc.Folik"
            }?.appendingPathComponent("Documents", isDirectory: true)
        return (app, try XCTUnwrap(folder))
        #else
        throw XCTSkip("External file writes from the test runner require a simulator.")
        #endif
    }

    @MainActor
    private func writePDF(pages: Int, to url: URL) throws {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400))
        let data = renderer.pdfData { context in
            for page in 1...pages {
                context.beginPage()
                NSString(string: "External page \(page)").draw(at: CGPoint(x: 20, y: 20), withAttributes: [:])
            }
        }
        try data.write(to: url)
    }
}
