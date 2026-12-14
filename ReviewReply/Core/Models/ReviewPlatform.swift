import Foundation

// MARK: - Review Platform

enum ReviewPlatform: String, CaseIterable, Codable, Identifiable, Sendable {
    case google      = "Google"
    case appStore    = "App Store"
    case yelp        = "Yelp"
    case tripadvisor = "TripAdvisor"
    case other       = "Other"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .google:      return "globe"
        case .appStore:    return "apple.logo"
        case .yelp:        return "star.fill"
        case .tripadvisor: return "airplane.circle.fill"
        case .other:       return "ellipsis.circle.fill"
        }
    }

    /// Describes the platform in the AI prompt context.
    var contextHint: String {
        switch self {
        case .google:      return "Google Business review"
        case .appStore:    return "App Store review"
        case .yelp:        return "Yelp review"
        case .tripadvisor: return "TripAdvisor review"
        case .other:       return "customer review"
        }
    }
}
