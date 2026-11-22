import Testing
import UIKit
@testable import Folik

@MainActor
struct RefreshLibraryIntentTests {
    @Test func refreshActionReconcilesTheSharedLibraryBeforeReturning() async throws {
        #if targetEnvironment(simulator)
        let library = DocumentLibrary.shared
        let directory = try #require(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
        let url = directory.appendingPathComponent("Refresh Action \(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: url) }

        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400))
        try renderer.writePDF(to: url) { context in
            context.beginPage()
            NSString(string: "Refresh Library fixture").draw(at: CGPoint(x: 20, y: 20), withAttributes: [:])
        }
        #expect(!library.documents.contains { $0.url.lastPathComponent == url.lastPathComponent })

        _ = try await RefreshLibraryIntent().perform()
        #expect(library.documents.contains { $0.url.lastPathComponent == url.lastPathComponent && $0.pageCount == 1 })

        try FileManager.default.removeItem(at: url)
        _ = try await RefreshLibraryIntent().perform()
        #expect(!library.documents.contains { $0.url.lastPathComponent == url.lastPathComponent })
        #endif
    }
}
