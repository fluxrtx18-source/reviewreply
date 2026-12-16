import Foundation
import Synchronization
import Testing
@testable import ReviewReply

private final class Gen: ReplyGenerating {
    let state: AIAvailability
    let result: Result<[GeneratedReply], ReplyError>
    let calls = Mutex(0)
    let delay: Duration
    /// Ignores task cancellation, like a generator that finishes anyway.
    let swallowCancel: Bool
    /// Results for successive calls; the last one repeats. Overrides `result`.
    let sequence: [Result<[GeneratedReply], ReplyError>]
    init(state: AIAvailability = .available, delay: Duration = .zero, swallowCancel: Bool = false,
         sequence: [Result<[GeneratedReply], ReplyError>] = [], _ result: Result<[GeneratedReply], ReplyError>) {
        self.state = state; self.result = result; self.delay = delay; self.swallowCancel = swallowCancel; self.sequence = sequence
    }
    func availability() -> AIAvailability { state }
    func generate(_ request: ReplyRequest) async throws -> [GeneratedReply] {
        let n = calls.withLock { $0 += 1; return $0 }
        if delay > .zero { if swallowCancel { try? await Task.sleep(for: delay) } else { try await Task.sleep(for: delay) } }
        if !sequence.isEmpty { return try sequence[min(n, sequence.count) - 1].get() }
        return try result.get()
    }
}

private let tone = ToneSnapshot(id: UUID(), name: "A", emoji: "🙏", instruction: "a")
private let good = GeneratedReply(tone: tone, outcome: .success(text: "Thanks", keyPoints: []))

@MainActor
private struct Harness {
    let defaults = makeDefaults()
    let dir = makeTempDir()
    let flow: ShareFlow
    var inbox: ShareInbox { ShareInbox(directory: dir.appending(path: "ShareInbox"), defaults: makeDefaults()) }

    init(_ gen: Gen, text: String = "Slow service", tonesDirectory: URL? = nil, withInbox: Bool = true,
         language: ReplyLanguage = german) {
        flow = ShareFlow(text: text, generator: gen, defaults: defaults,
                         inbox: withInbox ? ShareInbox(directory: dir.appending(path: "ShareInbox"), defaults: makeDefaults()) : nil,
                         tonesDirectory: tonesDirectory, resolveLanguage: { _ in language })
    }
}

@MainActor
@Suite struct ShareFlowTests {
    @Test func successWritesResultAndUsesFreeReply() async {
        let h = Harness(Gen(.success([good])))
        await h.flow.generate()
        #expect(h.flow.phase == .done)
        let items = h.inbox.pending()
        #expect(items.count == 1 && !items[0].item.isDraft && items[0].item.replies.count == 1)
        #expect(!UsageLimiter(defaults: h.defaults).canGenerate(isPro: false))
    }

    @Test func partialResultCarriesFailedTonesIntoTheInbox() async {
        let bad = ToneSnapshot(id: UUID(), name: "B", emoji: "💼", instruction: "b")
        let h = Harness(Gen(.success([good, GeneratedReply(tone: bad, outcome: .failure(.invalidOutput))])))
        await h.flow.generate()
        #expect(h.flow.phase == .done)
        #expect(h.inbox.pending().first?.item.failedTones == [bad])
    }

    @Test func limitReachedSavesDraftWithoutGenerating() async {
        let gen = Gen(.success([good]))
        let h = Harness(gen)
        UsageLimiter(defaults: h.defaults).recordSuccess()
        await h.flow.generate()
        #expect(h.flow.phase == .limitReached)
        #expect(gen.calls.withLock { $0 } == 0)
        #expect(h.inbox.pending().first?.item.isDraft == true)
    }

    @Test func proIgnoresLimit() async {
        let h = Harness(Gen(.success([good])))
        UsageLimiter(defaults: h.defaults).recordSuccess()
        EntitlementSnapshot(isActive: true, expiration: nil).write(to: h.defaults)
        await h.flow.generate()
        #expect(h.flow.phase == .done)
    }

    @Test func transientFailureSavesDraftAndKeepsFreeReply() async {
        let h = Harness(Gen(.failure(.rateLimited)))
        await h.flow.generate()
        #expect(h.flow.phase == .failed(.rateLimited))
        #expect(h.inbox.pending().first?.item.isDraft == true)
        #expect(UsageLimiter(defaults: h.defaults).canGenerate(isPro: false))
    }

    @Test func userFixableFailureSavesNothing() async {
        let h = Harness(Gen(.failure(.guardrail)))
        await h.flow.generate()
        #expect(h.inbox.pending().isEmpty)
    }

    @Test func unavailableModelSavesDraftWithoutGenerating() async {
        let gen = Gen(state: .deviceNotEligible, .success([good]))
        let h = Harness(gen)
        #expect(h.flow.canGenerate)
        await h.flow.generate()
        #expect(h.flow.phase == .draftSaved)
        #expect(!h.flow.persistenceFailed)
        #expect(gen.calls.withLock { $0 } == 0)
        #expect(h.inbox.pending().first?.item.isDraft == true)
        #expect(UsageLimiter(defaults: h.defaults).canGenerate(isPro: false))
    }

    @Test func inboxWriteFailureIsSurfaced() async {
        let draft = Harness(Gen(state: .deviceNotEligible, .success([good])), withInbox: false)
        await draft.flow.generate()
        #expect(draft.flow.phase == .draftSaved && draft.flow.persistenceFailed)
        let result = Harness(Gen(.success([good])), withInbox: false)
        await result.flow.generate()
        #expect(result.flow.phase == .done && result.flow.persistenceFailed && result.flow.replies.count == 1)
    }

    @Test func emptyTonesSnapshotMeansNoTonesAndKeepsFreeReply() async throws {
        let dir = makeTempDir()
        try TonesSnapshot.write([], in: dir)
        let gen = Gen(.success([good]))
        let h = Harness(gen, tonesDirectory: dir)
        await h.flow.generate()
        #expect(h.flow.phase == .failed(.noTones))
        #expect(gen.calls.withLock { $0 } == 0)
        #expect(UsageLimiter(defaults: h.defaults).canGenerate(isPro: false))
    }

    @Test func platformChangedDuringGenerationDoesNotChangeStoredPlatform() async {
        let h = Harness(Gen(delay: .milliseconds(150), .success([good])))
        h.flow.platform = .google
        let run = Task { await h.flow.generate() }
        try? await Task.sleep(for: .milliseconds(40))
        #expect(h.flow.isGenerating)
        h.flow.platform = .yelp
        await run.value
        #expect(h.inbox.pending().first?.item.platformRaw == ReviewPlatform.google.rawValue)
    }

    @Test func fallbackLanguageIsKeptForTheNote() async {
        let h = Harness(Gen(.success([good])), language: ReplyLanguage(code: "tr", isFallback: true))
        await h.flow.generate()
        #expect(h.flow.replyLanguage == ReplyLanguage(code: "tr", isFallback: true))
        let plain = Harness(Gen(.success([good])))
        await plain.flow.generate()
        #expect(plain.flow.replyLanguage?.isFallback == false)
    }

    @Test func textIsCappedAt2000() {
        let h = Harness(Gen(.success([good])), text: String(repeating: "a", count: 2500))
        #expect(h.flow.text.count == 2000)
        h.flow.text = String(repeating: "b", count: 2100)
        #expect(h.flow.text.count == 2000)
    }

    @Test func retryAfterTransientFailureReplacesTheDraftWithTheResult() async {
        let h = Harness(Gen(sequence: [.failure(.rateLimited), .success([good])], .success([good])))
        await h.flow.generate()
        #expect(h.inbox.pending().count == 1 && h.inbox.pending()[0].item.isDraft)
        await h.flow.generate()
        await h.flow.generate() // no-op once done
        let items = h.inbox.pending()
        #expect(items.count == 1 && !items[0].item.isDraft)
    }

    @Test func cancelStopsGenerationAndPersistsNothing() async {
        let h = Harness(Gen(delay: .milliseconds(200), .success([good])))
        h.flow.start()
        try? await Task.sleep(for: .milliseconds(40))
        #expect(h.flow.isGenerating)
        h.flow.cancel()
        try? await Task.sleep(for: .milliseconds(300))
        #expect(h.flow.phase == .failed(.cancelled))
        #expect(h.inbox.pending().isEmpty)
        #expect(UsageLimiter(defaults: h.defaults).canGenerate(isPro: false))
    }

    @Test func cancelBeforePersistenceWinsEvenIfTheGeneratorIgnoresCancellation() async {
        let h = Harness(Gen(delay: .milliseconds(150), swallowCancel: true, .success([good])))
        h.flow.start()
        try? await Task.sleep(for: .milliseconds(40))
        h.flow.cancel()
        try? await Task.sleep(for: .milliseconds(300))
        #expect(h.flow.phase == .failed(.cancelled))
        #expect(h.flow.replies.isEmpty)
        #expect(h.inbox.pending().isEmpty)
        #expect(UsageLimiter(defaults: h.defaults).canGenerate(isPro: false))
    }

    /// C-03 (Share): the free reply is stamped with the day the generation started.
    @Test func freeReplyIsStampedWithStartTimeNotCompletionTime() async {
        let h = Harness(Gen(.success([good])))
        let started = date("2020-06-15T12:00:00Z")
        await h.flow.generate(now: started)
        #expect(h.flow.phase == .done)
        let limiter = UsageLimiter(defaults: h.defaults)
        #expect(!limiter.canGenerate(isPro: false, now: started))
        #expect(limiter.canGenerate(isPro: false, now: started.addingTimeInterval(2 * 86_400)))
    }
}
