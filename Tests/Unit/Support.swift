import Foundation
@testable import ReviewReply

func makeDefaults() -> UserDefaults {
    let name = "test-\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    return d
}

func makeTempDir() -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "rr-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func calendar(_ tz: String) -> Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: tz)!
    return c
}

func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

let sampleTone = ToneSnapshot(id: UUID(), name: "Professional", emoji: "💼", instruction: "Be calm.")
let german = ReplyLanguage(code: "de", isFallback: false)

func makeRequest(text: String = "Great food, slow service.", platform: ReviewPlatform = .google, custom: String? = nil,
                 rating: Int? = nil, tones: [ToneSnapshot] = [sampleTone], language: ReplyLanguage = german) -> ReplyRequest {
    ReplyRequest(reviewText: text, platform: platform, customPlatformName: custom, starRating: rating, tones: tones, language: language)
}
