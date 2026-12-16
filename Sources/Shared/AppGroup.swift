import Foundation

enum AppGroup {
    static let id = "group.com.reviewreply.shared"

    /// Shared defaults. Falls back to standard defaults only if the suite cannot be created.
    static var defaults: UserDefaults { UserDefaults(suiteName: id) ?? .standard }

    static var containerURL: URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) }

    enum Key {
        static let tonesSeeded = "com.reviewreply.v2.tonesSeeded"
        static let onboardingComplete = "com.reviewreply.v2.onboardingComplete"
        static let lastFreeReplyDay = "com.reviewreply.v2.lastFreeReplyDay"
        /// One versioned JSON value (see `EntitlementSnapshot`), so readers never see a half-written pair.
        static let entitlement = "com.reviewreply.v2.entitlement"
        /// App-only: ids of consumed drafts whose inbox file could not be deleted yet (see `ShareInbox.consume`).
        static let consumedDrafts = "com.reviewreply.v2.consumedDrafts"
    }
}
