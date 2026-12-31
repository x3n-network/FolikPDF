import XCTest
@testable import Folik

final class SelectionArchiveTests: XCTestCase {
    func testRoundTrip() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let a = root.appendingPathComponent("Résumé.pdf")
        let b = root.appendingPathComponent("Second.pdf")
        let first = Data(repeating: 7, count: 600_000)
        let second = Data("Second PDF".utf8)
        try first.write(to: a)
        try second.write(to: b)
        try Data("Private".utf8).write(to: root.appendingPathComponent("Other.pdf"))
        XCTAssertThrowsError(try SelectionArchive.stage([a,a]))
        XCTAssertThrowsError(try SelectionArchive.stage([a,root.appendingPathComponent("Missing.pdf")]))
        let url = try SelectionArchive.stage([a,b])
        defer { DocumentExporter.removeExport(at: url) }
        let archive = try OfficePackage(data: Data(contentsOf: url))
        XCTAssertEqual(Set(archive.names), [a.lastPathComponent,b.lastPathComponent])
        XCTAssertEqual(try archive.read(a.lastPathComponent), first)
        XCTAssertEqual(try archive.read(b.lastPathComponent), second)
        XCTAssertEqual(try Data(contentsOf: a), first)
        XCTAssertEqual(try Data(contentsOf: b), second)
        DocumentExporter.removeExport(at: url)
        XCTAssertFalse(fm.fileExists(atPath: url.path))
    }
}
