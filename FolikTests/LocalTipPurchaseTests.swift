import Foundation
import StoreKit
import StoreKitTest
import XCTest
@testable import Folik

@MainActor
final class LocalTipPurchaseTests: XCTestCase {
    func testLocalConsumablePurchase() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FOLIK_RUN_LOCAL_STOREKIT_TEST"] == "1",
                          "Opt in on a simulator with a responsive local StoreKit test service. On Xcode 27.2 / iPhone 17e the local test stalled and required termination.")
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Folik", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.disableDialogs = true
        session.clearTransactions()
        defer { session.clearTransactions() }

        let store = TipStore(purchasing: StoreKitTips())
        await store.load()
        guard case .ready(let products) = store.availability else {
            return XCTFail("The local StoreKit catalog did not load")
        }
        XCTAssertEqual(products.map(\.id), TipTier.allCases.map(\.productID))
        // Use the test service directly; never fall back to an App Store purchase sheet.
        let transaction = try await session.buyProduct(identifier: products[0].id)
        XCTAssertEqual(transaction.environment, .xcode)
        XCTAssertEqual(transaction.productID, products[0].id)
        XCTAssertEqual(session.allTransactions().count, 1)
        await transaction.finish()
    }
}
