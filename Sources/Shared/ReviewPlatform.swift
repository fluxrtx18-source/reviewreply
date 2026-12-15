import Foundation

enum ReviewPlatform: String, CaseIterable, Codable, Identifiable, Sendable {
    case google = "Google"
    case appStore = "App Store"
    case yelp = "Yelp"
    case tripadvisor = "TripAdvisor"
    case other = "Other"

    var id: String { rawValue }

    /// Platform names are brands; only "Other" is translated.
    var displayName: String { self == .other ? String(localized: "Other") : rawValue }

    var icon: String {
        switch self {
        case .google: "globe"
        case .appStore: "apple.logo"
        case .yelp: "star.fill"
        case .tripadvisor: "airplane.circle.fill"
        case .other: "ellipsis.circle.fill"
        }
    }

    /// Description used in the model prompt (English; prompts stay English per K8).
    var contextHint: String {
        switch self {
        case .google: "Google Business review"
        case .appStore: "App Store review"
        case .yelp: "Yelp review"
        case .tripadvisor: "TripAdvisor review"
        case .other: "customer review"
        }
    }
}
