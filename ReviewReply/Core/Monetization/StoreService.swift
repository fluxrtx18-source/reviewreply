import Foundation
import OSLog
import StoreKit
import Observation

// MARK: - Product IDs

enum StoreProducts {
    static let monthly = "com.reviewreply.monthly"
    static let annual  = "com.reviewreply.annual"
    static let allIDs: Set<String> = [monthly, annual]
}

// MARK: - Store Service (Pure StoreKit 2)

@MainActor
@Observable
final class StoreService {

    static let shared = StoreService()

    // MARK: - Published State

    var products: [Product]              = []
    var isPremium: Bool                  = false
    var purchasedProductIDs: Set<String> = []
    var isLoading: Bool                  = false   // purchase / restore in progress
    var isLoadingProducts: Bool          = true    // true until the first catalog fetch completes

    // MARK: - Init

    private var transactionListener: Task<Void, Never>?
    private let logger = Logger(subsystem: "com.reviewreply", category: "StoreService")

    private init() {
        listenForTransactions()
        // Explicit @MainActor keeps the closure on the right actor (#11).
        Task { @MainActor in await refreshState() }
    }

    // MARK: - Transaction Listener (MUST run from app launch)

    private func listenForTransactions() {
        // @MainActor on the closure prevents Swift 6 data-race warnings when
        // the loop body accesses @MainActor-isolated state (#12).
        transactionListener = Task(priority: .background) { @MainActor [weak self] in
            for await result in Transaction.updates {
                await self?.handle(transactionResult: result)
            }
        }
    }

    // MARK: - Handle Verified / Unverified

    @discardableResult
    private func handle(transactionResult result: VerificationResult<Transaction>) async -> Transaction? {
        switch result {
        case .unverified(let tx, let error):
            logger.warning("Unverified transaction \(tx.id): \(error)")
            return nil
        case .verified(let tx):
            await grantEntitlement(for: tx)
            await tx.finish()
            return tx
        }
    }

    // MARK: - Grant / Revoke

    private func grantEntitlement(for transaction: Transaction) async {
        if transaction.revocationDate != nil {
            // Explicitly revoked — remove immediately.
            purchasedProductIDs.remove(transaction.productID)
        } else {
            // New purchase or renewal — grant access.
            // Expiry + grace-period logic is handled by refreshEntitlements()
            // which uses the subscription status API and runs on every foreground.
            purchasedProductIDs.insert(transaction.productID)
        }
        isPremium = !purchasedProductIDs.isEmpty
        syncPremiumToSharedDefaults()
    }

    /// Write premium status to shared app group so extensions can read it.
    private func syncPremiumToSharedDefaults() {
        let defaults = UserDefaults(suiteName: UserDefaultsKeys.sharedGroupID)
        defaults?.set(isPremium, forKey: "com.reviewreply.isPremium")
    }

    // MARK: - Refresh All State (call on foreground / launch)

    func refreshState() async {
        await loadProducts()
        await refreshEntitlements()
    }

    private func loadProducts() async {
        isLoadingProducts = true
        defer { isLoadingProducts = false }

        do {
            var fetched = try await Product.products(for: StoreProducts.allIDs)

            // Product.products(for:) can return an empty array when StoreKit's
            // underlying daemon hasn't yet processed a freshly activated SKTestSession
            // (inter-process setup is async even though SKTestSession.init is sync).
            // One retry after a short delay is enough to bridge that gap reliably.
            if fetched.isEmpty {
                try? await Task.sleep(for: .milliseconds(600))
                fetched = try await Product.products(for: StoreProducts.allIDs)
            }

            products = fetched.sorted { $0.price < $1.price }
        } catch {
            logger.error("Failed to load products: \(error)")
        }
    }

    func refreshEntitlements() async {
        var ids: Set<String> = []

        // Primary check: subscription status API correctly handles grace period
        // and billing-retry states that raw transaction date comparison misses (#10).
        for id in StoreProducts.allIDs {
            if let product = products.first(where: { $0.id == id }),
               let statuses = try? await product.subscription?.status {
                let entitled = statuses.contains {
                    switch $0.state {
                    case .subscribed, .inGracePeriod: return true
                    default: return false
                    }
                }
                if entitled { ids.insert(id) }
            }
        }

        // Fallback: raw transaction scan when products haven't loaded yet
        // (e.g. first launch race between loadProducts and refreshEntitlements).
        if ids.isEmpty {
            for await result in Transaction.currentEntitlements {
                if case .verified(let tx) = result,
                   tx.revocationDate == nil,
                   tx.expirationDate.map({ $0 > Date() }) ?? true {
                    ids.insert(tx.productID)
                }
            }
        }

        purchasedProductIDs = ids
        isPremium = !ids.isEmpty
        syncPremiumToSharedDefaults()
    }

    // MARK: - Purchase

    /// Returns true if purchase succeeded, false if cancelled/pending.
    func purchase(_ product: Product) async throws -> Bool {
        isLoading = true
        defer { isLoading = false }

        let result = try await product.purchase()

        switch result {
        case .success(let verification):
            let tx = await handle(transactionResult: verification)
            return tx != nil
        case .pending:
            // Ask to Buy / SCA — don't grant yet, will arrive via Transaction.updates
            return false
        case .userCancelled:
            return false
        @unknown default:
            return false
        }
    }

    // MARK: - Restore

    func restorePurchases() async throws {
        try await AppStore.sync()
        await refreshEntitlements()
    }

    // MARK: - Helpers

    var monthlyProduct: Product? { products.first { $0.id == StoreProducts.monthly } }
    var annualProduct: Product?  { products.first { $0.id == StoreProducts.annual } }

    /// Computed annual savings string like "Save 50%"
    var annualSavingsLabel: String? {
        guard let monthly = monthlyProduct, let annual = annualProduct,
              monthly.price > 0 else { return nil }
        let monthlyPerYear = NSDecimalNumber(decimal: monthly.price).multiplying(by: 12)
        let annualPrice = NSDecimalNumber(decimal: annual.price)
        let diff = monthlyPerYear.subtracting(annualPrice)
        let ratio = diff.dividing(by: monthlyPerYear)
        let pct = ratio.doubleValue * 100
        guard pct > 0 else { return nil }
        return "Save \(Int(pct.rounded()))%"
    }
}
