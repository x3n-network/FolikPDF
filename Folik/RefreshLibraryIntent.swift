import AppIntents
import Foundation

struct RefreshLibraryIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh Library"
    static let description = IntentDescription("Check Folik’s folder in Files for added, changed, or removed PDFs.")

    // Background execution is the default on supported versions of iOS and iPadOS.
    @MainActor
    func perform() async throws -> some IntentResult {
        guard await DocumentLibrary.shared.refreshLibrary() else { throw RefreshError() }
        return .result()
    }

    private struct RefreshError: LocalizedError {
        var errorDescription: String? { String(localized: "Folik couldn’t refresh the library. Try again when the device is unlocked.") }
    }
}
