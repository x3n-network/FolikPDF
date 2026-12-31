import XCTest
@testable import Folik

@MainActor final class RatingTests: XCTestCase {
    func testEngagementAndCooldown() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let start = Date(timeIntervalSince1970: 1700000000)
        func day(_ n: Int) -> Date { start.addingTimeInterval(Double(n) * 86400) }
        let usage = RatingUsage(defaults: defaults, now: start)
        for _ in 0..<4 { usage.completed(at: start) }
        XCTAssertFalse(usage.claim(at: day(3)))
        usage.completed(at: day(1))
        XCTAssertFalse(usage.claim(at: day(2)))
        let next = RatingUsage(defaults: defaults, now: day(3))
        XCTAssertFalse(next.claim(at: day(3)))
        next.completed(at: day(3))
        XCTAssertTrue(next.claim(at: day(3)))
        XCTAssertFalse(usage.claim(at: day(3)))
        next.completed(at: day(4))
        XCTAssertFalse(next.claim(at: day(123)))
        for _ in 0..<4 { next.completed(at: day(122)) }
        XCTAssertFalse(next.claim(at: day(122)))
        next.completed(at: day(123))
        XCTAssertTrue(next.claim(at: day(123)))
    }
}
