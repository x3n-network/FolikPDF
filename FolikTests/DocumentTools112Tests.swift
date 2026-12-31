import XCTest
import PDFKit
@testable import Folik

@MainActor final class DocumentTools112Tests: XCTestCase {
    func testTargetAndSavedSnapshot() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Test.pdf")
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 320, height: 400)).pdfData { context in
            context.beginPage()
            ("Sample" as NSString).draw(at: CGPoint(x: 10, y: 10), withAttributes: nil)
        }
        try data.write(to: url)
        let item = LibraryDocument(url: url, pageCount: 1, fileSize: Int64(data.count), modifiedAt: Date())
        try LibraryOrganization.save(["Test.pdf": LibraryMetadata(documentID: item.id)], to: folder.appendingPathComponent(".folik-library.json"))
        let history = VersionHistory(directory: folder)
        try history.snapshot(item, name: "Before signing")
        let version = try XCTUnwrap(history.versions(item).first)
        XCTAssertEqual(version.name, "Before signing")
        XCTAssertThrowsError(try history.renameSnapshot(version.id, of: item, to: "   "))
        XCTAssertThrowsError(try history.renameSnapshot(version.id, of: item, to: String(repeating: "A", count: 81)))
        try history.renameSnapshot(version.id, of: item, to: "  Signed later  ")
        let reopened = try VersionHistory(directory: folder).versions(item)
        XCTAssertEqual(reopened.map(\.id), [version.id])
        XCTAssertEqual(reopened.first?.name, "Signed later")
        XCTAssertEqual(reopened.first?.date, version.date)
        let facts = try DocumentFacts.read(url).summary(filename: "Test.pdf")
        XCTAssertTrue(facts.hasPrefix("Test.pdf\n"))
        XCTAssertTrue(facts.contains("Pages: 1"))
        XCTAssertFalse(facts.contains(folder.path))
        XCTAssertEqual(try history.data(version.id, from: item), data)
        XCTAssertEqual(try PDFCompression.target(data, bytes: data.count).data, data)
        let missed = try PDFCompression.target(data, bytes: 1)
        XCTAssertTrue(missed.resultSummary?.contains("Target not reached") == true)
        XCTAssertEqual(try DocumentFacts.read(url).textPages, 1)
        XCTAssertEqual(try Data(contentsOf: url), data)
        try history.remove(version.id, from: item)
        XCTAssertTrue(try history.versions(item).isEmpty)
    }
}
