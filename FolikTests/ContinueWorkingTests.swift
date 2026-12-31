import XCTest
@testable import Folik

@MainActor
final class ContinueWorkingTests: XCTestCase {
    func testHistoryUsesOpenedOrderClampsPagesAndHonorsDismissal() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = ReaderStateStore(defaults: defaults)
        let docs = (0..<4).map { LibraryDocument(url: URL(fileURLWithPath: "/\($0).pdf"), pageCount: 2, fileSize: 100, modifiedAt: Date()) }
        for index in [2, 0, 1] { store.markOpened(docs[index].url, at: Date(timeIntervalSince1970: Double(index + 1))) }
        store.save(ReaderState(pageIndex: 8, layout: .continuous), for: docs[2].url)
        let recent = store.continueWorking(in: docs)
        XCTAssertEqual(recent.map(\.document), [docs[2], docs[1], docs[0]])
        XCTAssertEqual(recent.first?.pageIndex, 1)
        store.dismissResume(for: docs[2].url)
        XCTAssertTrue(store.continueWorking(in: docs).isEmpty)
    }

    func testPinOrderAndUnknownTools() {
        XCTAssertEqual(LibraryTool.pins(from: "templates,unknown,templates,compress"), [.templates, .compress])
        XCTAssertTrue(LibraryTool.pins(from: "").isEmpty)
    }
}
