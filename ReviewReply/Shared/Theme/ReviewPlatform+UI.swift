import SwiftUI

extension ReviewPlatform {
    var color: Color {
        switch self {
        case .google:      return Color(hex: "#EA4335")
        case .appStore:    return Color(hex: "#007AFF")
        case .yelp:        return Color(hex: "#D32323")
        case .tripadvisor: return Color(hex: "#34A853")
        case .other:       return Color(.secondaryLabel)
        }
    }
}
