import Foundation
import FoundationModels

enum ReplyError: Error, Equatable, Sendable {
    case guardrail, contextTooLong, unsupportedLanguage, rateLimited, cancelled
    case unavailable(AIAvailability)
    case noTones, tooManyTones, invalidOutput, saveFailed

    var message: String {
        switch self {
        case .guardrail: String(localized: "Apple Intelligence declined to write a reply to this review. Try editing the review text.")
        case .contextTooLong: String(localized: "This review is too long. Shorten it and try again.")
        case .unsupportedLanguage: String(localized: "Apple Intelligence does not support this review's language yet.")
        case .rateLimited: String(localized: "Apple Intelligence is busy. Wait a moment and try again.")
        case .cancelled: String(localized: "Cancelled.")
        case .unavailable(let a): a.message
        case .noTones: String(localized: "No tones are turned on. Turn one on in Settings.")
        case .tooManyTones: String(localized: "At most \(ToneValidation.maxEnabledTones) tones can be on. Turn some off in Settings.")
        case .invalidOutput: String(localized: "The reply did not come out right. Try again.")
        case .saveFailed: String(localized: "The replies could not be saved. Try again.")
        }
    }

    /// When every tone failed, one error stands for the set. A transient one wins, so the K6 draft is still saved.
    static func dominant(of errors: [ReplyError]) -> ReplyError? {
        errors.first(where: \.isTransient) ?? errors.first
    }

    /// Failures that must not consume the free reply and are not the user's fault to fix by editing (K6 draft case).
    var isTransient: Bool {
        switch self {
        case .rateLimited, .unavailable: true
        default: false
        }
    }
}

struct GeneratedReply: Equatable, Sendable {
    enum Outcome: Equatable, Sendable {
        case success(text: String, keyPoints: [String])
        case failure(ReplyError)
    }
    var tone: ToneSnapshot
    var outcome: Outcome
}

protocol ReplyGenerating: Sendable {
    func availability() -> AIAvailability
    /// Returns one entry per tone, in order. Throws only when nothing can be produced
    /// (no tones, unavailable, or every tone failed: the first error is thrown).
    func generate(_ request: ReplyRequest) async throws -> [GeneratedReply]
}

@Generable
struct GeneratedBody {
    @Guide(description: "The reply text to post publicly.")
    var response: String
    @Guide(description: "The main points the reply addresses.")
    var keyPoints: [String]
}

struct FoundationModelsReplyGenerator: ReplyGenerating {
    func availability() -> AIAvailability { AIAvailability.current() }

    func generate(_ request: ReplyRequest) async throws -> [GeneratedReply] {
        guard !request.tones.isEmpty else { throw ReplyError.noTones }
        let a = availability()
        guard a.isAvailable else { throw ReplyError.unavailable(a) }

        var results: [GeneratedReply] = []
        for built in PromptBuilder.buildAll(request) {
            try Task.checkCancellation()
            results.append(GeneratedReply(tone: built.tone, outcome: await reply(for: built)))
        }
        let errors = results.compactMap { r -> ReplyError? in if case .failure(let e) = r.outcome { e } else { nil } }
        if errors.count == results.count, let e = ReplyError.dominant(of: errors) { throw e }
        return results
    }

    private func reply(for built: BuiltPrompt) async -> GeneratedReply.Outcome {
        for attempt in 0..<2 {
            if Task.isCancelled { return .failure(.cancelled) }
            do {
                let session = LanguageModelSession(instructions: built.instructions)
                let body = try await session.respond(to: built.prompt, generating: GeneratedBody.self).content
                if ReplyValidator.validate(body.response) == nil {
                    return .success(text: body.response.trimmingCharacters(in: .whitespacesAndNewlines), keyPoints: body.keyPoints)
                }
                if attempt == 1 { return .failure(.invalidOutput) }
            } catch {
                return .failure(Self.map(error))
            }
        }
        return .failure(.invalidOutput)
    }

    static func map(_ error: Error) -> ReplyError {
        if error is CancellationError { return .cancelled }
        if #available(iOS 27.0, macOS 27.0, *), let mapped = mapIOS27(error) { return mapped }
        guard let e = error as? LanguageModelSession.GenerationError else { return .unavailable(.unknown) }
        switch e {
        case .exceededContextWindowSize: return .contextTooLong
        case .guardrailViolation, .refusal: return .guardrail
        case .unsupportedLanguageOrLocale: return .unsupportedLanguage
        case .rateLimited, .concurrentRequests: return .rateLimited
        case .assetsUnavailable: return .unavailable(.modelNotReady)
        case .decodingFailure, .unsupportedGuide: return .invalidOutput
        @unknown default: return .unavailable(.unknown)
        }
    }

    /// iOS 27 throws these types instead of `GenerationError` (seen on the iOS 27 SDK runtime: a guardrail hit arrives
    /// as `LanguageModelError`). Without this, every model error read "Apple Intelligence is not available right now".
    @available(iOS 27.0, macOS 27.0, *)
    static func mapIOS27(_ error: Error) -> ReplyError? {
        switch error {
        case let e as LanguageModelError:
            switch e {
            case .contextSizeExceeded: return .contextTooLong
            case .guardrailViolation, .refusal: return .guardrail
            case .unsupportedLanguageOrLocale: return .unsupportedLanguage
            case .rateLimited, .timeout: return .rateLimited
            case .unsupportedGenerationGuide, .unsupportedCapability, .unsupportedTranscriptContent: return .invalidOutput
            @unknown default: return .unavailable(.unknown)
            }
        case let e as LanguageModelSession.Error:
            switch e {
            case .concurrentRequests, .transcriptMutationWhileResponding: return .rateLimited
            @unknown default: return .unavailable(.unknown)
            }
        case is SystemLanguageModel.Error: return .unavailable(.modelNotReady)
        case is GeneratedContent.ParsingError: return .invalidOutput
        default: return nil
        }
    }
}

#if DEBUG
/// Canned replies for previews, UI tests and the simulator. Debug builds only.
struct PreviewReplyGenerator: ReplyGenerating {
    func availability() -> AIAvailability { AIAvailability.current() }

    func generate(_ request: ReplyRequest) async throws -> [GeneratedReply] {
        guard !request.tones.isEmpty else { throw ReplyError.noTones }
        let a = availability()
        guard a.isAvailable else { throw ReplyError.unavailable(a) }
        return request.tones.map {
            let sets = [("40 minutes", Self.screenshotReplies), ("40 dakika", Self.turkishScreenshotReplies)]
            if let set = sets.first(where: { request.reviewText.contains($0.0) })?.1, let sample = set[$0.id.uuidString.suffix(1)] {
                return GeneratedReply(tone: $0, outcome: .success(text: sample.text, keyPoints: sample.points))
            }
            return GeneratedReply(tone: $0, outcome: .success(
                text: "Thank you for your review. We take your feedback seriously and will use it to improve. (\($0.name))",
                keyPoints: ["Acknowledges the feedback", "Offers a next step"]))
        }
    }

    /// Replies for the App Store screenshot reviews (default tone ids end in 1, 2, 3). They only use facts stated in the review.
    private static let screenshotReplies: [Substring: (text: String, points: [String])] = [
        "1": ("Thank you for the kind words about the atmosphere and the pasta. We are sorry you had to wait 40 minutes for your table. That is a long time to wait, and we appreciate you telling us.",
              ["Thanks them for the praise", "Apologizes for the 40-minute wait"]),
        "2": ("Thank you for your review. We are glad you enjoyed the atmosphere and the pasta, and we are sorry about the 40-minute wait for your table. We appreciate your feedback.",
              ["Thanks them for the praise", "Acknowledges the 40-minute wait"]),
        "3": ("Thank you so much for such a thoughtful review! We are delighted you enjoyed the atmosphere and found the pasta excellent. We are sorry about the wait for your table, and we hope to welcome you again.",
              ["Thanks them warmly", "Notes the wait for the table"])
    ]

    private static let turkishScreenshotReplies: [Substring: (text: String, points: [String])] = [
        "1": ("Atmosferi ve makarnayı beğendiğinize sevindik, teşekkür ederiz. Masanız için 40 dakika beklemek zorunda kalmanıza üzüldük. Geri bildiriminiz için teşekkür ederiz.",
              ["Övgü için teşekkür eder", "40 dakikalık bekleme için özür diler"]),
        "2": ("Değerlendirmeniz için teşekkür ederiz. Atmosferi ve makarnayı beğenmenize sevindik. Masanız için 40 dakika beklemenize üzüldük. Geri bildiriminiz bizim için değerli.",
              ["Övgü için teşekkür eder", "40 dakikalık beklemeyi kabul eder"]),
        "3": ("Bu güzel yorum için çok teşekkür ederiz! Atmosferi ve makarnayı beğenmenize çok sevindik. Masanız için beklemenize üzüldük, sizi tekrar ağırlamayı umuyoruz.",
              ["Sıcak bir teşekkür", "Masa beklemesini not eder"])
    ]
}
#endif
