import Foundation
import Observation
import SwiftData

/// Generation flow shared by Compose and Regenerate: checks, generate, persist, free-reply accounting.
@MainActor @Observable
final class ReplyFlow {
    enum Phase: Equatable {
        case idle
        case generating(Int)
        case failed(ReplyError)
        case limitReached
    }

    /// C-01/J9: the "free reply wasn't used" note is true only when this failure was the first, charged attempt.
    /// A free retry runs after the review's own generation already used the day's reply.
    static func showsFreeUnusedNote(for error: ReplyError, isPro: Bool, freeRetry: Bool) -> Bool {
        !isPro && !freeRetry && [.guardrail, .rateLimited, .invalidOutput, .saveFailed].contains(error)
    }

    struct ToneFailure: Identifiable {
        var tone: ToneSnapshot
        var error: ReplyError
        var id: UUID { tone.id }
    }

    struct Output {
        var session: ReviewSession
        var failures: [ToneFailure]
    }

    private(set) var phase: Phase = .idle
    private let generator: any ReplyGenerating
    private let limiter: UsageLimiter
    private let gate: GenerationGate
    private let resolveLanguage: (String) -> ReplyLanguage?

    /// Drops a stale failed card (the review changed, or the model came back). Never touches a running generation.
    func clearFailure(onlyUnavailable: Bool = false) {
        guard case .failed(let e) = phase else { return }
        if onlyUnavailable { guard case .unavailable = e else { return } }
        phase = .idle
    }

    var isGenerating: Bool { if case .generating = phase { true } else { false } }

    init(generator: any ReplyGenerating, defaults: UserDefaults, gate: GenerationGate = GenerationGate(),
         resolveLanguage: @escaping (String) -> ReplyLanguage? = { LanguageSelection.resolve(reviewText: $0) }) {
        self.generator = generator
        self.limiter = UsageLimiter(defaults: defaults)
        self.gate = gate
        self.resolveLanguage = resolveLanguage
    }

    /// `now` is the start time (default argument is read before the model call): the free reply counts for the day it began on.
    /// Returns nil when nothing was saved; `phase` then says why. With `replacing`, the old responses are
    /// deleted in the same save as the new ones (amendment 7), so a failure keeps them. Favorites are never deleted.
    func generate(reviewText: String, platform: ReviewPlatform, customPlatformName: String?, starRating: Int?,
                  tones: [ToneSnapshot], isPro: Bool, context: ModelContext,
                  replacing existing: ReviewSession? = nil, freeRetry: Bool = false,
                  now: Date = .now) async -> Output? {
        guard !isGenerating, gate.enter() else { return nil }
        defer { gate.leave() }
        // A free retry always uses the persisted review's original inputs and stored failed tones, never the caller's.
        var source: ReviewSession?
        if freeRetry {
            guard let id = existing?.id,
                  let live = try? context.fetch(FetchDescriptor<ReviewSession>(predicate: #Predicate { $0.id == id })).first,
                  !live.isDeleted else { return nil }
            source = live
        }
        var tones = tones
        var retryLanguage: String?
        if let source {
            let group = source.nextFreeRetryGroup
            guard !group.tones.isEmpty else { phase = .idle; return nil }
            retryLanguage = group.language
            tones = group.tones
        }
        let reviewText = source?.reviewText ?? reviewText
        let platform = source?.platform ?? platform
        let customPlatformName = source == nil ? customPlatformName : source?.customPlatformName
        let starRating = source == nil ? starRating : source?.starRating
        let text = reviewText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        // Limits are enforced here, not only in the UI, so Retry and Regenerate cannot send over-limit input.
        guard text.count <= PromptBuilder.reviewTextLimit else { phase = .failed(.contextTooLong); return nil }
        guard tones.count <= ToneValidation.maxEnabledTones else { phase = .failed(.tooManyTones); return nil }
        let availability = generator.availability()
        guard availability.isAvailable else { phase = .failed(.unavailable(availability)); return nil }
        guard !tones.isEmpty else { phase = .failed(.noTones); return nil }
        guard freeRetry || limiter.canGenerate(isPro: isPro, now: now) else { phase = .limitReached; return nil }
        // J2: a free retry keeps the language its tones failed in, even if the app language or a regenerate changed it since.
        let stored = retryLanguage.map { ReplyLanguage(code: $0, isFallback: false) }
        guard let language = stored ?? resolveLanguage(text) else { phase = .failed(.unsupportedLanguage); return nil }

        let existingID = existing?.id
        phase = .generating(tones.count)
        let request = ReplyRequest(reviewText: text, platform: platform, customPlatformName: customPlatformName,
                                   starRating: starRating, tones: tones, language: language)
        let replies: [GeneratedReply]
        do { replies = try await generator.generate(request) }
        catch {
            // A cancel is the user's choice, not a failing group: keep the order.
            if freeRetry && !(error is CancellationError) && (error as? ReplyError) != .cancelled { moveBehindOtherPending(tones, of: existingID, context: context) }
            // Same mapping as ShareFlow: a cancelled task is not a bad reply.
            phase = .failed(error is CancellationError ? .cancelled : error as? ReplyError ?? .invalidOutput)
            return nil
        }

        var good: [(tone: ToneSnapshot, text: String, keyPoints: [String])] = []
        var failures: [ToneFailure] = []
        for r in replies {
            switch r.outcome {
            case .success(let t, let k): good.append((r.tone, t, k))
            case .failure(let e): failures.append(ToneFailure(tone: r.tone, error: e))
            }
        }
        guard !good.isEmpty else {
            if freeRetry { moveBehindOtherPending(tones, of: existingID, context: context) }
            phase = .failed(failures.first?.error ?? .invalidOutput); return nil
        }

        let session: ReviewSession
        if let existingID {
            // The session may have been deleted (History swipe) while the model was working: refetch, never touch a stale model.
            let live = try? context.fetch(FetchDescriptor<ReviewSession>(predicate: #Predicate { $0.id == existingID })).first
            guard let live, !live.isDeleted else { phase = .idle; return nil }
            session = live
            // Only tones that got a new reply are replaced; favorites and tones that failed this time stay.
            let renewed = Set(good.map(\.tone.id))
            for old in live.responses where !old.isFavorite && old.toneID.map(renewed.contains) == true { context.delete(old) }
            // Outstanding legacy tones keep the language they failed in before the session language moves on.
            if let old = live.languageCode {
                for t in live.pendingFreeRetryTones where live.freeRetryLanguages[t.id.uuidString] == nil {
                    live.freeRetryLanguages[t.id.uuidString] = old
                }
            }
            // A free retry runs in an older language; it must not move the session's language.
            if !freeRetry { session.languageCode = language.code }
            // A tone leaves the free set once it has a reply, so each gets at most one free success.
            // Outstanding failed tones are kept across regenerations; answered ones drop out. Tones that failed this
            // time go last, so a group that keeps failing cannot block the next language group (J2).
            let succeeded = Set(good.map(\.tone.id)), failedNow = Set(failures.map(\.tone.id))
            let merged = session.freeRetryTones.filter { !succeeded.contains($0.id) && !failedNow.contains($0.id) } + failures.map(\.tone)
            session.freeRetryTones = merged
            for f in failures { session.freeRetryLanguages[f.tone.id.uuidString] = language.code }
            session.freeRetryLanguages = session.freeRetryLanguages.filter { k, _ in merged.contains { $0.id.uuidString == k } }
        } else {
            session = ReviewSession(platform: platform, customPlatformName: customPlatformName, reviewText: text,
                                    starRating: starRating, languageCode: language.code)
            session.freeRetryTones = failures.map(\.tone)
            session.freeRetryLanguages = Dictionary(failures.map { ($0.tone.id.uuidString, language.code) }, uniquingKeysWith: { a, _ in a })
            context.insert(session)
        }
        let base = Date.now
        for (i, g) in good.enumerated() {
            // Offset keeps the tone order when responses are sorted by createdAt.
            let response = SavedResponse(toneID: g.tone.id, toneName: g.tone.name, toneEmoji: g.tone.emoji,
                                         responseText: g.text, keyPoints: g.keyPoints,
                                         createdAt: base.addingTimeInterval(Double(i) * 0.001))
            context.insert(response)
            response.session = session
        }
        do { try context.save() }
        catch { context.rollback(); phase = .failed(.saveFailed); return nil }

        if !isPro && !freeRetry { limiter.recordSuccess(now: now) }
        phase = .idle
        return Output(session: session, failures: failures)
    }

    /// J2: a free retry that saved nothing still moves its tones behind the other pending ones, so a language group
    /// that keeps failing cannot block the next. Only the order changes; nothing is charged.
    private func moveBehindOtherPending(_ tones: [ToneSnapshot], of id: UUID?, context: ModelContext) {
        guard let id, let live = try? context.fetch(FetchDescriptor<ReviewSession>(predicate: #Predicate { $0.id == id })).first,
              !live.isDeleted else { return }
        let ids = Set(tones.map(\.id))
        live.freeRetryTones = live.freeRetryTones.filter { !ids.contains($0.id) } + live.freeRetryTones.filter { ids.contains($0.id) }
        do { try context.save() } catch { context.rollback() }
    }
}

extension ReviewSession {
    /// Tone order first (kept old replies and new ones interleave by tone), creation order within a tone;
    /// replies of tones that no longer exist go last.
    func orderedResponses(toneOrder: [UUID]) -> [SavedResponse] {
        let rank = Dictionary(toneOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        func key(_ r: SavedResponse) -> Int { r.toneID.flatMap { rank[$0] } ?? .max }
        return responses.sorted { (key($0), $0.createdAt) < (key($1), $1.createdAt) }
    }
    /// Language a free retry of this tone must use: where it last failed, else the session's (legacy data).
    func freeRetryLanguage(for tone: ToneSnapshot) -> String? { freeRetryLanguages[tone.id.uuidString] ?? languageCode }
    /// What one free-retry tap sends: the first pending tone's language group, at most the request's tone limit.
    /// Tones that failed in another language, or past the limit, stay pending for the next tap (J2, P2-02). Failures
    /// can pile up across charged regenerates with other tones, so the pending set itself can exceed the limit.
    var nextFreeRetryGroup: (language: String?, tones: [ToneSnapshot]) {
        guard let first = pendingFreeRetryTones.first else { return (nil, []) }
        let code = freeRetryLanguage(for: first)
        return (code, Array(pendingFreeRetryTones.filter { freeRetryLanguage(for: $0) == code }.prefix(ToneValidation.maxEnabledTones)))
    }
    /// Stored failed tones that still have no reply, without duplicates.
    var pendingFreeRetryTones: [ToneSnapshot] {
        let answered = Set(responses.compactMap(\.toneID))
        var seen = Set<UUID>()
        return freeRetryTones.filter { !answered.contains($0.id) && seen.insert($0.id).inserted }
    }
}

/// Navigation value for the Responses screen. Identity is the session; failures are transient display state.
struct ResponsesRoute: Hashable {
    let session: ReviewSession
    var failures: [ReplyFlow.ToneFailure] = []

    static func == (a: Self, b: Self) -> Bool { a.session.id == b.session.id }
    func hash(into hasher: inout Hasher) { hasher.combine(session.id) }
}
