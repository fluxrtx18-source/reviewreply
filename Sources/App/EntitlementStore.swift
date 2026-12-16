import Foundation
import Observation
import StoreKit

/// Purchase and restore failures shown to the user: three catalog messages instead of StoreKit's raw text.
enum StoreFailure: Equatable {
    case network, unavailable, other

    init(_ error: Error) {
        switch error {
        case is URLError, StoreKitError.networkError: self = .network
        case Product.PurchaseError.purchaseNotAllowed, Product.PurchaseError.productUnavailable,
             StoreKitError.notAvailableInStorefront: self = .unavailable
        default: self = .other
        }
    }

    var message: String {
        switch self {
        case .network: String(localized: "No connection. Check your internet and try again.")
        case .unavailable: String(localized: "This purchase isn't available right now. Try again later.")
        case .other: String(localized: "Something went wrong. Please try again.")
        }
    }
}

/// Pro state, products and purchase flow. The snapshot is mirrored into the App Group for the extension.
@MainActor @Observable
final class EntitlementStore {
    enum LoadState: Equatable { case loading, loaded, failed }
    enum PurchaseState: Equatable { case idle, purchasing, pending, failed(String) }
    enum RestoreState: Equatable { case idle, restoring, restoredPro, nothingToRestore, failed(String) }

    private(set) var snapshot: EntitlementSnapshot
    private(set) var products: [Product] = []
    private(set) var loadState: LoadState = .loading
    private(set) var introEligible: Set<String> = []
    private(set) var purchaseState: PurchaseState = .idle
    private(set) var restoreState: RestoreState = .idle
    /// True once the first `Transaction.currentEntitlements` pass finished; purchases wait for it.
    private(set) var hasReconciled = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let reconciler = SerialReconciler()
    @ObservationIgnored private var updatesTask: Task<Void, Never>?

    var isPro: Bool { snapshot.isPro() }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        self.snapshot = .read(from: defaults)
        updatesTask = Task { [weak self] in
            for await result in Transaction.updates {
                await self?.handle(result)
            }
        }
    }

    deinit { updatesTask?.cancel() }

    /// Launch order: entitlements first (no network wait), then products.
    func start() async {
        await refresh()
        await loadProducts()
    }

    /// Serialized: launch, restore, purchase and transaction updates cannot overwrite each other's newer result.
    func refresh() async {
        await reconciler.run { [self] in await reconcile() }
    }

    private func reconcile() async {
        var inputs: [EntitlementInput] = []
        for await result in Transaction.currentEntitlements {
            guard case .verified(let t) = result, ProductIDs.all.contains(t.productID) else { continue }
            var grace: Date?
            if let status = await t.subscriptionStatus, status.state == .inGracePeriod,
               case .verified(let renewal) = status.renewalInfo {
                grace = renewal.gracePeriodExpirationDate
            }
            inputs.append(EntitlementInput(productID: t.productID, expirationDate: t.expirationDate,
                                           revocationDate: t.revocationDate, graceExpirationDate: grace))
        }
        snapshot = EntitlementMapping.snapshot(from: inputs)
        snapshot.write(to: defaults)
        hasReconciled = true
        purchaseState = Self.purchaseStateAfterReconcile(purchaseState, isPro: isPro)
        if loadState == .loaded { await refreshEligibility() }
    }

    func loadProducts() async {
        loadState = .loading
        do {
            let loaded = try await Product.products(for: ProductIDs.all)
            // Annual first: it is the plan the paywall preselects.
            products = loaded.sorted { $0.id == ProductIDs.annual && $1.id != ProductIDs.annual }
            loadState = products.isEmpty ? .failed : .loaded
            await refreshEligibility()
        } catch {
            loadState = .failed
        }
    }

    /// Eligibility can change with the account or after a purchase, so it is re-read, not cached for the process.
    func refreshEligibility() async {
        var eligible: Set<String> = []
        for p in products where p.subscription?.introductoryOffer != nil {
            if await p.subscription?.isEligibleForIntroOffer == true { eligible.insert(p.id) }
        }
        introEligible = eligible
    }

    func purchase(_ product: Product) async {
        guard hasReconciled, Self.canStartPurchase(purchaseState) else { return }
        purchaseState = .purchasing
        do {
            switch try await product.purchase() {
            case .success(let verification):
                if case .verified(let t) = verification {
                    let ours = await TransactionDelivery.process(productID: t.productID, apply: { await refresh() },
                                                                 finish: { await t.finish() })
                    purchaseState = ours ? .idle : .failed(String(localized: "The purchase could not be verified."))
                } else {
                    purchaseState = .failed(String(localized: "The purchase could not be verified."))
                }
            case .pending:
                purchaseState = .pending
            case .userCancelled:
                purchaseState = .idle
            @unknown default:
                purchaseState = .idle
            }
        } catch {
            purchaseState = .failed(StoreFailure(error).message)
        }
    }

    func restore() async {
        guard restoreState != .restoring else { return }
        restoreState = .restoring
        do {
            try await AppStore.sync()
            await refresh()
            restoreState = isPro ? .restoredPro : .nothingToRestore
        } catch StoreKitError.userCancelled {
            restoreState = .idle
        } catch {
            restoreState = .failed(StoreFailure(error).message)
        }
    }

    /// Clears finished results only; a purchase or restore that is still running keeps its state.
    func resetFeedback() {
        purchaseState = Self.feedbackAfterDismiss(purchaseState)
        restoreState = Self.feedbackAfterDismiss(restoreState)
    }

    /// Pending (Ask to Buy) never blocks a new attempt: a declined request produces no transaction at all.
    nonisolated static func canStartPurchase(_ s: PurchaseState) -> Bool { s != .purchasing }

    /// Approval shows up as an entitlement; otherwise the "Waiting for approval" note stays.
    nonisolated static func purchaseStateAfterReconcile(_ s: PurchaseState, isPro: Bool) -> PurchaseState {
        s == .pending && isPro ? .idle : s
    }

    nonisolated static func feedbackAfterDismiss(_ s: PurchaseState) -> PurchaseState {
        switch s {
        case .purchasing, .pending: s
        case .idle, .failed: .idle
        }
    }

    nonisolated static func feedbackAfterDismiss(_ s: RestoreState) -> RestoreState {
        s == .restoring ? s : .idle
    }

    private func handle(_ result: VerificationResult<Transaction>) async {
        guard case .verified(let t) = result else { return }
        _ = await TransactionDelivery.process(productID: t.productID, apply: { await refresh() },
                                                     finish: { await t.finish() })
    }

    // MARK: Intro offer text

    func introText(for product: Product) -> String? {
        guard introEligible.contains(product.id), let offer = product.subscription?.introductoryOffer else { return nil }
        let period = offer.period.formatted(product.subscriptionPeriodFormatStyle)
        let recurring = recurringText(product)
        switch offer.paymentMode {
        case .freeTrial:
            return String(localized: "\(period.prefix(1).localizedUppercase + period.dropFirst()) free, then \(recurring)")
        default:
            return String(localized: "\(offer.displayPrice) for \(period), then \(recurring)")
        }
    }

    /// True when the shown offer is an eligible free trial (payment starts when the trial ends).
    func hasFreeTrial(_ product: Product) -> Bool {
        Self.isFreeTrial(eligible: introEligible.contains(product.id), mode: product.subscription?.introductoryOffer?.paymentMode)
    }

    /// Only a `.freeTrial` payment mode is called a free trial; pay-as-you-go and pay-up-front are not.
    nonisolated static func isFreeTrial(eligible: Bool, mode: Product.SubscriptionOffer.PaymentMode?) -> Bool {
        eligible && mode == .freeTrial
    }

    /// "59.99 / year"
    func recurringText(_ product: Product) -> String {
        guard let unit = product.subscription?.subscriptionPeriod.unit else { return product.displayPrice }
        return "\(product.displayPrice) / \(unit.formatted(product.subscriptionPeriodUnitFormatStyle).localizedLowercase)"
    }
}
