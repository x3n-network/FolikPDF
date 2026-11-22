import Testing
import UIKit
@testable import Folik

@MainActor
struct LibraryFolderRecoveryTests {
    @Test func automaticRefreshRetriesFailedMetadataSaveWithoutAnotherPDFChange() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            try? files.removeItem(at: root)
        }

        let sidecar = root.appendingPathComponent(".folik-library.json")
        let originalID = UUID()
        var originalMetadata = LibraryMetadata()
        originalMetadata.documentID = originalID
        originalMetadata.isFavorite = true
        try writePDF(to: root.appendingPathComponent("Existing.pdf"))
        try LibraryOrganization.save(["Existing.pdf": originalMetadata], to: sidecar)
        let library = DocumentLibrary(documentsDirectory: root)
        let added = root.appendingPathComponent("External.pdf")
        try writePDF(to: added)

        // Allow reads but prevent atomic writes of the sidecar in this disposable directory.
        try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        let monitor = Task { await library.monitorFolderWhileActive() }
        defer { monitor.cancel() }

        let discovered = try await eventually { library.documents.first { $0.url.lastPathComponent == "External.pdf" } }
        #expect(try LibraryOrganization.load(from: sidecar) == ["Existing.pdf": originalMetadata])
        #expect(library.errorMessage == nil)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)

        let persisted = try await eventually {
            try LibraryOrganization.load(from: sidecar)["External.pdf"]?.documentID
        }
        #expect(persisted == discovered.id)
        #expect(try LibraryOrganization.load(from: sidecar)["Existing.pdf"] == originalMetadata)
        #expect(library.organization["External.pdf"]?.documentID == persisted)
    }

    private func eventually<Value>(_ read: () throws -> Value?) async throws -> Value {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(7)
        while clock.now < deadline {
            if let value = try read() { return value }
            try await Task.sleep(for: .milliseconds(50))
        }
        return try #require(try read(), "Expected the monitor to reconcile without another PDF change")
    }

    private func writePDF(to url: URL) throws {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400))
        try renderer.writePDF(to: url) { context in
            context.beginPage()
            NSString(string: "Library recovery fixture").draw(at: CGPoint(x: 20, y: 20), withAttributes: [:])
        }
    }
}
