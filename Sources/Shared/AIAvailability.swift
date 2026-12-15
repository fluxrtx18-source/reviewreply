import Foundation
import FoundationModels

enum AIAvailability: Equatable, Sendable {
    case available
    case deviceNotEligible
    case appleIntelligenceNotEnabled
    case modelNotReady
    case unknown

    init(_ availability: SystemLanguageModel.Availability) {
        switch availability {
        case .available: self = .available
        case .unavailable(.deviceNotEligible): self = .deviceNotEligible
        case .unavailable(.appleIntelligenceNotEnabled): self = .appleIntelligenceNotEnabled
        case .unavailable(.modelNotReady): self = .modelNotReady
        default: self = .unknown
        }
    }

    /// The single availability source. `SystemLanguageModel` is observable, so views reading this update on change.
    static func current() -> AIAvailability {
        #if DEBUG
        if let override = UserDefaults.standard.string(forKey: "aiState") {
            switch override {
            case "available": return .available
            case "deviceNotEligible": return .deviceNotEligible
            case "notEnabled": return .appleIntelligenceNotEnabled
            case "modelNotReady": return .modelNotReady
            default: break
            }
        }
        #endif
        return AIAvailability(SystemLanguageModel.default.availability)
    }

    var isAvailable: Bool { self == .available }

    var message: String {
        switch self {
        case .available:
            String(localized: "Apple Intelligence is ready.")
        case .deviceNotEligible:
            String(localized: "This device does not support Apple Intelligence, so ReviewReply cannot write replies here. See Apple's list of supported devices.")
        case .appleIntelligenceNotEnabled:
            String(localized: "Apple Intelligence is turned off. Turn it on in Settings > Apple Intelligence & Siri to write replies.")
        case .modelNotReady:
            String(localized: "The Apple Intelligence model is still getting ready. Try again in a few minutes.")
        case .unknown:
            String(localized: "Apple Intelligence is not available right now.")
        }
    }

    var offersCheckAgain: Bool { self == .modelNotReady }
    var linksToDeviceList: Bool { self == .deviceNotEligible }
}
