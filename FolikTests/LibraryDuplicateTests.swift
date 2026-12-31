import XCTest
@testable import Folik

final class LibraryDuplicateTests: XCTestCase {
    func testEqualLengthsDifferentBytesAndSameBatch() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = (0..<5).map { folder.appendingPathComponent("\($0).pdf") }
        for (url, value) in zip(urls, ["AAA", "BBB", "AAA", "BBB", "CCC"]) {
            try Data(value.utf8).write(to: url)
        }
        let matches = try DuplicateScan.check(existing: [urls[0]], incoming: Array(urls.dropFirst()))
        XCTAssertEqual(matches.duplicateIndices, [1, 2])
        let report = try DuplicateScan.check(existing: urls, incoming: [])
        XCTAssertEqual(report.groups.count, 2)
        XCTAssertEqual(Set(report.groups.flatMap { $0 }), Set(urls.prefix(4)))
        XCTAssertTrue(try DuplicateScan.check(existing: urls, incoming: [urls[0]]).duplicateIndices.isEmpty)
    }
}
