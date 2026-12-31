import UIKit
import XCTest
@testable import Folik

@MainActor
final class BatchRenameTests: XCTestCase {
    private func fixture() throws -> DocumentLibrary {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        for name in ["First.pdf", "Second.pdf"] {
            try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 200, height: 200))
                .writePDF(to: root.appendingPathComponent(name)) { context in
                    context.beginPage()
                    (name as NSString).draw(at: .zero, withAttributes: nil)
                }
        }
        return DocumentLibrary(documentsDirectory: root)
    }

    func testInvalidInputsAndLateCollisionLeaveWholeBatchUntouched() throws {
        let library = try fixture()
        let items = library.documents
        for start in ["", "-1", "1.5", "999999999999999999999"] {
            XCTAssertThrowsError(try library.batchRenamePreview(items, name: "A", start: start))
        }
        XCTAssertThrowsError(try library.batchRenamePreview(items, name: "../A", start: "1"))
        XCTAssertThrowsError(try library.batchRenamePreview(items + items, name: "A", start: "1"))
        let plan = try library.batchRenamePreview(items, name: "A", start: "01")
        let blocker = try XCTUnwrap(plan.last).destination
        try Data([42]).write(to: blocker)
        XCTAssertThrowsError(try library.batchRenamePreview(items, name: "a", start: "01"))
        XCTAssertThrowsError(try library.applyBatchRename(plan))
        XCTAssertEqual(try Data(contentsOf: blocker), Data([42]))
        for item in items { XCTAssertTrue(FileManager.default.fileExists(atPath: item.url.path)) }
    }

    func testUndoRefusesOccupiedOriginalAndReplacedSource() throws {
        let library = try fixture()
        let items = library.documents
        let plan = try library.batchRenamePreview(items, name: "A", start: "001")
        try library.applyBatchRename(plan)
        let old = try XCTUnwrap(items.last).url
        try Data([42]).write(to: old)
        XCTAssertThrowsError(try library.undoBatchRename(plan))
        XCTAssertEqual(try Data(contentsOf: old), Data([42]))
        try FileManager.default.removeItem(at: old)
        let replaced = try XCTUnwrap(plan.last).destination
        try Data(contentsOf: replaced).write(to: replaced, options: .atomic)
        XCTAssertThrowsError(try library.undoBatchRename(plan))
        for change in plan { XCTAssertTrue(FileManager.default.fileExists(atPath: change.destination.path)) }
    }

    func testPreviewOrderRenameAndUndoSurviveReload() throws {
        let library = try fixture()
        let items = library.documents.sorted { $0.displayName > $1.displayName }
        let first = try XCTUnwrap(items.first)
        let root = first.url.deletingLastPathComponent()
        let history = VersionHistory(directory: root)
        try history.snapshot(first, name: "Before")
        try library.organize(first, folder: "Work", tags: ["Tax"])
        let bytes = try Data(contentsOf: first.url)
        let plan = try library.batchRenamePreview(items, name: " Invoice.pdf ", start: "009")
        XCTAssertEqual(plan.map { $0.destination.lastPathComponent }, ["Invoice 009.pdf", "Invoice 010.pdf"])
        XCTAssertEqual(try Data(contentsOf: first.url), bytes)
        try library.applyBatchRename(plan)
        let reopened = DocumentLibrary(documentsDirectory: root)
        let renamed = try XCTUnwrap(reopened.document(id: first.id))
        XCTAssertEqual(renamed.displayName, "Invoice 009")
        XCTAssertEqual(reopened.metadata(for: renamed).folder, "Work")
        XCTAssertEqual(try history.versions(renamed).first?.name, "Before")
        try reopened.setFavorite(true, for: [renamed])
        try reopened.undoBatchRename(plan)
        let restored = DocumentLibrary(documentsDirectory: root)
        for item in items { XCTAssertEqual(restored.document(id: item.id)?.url, item.url) }
        XCTAssertTrue(restored.metadata(for: first).isFavorite)
        XCTAssertEqual(restored.metadata(for: first).tags, ["Tax"])
        XCTAssertEqual(try Data(contentsOf: first.url), bytes)
        XCTAssertEqual(try history.versions(first).first?.name, "Before")
    }
}
