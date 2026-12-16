import Foundation
import SwiftData

@Model
final class ToneConfig {
    @Attribute(.unique) var id: UUID
    var name: String
    var instruction: String
    var emoji: String
    var isEnabled: Bool
    var sortOrder: Int
    var createdAt: Date

    init(id: UUID = UUID(), name: String, instruction: String, emoji: String,
         isEnabled: Bool = true, sortOrder: Int, createdAt: Date = .now) {
        self.id = id
        self.name = name
        self.instruction = instruction
        self.emoji = emoji
        self.isEnabled = isEnabled
        self.sortOrder = sortOrder
        self.createdAt = createdAt
    }
}

@Model
final class ReviewSession {
    @Attribute(.unique) var id: UUID
    var platformRaw: String
    var customPlatformName: String?
    var reviewText: String
    var starRating: Int?
    var languageCode: String?
    var createdAt: Date
    /// J2: tones that failed in the last charged generation of this review; only these can be retried free.
    var freeRetryTones: [ToneSnapshot] = []
    /// Tone id string -> language code of the charged attempt where that tone last failed. A free retry uses it, so a later
    /// regenerate (which changes `languageCode`) cannot change the retry language. Missing entry = legacy, use `languageCode`.
    var freeRetryLanguages: [String: String] = [:]
    @Relationship(deleteRule: .cascade, inverse: \SavedResponse.session)
    var responses: [SavedResponse] = []

    var platform: ReviewPlatform { ReviewPlatform(rawValue: platformRaw) ?? .other }

    init(id: UUID = UUID(), platform: ReviewPlatform, customPlatformName: String? = nil,
         reviewText: String, starRating: Int? = nil, languageCode: String? = nil, createdAt: Date = .now) {
        self.id = id
        self.platformRaw = platform.rawValue
        self.customPlatformName = customPlatformName
        self.reviewText = reviewText
        self.starRating = starRating
        self.languageCode = languageCode
        self.createdAt = createdAt
    }
}

@Model
final class SavedResponse {
    @Attribute(.unique) var id: UUID
    var toneID: UUID?
    var toneName: String
    var toneEmoji: String
    var responseText: String
    var keyPoints: [String]
    var isFavorite: Bool
    var createdAt: Date
    var session: ReviewSession?

    init(id: UUID = UUID(), toneID: UUID?, toneName: String, toneEmoji: String,
         responseText: String, keyPoints: [String], isFavorite: Bool = false, createdAt: Date = .now) {
        self.id = id
        self.toneID = toneID
        self.toneName = toneName
        self.toneEmoji = toneEmoji
        self.responseText = responseText
        self.keyPoints = keyPoints
        self.isFavorite = isFavorite
        self.createdAt = createdAt
    }
}

enum AppSchema {
    static let models: [any PersistentModel.Type] = [ToneConfig.self, ReviewSession.self, SavedResponse.self]
}
