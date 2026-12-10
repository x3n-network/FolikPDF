import Foundation
import XCTest
@testable import Folik

@MainActor
final class TipStoreTests: XCTestCase {
    func testLoadSortsByPrice() async {
        let fake = FakeTips()
        let store = TipStore(purchasing: fake)
        XCTAssertEqual(store.availability, .loading)
        XCTAssertEqual(fake.loads, 0)
        await store.load()
        XCTAssertEqual(store.availability, .ready(fake.catalog.reversed()))
    }

    func testLoadFailureAndRetry() async {
        let fake = FakeTips()
        fake.loadFails = true
        let store = TipStore(purchasing: fake)
        await store.load()
        XCTAssertEqual(store.availability, .unavailable)
        fake.loadFails = false
        await store.load()
        XCTAssertEqual(store.availability, .ready(fake.catalog.reversed()))
    }

    func testEmptyAndIncompleteCatalogsAreUnavailable() async {
        let fake = FakeTips()
        let store = TipStore(purchasing: fake)
        fake.catalog.removeLast()
        await store.load()
        XCTAssertEqual(store.availability, .unavailable)
        fake.catalog = []
        await store.load()
        XCTAssertEqual(store.availability, .unavailable)
    }

    func testVerifiedPurchaseFinishesAndThanksWithoutWritingDefaults() async {
        let fake = FakeTips()
        var confirmations = 0
        let store = TipStore(purchasing: fake) { confirmations += 1 }
        fake.result = .verified(fake.transaction(id: 7))
        let defaults = UserDefaults.standard
        let domain = Bundle.main.bundleIdentifier!
        let before = defaults.persistentDomain(forName: domain) ?? [:]
        await store.load()
        await store.purchase(fake.catalog[0])
        XCTAssertEqual(fake.finished, [7])
        XCTAssertEqual(store.notice, .thankYou(.large))
        XCTAssertNil(store.purchasingID)
        XCTAssertEqual(confirmations, 1)
        store.clearNotice()
        XCTAssertNil(store.notice)
        XCTAssertEqual(confirmations, 1)
        XCTAssertEqual((defaults.persistentDomain(forName: domain) ?? [:]) as NSDictionary, before as NSDictionary)
    }

    func testUnverifiedPurchaseDoesNotFinishOrThank() async {
        await assertPurchase(.unverified, notice: .failed)
    }

    func testPendingPurchaseShowsApprovalNotice() async {
        await assertPurchase(.pending, notice: .pending)
    }

    func testCancelledPurchaseReturnsQuietly() async {
        await assertPurchase(.cancelled, notice: nil)
    }

    func testPurchaseErrorShowsShortNotice() async {
        await assertPurchase(.cancelled, throwsError: true, notice: .failed)
    }

    func testDoubleTapCannotStartSecondPurchase() async {
        let fake = FakeTips()
        let store = TipStore(purchasing: fake)
        let started = expectation(description: "Purchase suspended")
        fake.suspendPurchase = { started.fulfill() }
        await store.load()
        let first = Task { await store.purchase(fake.catalog[0]) }
        await fulfillment(of: [started], timeout: 3)
        XCTAssertEqual(store.purchasingID, fake.catalog[0].id)
        await store.purchase(fake.catalog[1])
        XCTAssertEqual(fake.purchases, 1)
        fake.resumePurchase?.resume()
        await first.value
        XCTAssertNil(store.purchasingID)
    }

    func testUnfinishedAndUpdatedTransactionsAreFinishedSilently() async {
        let fake = FakeTips()
        let store = TipStore(purchasing: fake)
        let finishes = expectation(description: "Unfinished and updated tips were finished")
        finishes.expectedFulfillmentCount = 2
        fake.didFinish = { finishes.fulfill() }
        fake.openTransactions = [fake.transaction(id: 10)]
        store.startListening()
        store.startListening()
        fake.stream.continuation.yield(fake.transaction(id: 11))
        await fulfillment(of: [finishes], timeout: 3)
        XCTAssertEqual(Set(fake.finished), [10, 11])
        XCTAssertEqual(fake.loads, 0)
        XCTAssertEqual(fake.listeners, 1)
        XCTAssertNil(store.notice)
    }

    private func assertPurchase(_ result: TipPurchaseResult, throwsError: Bool = false, notice: TipStore.Notice?) async {
        let fake = FakeTips()
        let store = TipStore(purchasing: fake) { XCTFail("Only verified purchases confirm success") }
        fake.result = result
        fake.purchaseFails = throwsError
        await store.load()
        await store.purchase(fake.catalog[0])
        XCTAssertEqual(store.notice, notice)
        XCTAssertNil(store.purchasingID)
        XCTAssertTrue(fake.finished.isEmpty)
    }
}

@MainActor
private final class FakeTips: TipPurchasing {
    enum Failure: Error { case test }

    var catalog = TipTier.allCases.reversed().enumerated().map {
        TipProduct(id: $1.productID, displayName: $1.rawValue, displayPrice: "$\(9 - $0)", price: Decimal(9 - $0))
    }
    var result = TipPurchaseResult.cancelled
    var loadFails = false
    var purchaseFails = false
    var suspendPurchase: (() -> Void)?
    var resumePurchase: CheckedContinuation<Void, Never>?
    var didFinish: (() -> Void)?
    var openTransactions: [VerifiedTip] = []
    let stream = AsyncStream<VerifiedTip>.makeStream()
    var finished: [UInt64] = []
    var loads = 0
    var purchases = 0
    var listeners = 0

    func products() async throws -> [TipProduct] {
        loads += 1
        if loadFails { throw Failure.test }
        return catalog
    }

    func purchase(_ product: TipProduct) async throws -> TipPurchaseResult {
        purchases += 1
        if let suspendPurchase {
            await withCheckedContinuation {
                resumePurchase = $0
                suspendPurchase()
            }
        }
        if purchaseFails { throw Failure.test }
        return result
    }

    func transaction(id: UInt64) -> VerifiedTip {
        VerifiedTip(id: id) { [weak self] in
            self?.finished.append(id)
            self?.didFinish?()
        }
    }

    func unfinished(_ receive: @MainActor (VerifiedTip) async -> Void) async {
        for tip in openTransactions { await receive(tip) }
    }

    func updates(_ receive: @MainActor (VerifiedTip) async -> Void) async {
        listeners += 1
        for await tip in stream.stream { await receive(tip) }
    }
}
