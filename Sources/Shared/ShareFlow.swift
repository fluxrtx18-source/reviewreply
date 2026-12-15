import Foundation
import Observation

/// Share extension logic, without UI and without SwiftData: check, generate, hand the result to the app via the inbox (K6).
@MainActor @Observable
final class ShareFlow {
    enum Phase: Equatable {
        case idle
        case generating(Int)
        case done
        case failed(ReplyError)
        /// Free reply already used today; the review was saved as a draft for the app.
        case limitReached
        /// The model is unavailable; the review was saved as a draft for the app.
        case draftSaved
    }

    var text: String { didSet { if text.count > PromptBuilder.reviewTextLimit { text = String(text.prefix(PromptBuilder.reviewTextLimit)) } } }
    var platform: ReviewPlatform = .google
    private(set) var phase: Phase = .idle
    private(set) var replies: [InboxItem.Reply] = []
    /// Names of tones that failed while others succeeded.
    private(set) var failedToneNames: [String] = []
    /// Set when the inbox write failed, so the view never claims the review or replies were saved.
    private(set) var persistenceFailed = false
    /// Language of the shown replies; `isFallback` drives the "Replied in X" note.
    private(set) var replyLanguage: ReplyLanguage?

    /// One inbox identity per Share operation: retries and the final result replace the same file.
    private let operationID = UUID()
    private var task: Task<Void, Never>?
    private let generator: any ReplyGenerating
    private let limiter: UsageLimiter
    private let defaults: UserDefaults
    private let inbox: ShareInbox?
    private let tonesDirectory: URL?
    private let resolveLanguage: (String) -> ReplyLanguage?

    init(text: String, generator: any ReplyGenerating, defaults: UserDefaults = AppGroup.defaults,
         inbox: ShareInbox? = .default, tonesDirectory: URL? = AppGroup.containerURL,
         resolveLanguage: @escaping (String) -> ReplyLanguage? = { LanguageSelection.resolve(reviewText: $0) }) {
        self.text = String(text.prefix(PromptBuilder.reviewTextLimit))
        self.generator = generator
        self.defaults = defaults
        self.limiter = UsageLimiter(defaults: defaults)
        self.inbox = inbox
        self.tonesDirectory = tonesDirectory
        self.resolveLanguage = resolveLanguage
    }

    var availability: AIAvailability { generator.availability() }
    var isGenerating: Bool { if case .generating = phase { true } else { false } }
    var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Without the model the button still works: it saves the review as a draft for the app.
    var canGenerate: Bool { !trimmedText.isEmpty && !isGenerating && !isFinished }
    /// After a result or a saved draft the operation is over; a second run must not overwrite its inbox file.
    private var isFinished: Bool { phase == .done || phase == .limitReached || phase == .draftSaved }

    /// Starts generation as a task the flow owns, so Cancel can stop it.
    func start() {
        guard canGenerate, task == nil else { return }
        task = Task { await generate(); task = nil }
    }

    /// Stops a running generation; nothing is saved and no free reply is used.
    func cancel() { task?.cancel() }

    func generate() async {
        guard canGenerate else { return }
        let review = trimmedText
        let platform = self.platform // immutable for this request; the picker is disabled while generating
        persistenceFailed = false
        guard availability.isAvailable else {
            persistenceFailed = !saveDraft(review, platform: platform)
            phase = .draftSaved
            return
        }
        let isPro = EntitlementSnapshot.read(from: defaults).isPro()
        let tones = Array(TonesSnapshot.read(from: tonesDirectory).prefix(ToneValidation.maxEnabledTones))
        guard !tones.isEmpty else { phase = .failed(.noTones); return }
        guard limiter.canGenerate(isPro: isPro) else {
            persistenceFailed = !saveDraft(review, platform: platform)
            phase = .limitReached
            return
        }
        guard let language = resolveLanguage(review) else { phase = .failed(.unsupportedLanguage); return }

        phase = .generating(tones.count)
        replies = []
        failedToneNames = []
        replyLanguage = nil
        let request = ReplyRequest(reviewText: review, platform: platform, customPlatformName: nil,
                                   starRating: nil, tones: tones, language: language)
        let results: [GeneratedReply]
        do { results = try await generator.generate(request) }
        catch {
            if error is CancellationError || Task.isCancelled { phase = .failed(.cancelled); return }
            let e = error as? ReplyError ?? .invalidOutput
            if e.isTransient { persistenceFailed = !saveDraft(review, platform: platform) }
            phase = .failed(e)
            return
        }
        for r in results {
            switch r.outcome {
            case .success(let t, let k):
                replies.append(.init(toneID: r.tone.id, toneName: r.tone.name, toneEmoji: r.tone.emoji, text: t, keyPoints: k))
            case .failure: failedToneNames.append(r.tone.name)
            }
        }
        // Cancelled by the user: nothing is persisted and the free reply stays unused.
        guard !Task.isCancelled else { replies = []; phase = .failed(.cancelled); return }
        guard !replies.isEmpty else { phase = .failed(.invalidOutput); return }

        // The replies stay on screen even if the inbox write fails; the view then warns the user to copy them.
        persistenceFailed = !write(InboxItem(id: operationID, createdAt: .now, reviewText: review, platformRaw: platform.rawValue,
                                             customPlatformName: nil, starRating: nil, languageCode: language.code,
                                             replies: replies, isDraft: false))
        // shortcut: failed tones of a Share result are not carried into the inbox, so History offers no free retry (J2) for them; add them to InboxItem in 2.1 if users hit it.
        if !isPro { limiter.recordSuccess() }
        replyLanguage = language
        phase = .done
    }

    @discardableResult
    private func saveDraft(_ review: String, platform: ReviewPlatform) -> Bool {
        write(InboxItem(id: operationID, createdAt: .now, reviewText: review, platformRaw: platform.rawValue,
                        customPlatformName: nil, starRating: nil, languageCode: nil, replies: [], isDraft: true))
    }

    private func write(_ item: InboxItem) -> Bool {
        guard let inbox else { return false }
        do { try inbox.write(item); return true } catch { return false }
    }
}
