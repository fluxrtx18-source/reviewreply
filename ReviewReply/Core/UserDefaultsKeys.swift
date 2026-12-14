import Foundation

// MARK: - UserDefaults Keys

enum UserDefaultsKeys {
    static let onboardingComplete  = "onboardingComplete"
    static let lastFreeReplyDate   = "com.reviewreply.lastFreeReplyDate"
    static let managedPlatforms    = "com.reviewreply.managedPlatforms"
    /// Shared group key used by Keyboard Extension
    static let recentResponsesKey  = "com.reviewreply.recentResponses"
    static let sharedGroupID       = "group.com.reviewreply.shared"
}
