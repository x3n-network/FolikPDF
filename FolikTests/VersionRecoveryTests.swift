import XCTest
import PDFKit
@testable import Folik

@MainActor
final class VersionRecoveryTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)

    private func fixture() throws -> (DocumentLibrary, LibraryDocument) {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400)).pdfData { $0.beginPage() }
        try data.write(to: directory.appendingPathComponent("Draft.pdf"))
        let library = DocumentLibrary(documentsDirectory: directory)
        return (library, try XCTUnwrap(library.documents.first))
    }

    func testRenameCopyRemoveAndPermanentDelete() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (library, item) = try fixture()
        let before = try Data(contentsOf: item.url)
        let session = DocumentSession(item: item)
        session.addInkAnnotation(pageIndex: 0, points: [.zero, CGPoint(x: 30, y: 30)])
        let current = try Data(contentsOf: item.url)
        let renamed = try library.rename(item, to: "Renamed")
        let history = VersionHistory(directory: directory)
        let id = try XCTUnwrap(history.versions(renamed).first?.id)
        let copy = try library.recoverVersion(id, of: renamed)
        XCTAssertNotEqual(copy.id, renamed.id)
        XCTAssertEqual(try Data(contentsOf: copy.url), before)
        XCTAssertEqual(try Data(contentsOf: renamed.url), current)
        XCTAssertTrue(try history.versions(copy).isEmpty)
        library.delete(renamed)
        let deleted = try XCTUnwrap(library.recentlyDeleted.first)
        try library.permanentlyDelete(deleted)
        XCTAssertFalse(FileManager.default.fileExists(atPath: history.root.appendingPathComponent(item.id.uuidString).path))
        XCTAssertEqual(try Data(contentsOf: copy.url), before)
    }

    func testRetentionAndDeletion() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (_, item) = try fixture()
        let history = VersionHistory(directory: directory)
        for index in 1...8 {
            try history.save(item, encrypted: false, now: Date().addingTimeInterval(120)) {
                let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300 + CGFloat(index), height: 400)).pdfData { $0.beginPage() }
                try data.write(to: item.url, options: .atomic)
            }
        }
        let all = try history.versions(item)
        XCTAssertEqual(all.count, 5)
        let first = try XCTUnwrap(all.first)
        try history.remove(first.id, from: item)
        XCTAssertEqual(try history.versions(item).count, 4)
        XCTAssertThrowsError(try history.data(first.id, from: item))
        try Data("Replacement".utf8).write(to: item.url, options: .atomic)
        XCTAssertTrue(try history.versions(item).isEmpty)
    }

    func testFailureAndEncryption() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (_, item) = try fixture()
        let history = VersionHistory(directory: directory)
        XCTAssertThrowsError(try history.save(item, encrypted: false) { throw CocoaError(.fileWriteUnknown) })
        XCTAssertTrue(try history.versions(item).isEmpty)
        try history.save(item, encrypted: true) {}
        XCTAssertTrue(try history.versions(item).isEmpty)
    }

    func testRapidSavesPreserveOneOriginal() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (_, item) = try fixture()
        let original = try Data(contentsOf: item.url)
        let session = DocumentSession(item: item)
        XCTAssertTrue(session.persistChanges())
        let folder = directory.appendingPathComponent(".folik-versions/" + item.id.uuidString)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        for _ in 0..<4 { session.addInkAnnotation(pageIndex: 0, points: [.zero, CGPoint(x: 40, y: 40)]) }
        XCTAssertNotEqual(try Data(contentsOf: item.url), original)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(files.first)), original)
    }
}
