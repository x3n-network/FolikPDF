import Foundation
import Observation

// Each window gets its own opportunity. Only counts and dates survive relaunch.
@MainActor @Observable final class RatingUsage {
    private let defaults: UserDefaults
    private let first = "rating.firstUse"
    private let count = "rating.completed"
    private let last = "rating.lastRequest"
    private(set) var opportunity: UUID?

    init(defaults: UserDefaults = .standard, now: Date = .now) {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-test-rating-ready"),
           let fixture = UserDefaults(suiteName: "FolikRatingFixture") {
            fixture.removePersistentDomain(forName: "FolikRatingFixture")
            fixture.set(now.addingTimeInterval(-4 * 86400), forKey: "rating.firstUse")
            fixture.set(4, forKey: "rating.completed")
            self.defaults = fixture
            return
        }
        #endif
        self.defaults = defaults
        if defaults.object(forKey: first) == nil { defaults.set(now, forKey: first) }
    }

    func completed(at now: Date = .now) {
        defaults.set(min(5, defaults.integer(forKey: count) + 1), forKey: count)
        opportunity = eligible(now) ? UUID() : nil
    }

    private func eligible(_ now: Date) -> Bool {
        guard let start = defaults.object(forKey: first) as? Date,
              defaults.integer(forKey: count) >= 5,
              now.timeIntervalSince(start) >= 3 * 86400,
              !Calendar.current.isDate(start, inSameDayAs: now) else { return false }
        guard let previous = defaults.object(forKey: last) as? Date else { return true }
        return now.timeIntervalSince(previous) >= 120 * 86400
    }

    func discard() { opportunity = nil }

    func claim(at now: Date = .now) -> Bool {
        defer { discard() }
        guard opportunity != nil, eligible(now) else { return false }
        // StoreKit doesn't disclose whether a request actually appeared.
        defaults.set(now, forKey: last)
        defaults.set(0, forKey: count)
        return true
    }
}
