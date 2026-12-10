import Combine
import Foundation
import StoreKit
import UIKit

struct TipProduct: Identifiable, Equatable {
    let id: String
    let displayName: String
    let displayPrice: String
    let price: Decimal
}

enum TipTier: String, CaseIterable {
    case small, medium, large

    var productID: String { "com.x3nllc.Folik.tip.\(rawValue)" }
}

struct VerifiedTip {
    let id: UInt64
    let finish: () async -> Void
}

enum TipPurchaseResult {
    case verified(VerifiedTip), unverified, pending, cancelled
}

@MainActor
protocol TipPurchasing {
    func products() async throws -> [TipProduct]
    func purchase(_ product: TipProduct) async throws -> TipPurchaseResult
    func unfinished(_ receive: @MainActor (VerifiedTip) async -> Void) async
    func updates(_ receive: @MainActor (VerifiedTip) async -> Void) async
}

@MainActor
final class TipStore: ObservableObject {
    enum Availability: Equatable {
        case loading, ready([TipProduct]), unavailable
    }

    enum Notice: Equatable {
        case pending, thankYou(TipTier), failed

        var thankedTier: TipTier? {
            if case .thankYou(let tier) = self { return tier }
            return nil
        }
    }

    static let shared = makeShared()

    @Published private(set) var availability: Availability = .loading
    @Published private(set) var notice: Notice?
    @Published private(set) var purchasingID: String?

    private let purchasing: any TipPurchasing
    private let confirmSuccess: () -> Void
    private var updatesTask: Task<Void, Never>?
    private var catchUpTask: Task<Void, Never>?
    private var finishing: Set<UInt64> = []
    private var isLoading = false

    init(purchasing: any TipPurchasing, confirmSuccess: @escaping () -> Void = {}) {
        self.purchasing = purchasing
        self.confirmSuccess = confirmSuccess
    }

    deinit {
        updatesTask?.cancel()
        catchUpTask?.cancel()
    }

    // Start at launch and defensively when the section appears. Neither stream presents UI.
    func startListening() {
        guard updatesTask == nil else { return }
        let purchasing = self.purchasing
        updatesTask = Task(priority: .background) { [weak self] in
            await purchasing.updates { await self?.finish($0) }
        }
        catchUpTask = Task(priority: .background) { [weak self] in
            await purchasing.unfinished { await self?.finish($0) }
        }
    }

    func load() async {
        guard !isLoading, purchasingID == nil else { return }
        isLoading = true
        availability = .loading
        defer { isLoading = false }
        do {
            let products = try await purchasing.products()
            try Task.checkCancellation()
            let expected = Set(TipTier.allCases.map(\.productID))
            let found = products.filter { expected.contains($0.id) }
            availability = Set(found.map(\.id)) == expected && found.count == expected.count
                ? .ready(found.sorted { $0.price < $1.price }) : .unavailable
        } catch is CancellationError {
            // A later appearance can restart a load cancelled by SwiftUI.
        } catch {
            availability = .unavailable
        }
    }

    func purchase(_ product: TipProduct) async {
        guard purchasingID == nil, notice?.thankedTier == nil,
              case .ready(let products) = availability, products.contains(product),
              let tier = TipTier.allCases.first(where: { $0.productID == product.id }) else { return }
        purchasingID = product.id
        notice = nil
        defer { purchasingID = nil }
        do {
            switch try await purchasing.purchase(product) {
            case .verified(let transaction):
                await finish(transaction)
                notice = .thankYou(tier)
                confirmSuccess()
            case .unverified: notice = .failed
            case .pending: notice = .pending
            case .cancelled: break
            }
        } catch {
            notice = .failed
        }
    }

    func clearNotice() { notice = nil }

    private func finish(_ transaction: VerifiedTip) async {
        guard finishing.insert(transaction.id).inserted else { return }
        await transaction.finish()
        finishing.remove(transaction.id)
    }

    private static func makeShared() -> TipStore {
        #if DEBUG
        if let fixture = TipFixture.state {
            let store = TipStore(purchasing: TipFixture())
            if fixture != .loading && fixture != .unavailable {
                store.availability = .ready(TipFixture.products)
            }
            if fixture == .unavailable { store.availability = .unavailable }
            if fixture == .pending { store.notice = .pending }
            if fixture == .thankYou { store.notice = .thankYou(TipFixture.tier) }
            return store
        }
        #endif
        return TipStore(purchasing: StoreKitTips()) {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }
}

final class StoreKitTips: TipPurchasing {
    private var catalog: [Product] = []
    private let ids = Set(TipTier.allCases.map(\.productID))

    func products() async throws -> [TipProduct] {
        catalog = try await Product.products(for: ids).filter { $0.type == .consumable }
        return catalog.map {
            TipProduct(id: $0.id, displayName: $0.displayName, displayPrice: $0.displayPrice, price: $0.price)
        }
    }

    func purchase(_ product: TipProduct) async throws -> TipPurchaseResult {
        guard let item = catalog.first(where: { $0.id == product.id }) else { return .unverified }
        switch try await item.purchase() {
        case .success(let result):
            return verifiedTip(result).map(TipPurchaseResult.verified) ?? .unverified
        case .pending: return .pending
        case .userCancelled: return .cancelled
        @unknown default: return .unverified
        }
    }

    func unfinished(_ receive: @MainActor (VerifiedTip) async -> Void) async {
        for await result in Transaction.unfinished {
            if let tip = verifiedTip(result) { await receive(tip) }
        }
    }

    func updates(_ receive: @MainActor (VerifiedTip) async -> Void) async {
        for await result in Transaction.updates {
            if let tip = verifiedTip(result) { await receive(tip) }
        }
    }

    private func verifiedTip(_ result: VerificationResult<Transaction>) -> VerifiedTip? {
        guard case .verified(let transaction) = result,
              transaction.productType == .consumable, ids.contains(transaction.productID) else { return nil }
        return VerifiedTip(id: transaction.id, finish: { await transaction.finish() })
    }
}

#if DEBUG
struct TipFixture: TipPurchasing {
    enum State: String { case ready, loading, unavailable, pending, thankYou }

    static let state = argument("--ui-test-tip-state=").flatMap(State.init(rawValue:))
    static let tier = argument("--ui-test-tip-tier=").flatMap(TipTier.init(rawValue:)) ?? .small
    static let reduceMotion = ProcessInfo.processInfo.arguments.contains("--ui-test-reduce-motion")
    static let freeze = argument("--ui-test-tip-freeze=").flatMap(Double.init).flatMap {
        $0.isFinite ? min(max($0, 0), 1) : nil
    }
    static let products = zip(TipTier.allCases, [("Small Tip", "1.99"), ("Medium Tip", "4.99"), ("Large Tip", "9.99")]).map {
        TipProduct(id: $0.productID, displayName: $1.0, displayPrice: "$\($1.1)", price: Decimal(string: $1.1)!)
    }

    private static func argument(_ prefix: String) -> String? {
        ProcessInfo.processInfo.arguments.first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
    }

    func products() async throws -> [TipProduct] {
        if Self.state == .loading { try await Task.sleep(for: .seconds(3600)) }
        return Self.state == .unavailable ? [] : Self.products
    }

    func purchase(_ product: TipProduct) async throws -> TipPurchaseResult {
        Self.state == .pending ? .pending : .verified(VerifiedTip(id: 1, finish: {}))
    }

    func unfinished(_ receive: @MainActor (VerifiedTip) async -> Void) async {}
    func updates(_ receive: @MainActor (VerifiedTip) async -> Void) async {}
}
#endif
