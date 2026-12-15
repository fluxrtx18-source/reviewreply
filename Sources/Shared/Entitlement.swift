import Foundation

enum ProductIDs {
    static let monthly = "com.reviewreply.monthly"
    static let annual = "com.reviewreply.annual"
    static let all: Set<String> = [monthly, annual]
}

/// Pro state shared from the app to the extension. A past expiration means free.
struct EntitlementSnapshot: Equatable, Sendable {
    var isActive: Bool
    var expiration: Date?

    static let free = EntitlementSnapshot(isActive: false, expiration: nil)

    func isPro(now: Date = .now) -> Bool {
        guard isActive else { return false }
        guard let expiration else { return true }
        return expiration > now
    }

    private struct Stored: Codable {
        var version: Int
        var isActive: Bool
        var expiration: Date?
    }
    private static let version = 1

    /// Missing, malformed or unknown-version data is free.
    static func read(from defaults: UserDefaults = AppGroup.defaults) -> EntitlementSnapshot {
        guard let data = defaults.data(forKey: AppGroup.Key.entitlement),
              let stored = try? JSONDecoder().decode(Stored.self, from: data),
              stored.version == version else { return .free }
        return EntitlementSnapshot(isActive: stored.isActive, expiration: stored.expiration)
    }

    func write(to defaults: UserDefaults = AppGroup.defaults) {
        guard let data = try? JSONEncoder().encode(Stored(version: Self.version, isActive: isActive, expiration: expiration)) else { return }
        defaults.set(data, forKey: AppGroup.Key.entitlement)
    }
}

/// What the mapping needs from a StoreKit transaction (plain values so it can be tested).
struct EntitlementInput: Sendable, Equatable {
    var productID: String
    var expirationDate: Date?
    var revocationDate: Date?
    /// Set while the subscription is in its billing grace period; grace counts as Pro.
    var graceExpirationDate: Date?
}

enum EntitlementMapping {
    /// Only our product ids; revoked and expired are free; grace period is Pro until it ends.
    static func snapshot(from inputs: [EntitlementInput], now: Date = .now) -> EntitlementSnapshot {
        var active = false
        var latest: Date?
        var nonExpiring = false
        for i in inputs where ProductIDs.all.contains(i.productID) && i.revocationDate == nil {
            let end = [i.expirationDate, i.graceExpirationDate].compactMap { $0 }.max()
            if let end {
                guard end > now else { continue }
                latest = max(latest ?? end, end)
            } else {
                nonExpiring = true
            }
            active = true
        }
        return EntitlementSnapshot(isActive: active, expiration: nonExpiring ? nil : latest)
    }
}

enum TransactionDelivery {
    /// Our product ids only: deliver (apply and persist the entitlement) first, then `finish`.
    /// A transaction for any other product is not handled and not finished. Returns whether it was ours.
    @MainActor
    static func process(productID: String, apply: () async -> Void, finish: () async -> Void) async -> Bool {
        guard ProductIDs.all.contains(productID) else { return false }
        await apply()
        await finish()
        return true
    }
}

/// Runs `work` one at a time. A request that arrives while it runs makes it run once more afterwards;
/// every caller returns only after a run that started after its request.
@MainActor
final class SerialReconciler {
    private var running: Task<Void, Never>?
    private var rerun = false

    func run(_ work: @escaping @MainActor () async -> Void) async {
        if let running {
            rerun = true
            await running.value
            return
        }
        let task = Task { @MainActor [self] in
            repeat {
                rerun = false
                await work()
            } while rerun
            running = nil
        }
        running = task
        await task.value
    }
}
