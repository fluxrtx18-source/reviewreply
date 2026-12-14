import Foundation

// MARK: - Daily Free Quota Tracker
// Non-premium users get 1 free reply generation per calendar day.
// Uses shared app group defaults so extensions can enforce the same quota.
//
// Each static member is individually @MainActor because Swift 6 does NOT
// propagate a type-level @MainActor to static members — only instance members.

struct UsageLimiter {

    private static let key = UserDefaultsKeys.lastFreeReplyDate

    /// Shared defaults accessible by app + extensions. Falls back to .standard in tests.
    @MainActor
    private static var defaults: UserDefaults {
        UserDefaults(suiteName: UserDefaultsKeys.sharedGroupID) ?? .standard
    }

    /// True if the user has not yet used their free reply today.
    @MainActor
    static var canUseForFree: Bool {
        guard let last = defaults.object(forKey: key) as? Date else { return true }
        return !Calendar.current.isDateInToday(last)
    }

    /// Call this immediately after a successful free generation.
    @MainActor
    static func recordUsage() {
        defaults.set(Date(), forKey: key)
    }

    /// Undo a recorded usage (call when generation fails so user isn't penalised).
    @MainActor
    static func undoUsage() {
        defaults.removeObject(forKey: key)
    }

    /// The next date/time the free quota resets (midnight of next calendar day).
    @MainActor
    static var nextResetDate: Date? {
        guard let last = defaults.object(forKey: key) as? Date else { return nil }
        return Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: last))
    }

    /// Formatted string like "Resets in 4h 30m"
    @MainActor
    static var resetCountdown: String {
        guard let reset = nextResetDate else { return "" }
        let diff = reset.timeIntervalSince(Date())
        guard diff > 0 else { return "Resets now" }
        let h = Int(diff) / 3600
        let m = (Int(diff) % 3600) / 60
        if h > 0 { return "Resets in \(h)h \(m)m" }
        return "Resets in \(m)m"
    }
}
