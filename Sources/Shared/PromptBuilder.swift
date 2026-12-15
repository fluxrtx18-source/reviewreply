import Foundation

struct ReplyRequest: Sendable {
    var reviewText: String
    var platform: ReviewPlatform
    var customPlatformName: String?
    var starRating: Int?
    var tones: [ToneSnapshot]
    var language: ReplyLanguage
}

struct BuiltPrompt: Equatable, Sendable {
    var tone: ToneSnapshot
    var instructions: String
    var prompt: String
}

/// Pure prompt construction. Instructions stay English (K8); the reply language is set explicitly (K3).
enum PromptBuilder {
    static let reviewTextLimit = 2000
    static let softWordLimit = 100

    static func build(_ request: ReplyRequest, tone: ToneSnapshot) -> BuiltPrompt {
        let lang = request.language
        let instructions = """
        You are an experienced customer-service writer helping a business owner reply to an online review. \
        Be empathetic, specific and never defensive. Write the reply as it will be posted publicly, in the first person. \
        Keep it under \(softWordLimit) words. Never use placeholders such as [Business Name] or [Your Name]. \
        Only use facts stated in the review. Never claim actions the business has not confirmed, such as reviewing footage, \
        issuing a refund, or speaking to staff; offer to look into it or follow up instead. \
        Tone: \(tone.instruction)
        The person's locale is \(lang.code). You MUST respond in \(lang.englishName).
        Also list in keyPoints the main issues or compliments your reply addresses.
        """

        var lines = ["Write a reply to this \(platformHint(request))."]
        if let rating = request.starRating { lines.append("Star rating: \(rating) out of 5.") }
        lines.append("Review:")
        lines.append("\"\"\"")
        lines.append(String(request.reviewText.prefix(reviewTextLimit)))
        lines.append("\"\"\"")
        return BuiltPrompt(tone: tone, instructions: instructions, prompt: lines.joined(separator: "\n"))
    }

    /// One prompt per tone, in the tones' order.
    static func buildAll(_ request: ReplyRequest) -> [BuiltPrompt] {
        request.tones.map { build(request, tone: $0) }
    }

    private static func platformHint(_ request: ReplyRequest) -> String {
        if request.platform == .other, let name = request.customPlatformName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return "\(name) review"
        }
        return request.platform.contextHint
    }
}

/// Output validation (amendment 9): only empty output and `[...]` placeholders force a retry; length is a soft limit.
enum ReplyValidator {
    enum Issue: Equatable { case empty, placeholder }

    static func validate(_ text: String) -> Issue? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return .empty }
        if t.range(of: #"\[[^\]\n]{1,60}\]"#, options: .regularExpression) != nil { return .placeholder }
        return nil
    }

    static func wordCount(_ text: String) -> Int { text.split(whereSeparator: \.isWhitespace).count }

    static func exceedsSoftLimit(_ text: String) -> Bool { wordCount(text) > 120 }
}
