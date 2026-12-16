import Foundation
import SwiftData
import Synchronization
import Testing
@testable import ReviewReply

/// Final class with only Sendable lets, so it is Sendable without unchecked escapes.
private final class FakeGenerator: ReplyGenerating {
    let state: AIAvailability
    let behavior: @Sendable (ReplyRequest) throws -> [GeneratedReply]
    let calls = Mutex(0)

    init(state: AIAvailability = .available, behavior: @escaping @Sendable (ReplyRequest) throws -> [GeneratedReply]) {
        self.state = state
        self.behavior = behavior
    }

    func availability() -> AIAvailability { state }
    func generate(_ request: ReplyRequest) async throws -> [GeneratedReply] {
        calls.withLock { $0 += 1 }
        return try behavior(request)
    }
    var callCount: Int { calls.withLock { $0 } }
}

private func ok(_ tone: ToneSnapshot) -> GeneratedReply {
    GeneratedReply(tone: tone, outcome: .success(text: "Reply \(tone.name)", keyPoints: ["point"]))
}

/// Suspends inside `generate` so a second flow can try to start meanwhile.
private final class SlowGenerator: ReplyGenerating {
    let calls = Mutex(0)
    func availability() -> AIAvailability { .available }
    func generate(_ request: ReplyRequest) async throws -> [GeneratedReply] {
        calls.withLock { $0 += 1 }
        try await Task.sleep(for: .milliseconds(150))
        return request.tones.map(ok)
    }
}

private let toneA = ToneSnapshot(id: UUID(), name: "A", emoji: "🙏", instruction: "a")
private let toneB = ToneSnapshot(id: UUID(), name: "B", emoji: "💼", instruction: "b")
private let toneC = ToneSnapshot(id: UUID(), name: "C", emoji: "🎯", instruction: "c")
private let english = ReplyLanguage(code: "en", isFallback: false)

/// Flow whose language and failing tones the test can change between calls; records every request.
private final class RigState: Sendable {
    let failing = Mutex(Set<UUID>())
    let language = Mutex(english)
    let seen = Mutex<[ReplyRequest]>([])
}

@MainActor
private final class RetryRig {
    let defaults = makeDefaults()
    let context: ModelContext
    let flow: ReplyFlow
    let state = RigState()
    var limiter: UsageLimiter { UsageLimiter(defaults: defaults) }

    init() throws {
        context = ModelContext(try DataStore.inMemory(defaults: defaults))
        let state = state
        let gen = FakeGenerator { req in
            state.seen.withLock { $0.append(req) }
            let bad = state.failing.withLock { $0 }
            return req.tones.map { bad.contains($0.id) ? GeneratedReply(tone: $0, outcome: .failure(.invalidOutput)) : ok($0) }
        }
        flow = ReplyFlow(generator: gen, defaults: defaults, resolveLanguage: { _ in state.language.withLock { $0 } })
    }

    func charged(_ tones: [ToneSnapshot], replacing: ReviewSession? = nil) async -> ReplyFlow.Output? {
        await flow.generate(reviewText: "Too slow.", platform: .google, customPlatformName: nil, starRating: 2,
                            tones: tones, isPro: replacing != nil, context: context, replacing: replacing)
    }
    func freeRetry(_ session: ReviewSession, now: Date = .now) async -> ReplyFlow.Output? {
        await flow.generate(reviewText: "", platform: .google, customPlatformName: nil, starRating: nil, tones: [],
                            isPro: false, context: context, replacing: session, freeRetry: true, now: now)
    }
    func pending(_ s: ReviewSession) -> Set<UUID> { Set(s.pendingFreeRetryTones.map(\.id)) }
}

@MainActor
private struct Harness {
    let defaults = makeDefaults()
    let context: ModelContext
    let generator: FakeGenerator
    let flow: ReplyFlow
    let gate = GenerationGate()
    var gateBusy: Bool { gate.isBusy }
    var limiter: UsageLimiter { UsageLimiter(defaults: defaults) }

    init(_ generator: FakeGenerator) throws {
        context = ModelContext(try DataStore.inMemory(defaults: defaults))
        self.generator = generator
        flow = ReplyFlow(generator: generator, defaults: defaults, gate: gate, resolveLanguage: { _ in german })
    }

    func run(isPro: Bool = false, replacing: ReviewSession? = nil) async -> ReplyFlow.Output? {
        await flow.generate(reviewText: "Great food, slow service.", platform: .google, customPlatformName: nil,
                            starRating: 4, tones: [toneA, toneB], isPro: isPro, context: context, replacing: replacing)
    }

    func sessions() throws -> [ReviewSession] { try context.fetch(FetchDescriptor<ReviewSession>()) }
}

@MainActor
@Suite struct ReplyFlowTests {
    @Test func cancellationIsReportedAsCancelledAndCostsNothing() async throws {
        let h = try Harness(FakeGenerator { _ in throw CancellationError() })
        #expect(await h.run() == nil)
        #expect(h.flow.phase == .failed(.cancelled))
        #expect(h.limiter.canGenerate(isPro: false))
        #expect(try h.sessions().isEmpty)
    }

    @Test func freeRetryOfFailedToneAtLimitIsFreeAndOnce() async throws {
        let failB = Mutex(true)
        let seen = Mutex<[ReplyRequest]>([])
        let h = try Harness(FakeGenerator { req in
            seen.withLock { $0.append(req) }
            let fail = failB.withLock { $0 }
            return req.tones.map { $0.id == toneB.id && fail ? GeneratedReply(tone: $0, outcome: .failure(.invalidOutput)) : ok($0) }
        })
        let first = try #require(await h.run())
        #expect(first.failures.map(\.tone.id) == [toneB.id])
        #expect(first.session.freeRetryTones.map(\.id) == [toneB.id])
        #expect(!h.limiter.canGenerate(isPro: false))
        failB.withLock { $0 = false }
        // At the daily limit the failed tone is retried free. Caller tones and inputs are ignored: only stored ones count.
        let intruder = ToneSnapshot(id: UUID(), name: "X", emoji: "x", instruction: "x")
        let retry = try #require(await h.flow.generate(reviewText: "edited text", platform: .yelp, customPlatformName: "Z",
                                                      starRating: 1, tones: [intruder, toneB, toneB], isPro: false,
                                                      context: h.context, replacing: first.session, freeRetry: true))
        #expect(retry.failures.isEmpty)
        let last = try #require(seen.withLock { $0.last })
        #expect(last.tones.map(\.id) == [toneB.id])
        #expect(last.reviewText == "Great food, slow service.")
        #expect(last.platform == .google && last.starRating == 4 && last.customPlatformName == nil)
        #expect(first.session.responses.count == 2)
        #expect(first.session.pendingFreeRetryTones.isEmpty)
        // Nothing left to retry: no model call, no reply.
        let calls = h.generator.callCount
        #expect(await h.flow.generate(reviewText: "x", platform: .google, customPlatformName: nil, starRating: 4,
                                      tones: [intruder], isPro: false, context: h.context,
                                      replacing: first.session, freeRetry: true) == nil)
        #expect(h.generator.callCount == calls)
        // An ordinary regenerate is still blocked by the limit.
        #expect(await h.run(replacing: first.session) == nil)
        #expect(h.flow.phase == .limitReached)
    }

    @Test func freeRetryKeepsTheOriginalReplyLanguage() async throws {
        let lang = Mutex(ReplyLanguage(code: "en", isFallback: true))
        let failB = Mutex(true)
        let seen = Mutex<[ReplyRequest]>([])
        let defaults = makeDefaults()
        let context = ModelContext(try DataStore.inMemory(defaults: defaults))
        let gen = FakeGenerator { req in
            seen.withLock { $0.append(req) }
            let fail = failB.withLock { $0 }
            return req.tones.map { $0.id == toneB.id && fail ? GeneratedReply(tone: $0, outcome: .failure(.invalidOutput)) : ok($0) }
        }
        let flow = ReplyFlow(generator: gen, defaults: defaults, resolveLanguage: { _ in lang.withLock { $0 } })
        let first = try #require(await flow.generate(reviewText: "Too slow.", platform: .google, customPlatformName: nil,
                                                    starRating: 2, tones: [toneA, toneB], isPro: false, context: context))
        // J2: original inputs unchanged. The app language changes before the retry; the reply language must not.
        lang.withLock { $0 = german }
        failB.withLock { $0 = false }
        _ = try #require(await flow.generate(reviewText: "x", platform: .google, customPlatformName: nil, starRating: nil,
                                             tones: [], isPro: false, context: context, replacing: first.session, freeRetry: true))
        #expect(seen.withLock { $0.last }?.language.code == "en")
        #expect(first.session.languageCode == "en")
    }

    // J2 (owner 2026-12-16): one free SUCCESSFUL reply per failed tone; a technical failure does not use it up.
    @Test func failedFreeRetriesKeepTonesPendingAndNeverCharge() async throws {
        let r = try RetryRig()
        r.state.failing.withLock { $0 = [toneB.id, toneC.id] }
        let first = try #require(await r.charged([toneA, toneB, toneC]))
        let stamp = r.defaults.string(forKey: AppGroup.Key.lastFreeReplyDay)
        #expect(!r.limiter.canGenerate(isPro: false))
        // Retries run on a later day, so a wrong charge would move the stamp and use up that day's review (Codex r1).
        let later = Date.now.addingTimeInterval(2 * 86_400)
        #expect(r.limiter.canGenerate(isPro: false, now: later))
        // Repeated failed retries are allowed: nothing is saved, the tones stay pending, the quota is untouched.
        for _ in 0..<3 {
            #expect(await r.freeRetry(first.session, now: later) == nil)
            #expect(r.flow.phase == .failed(.invalidOutput))
            #expect(r.pending(first.session) == [toneB.id, toneC.id])
            #expect(first.session.responses.count == 1)
            #expect(r.defaults.string(forKey: AppGroup.Key.lastFreeReplyDay) == stamp)
        }
        // Partial retry: B succeeds and leaves, C fails and stays.
        r.state.failing.withLock { $0 = [toneC.id] }
        let partial = try #require(await r.freeRetry(first.session, now: later))
        #expect(partial.failures.map(\.tone.id) == [toneC.id])
        #expect(r.pending(first.session) == [toneC.id])
        #expect(first.session.responses.count == 2)
        #expect(r.state.seen.withLock { $0.last }?.tones.map(\.id) == [toneB.id, toneC.id])
        // C succeeds later; after that no tone is offered and no model call happens.
        r.state.failing.withLock { $0 = [] }
        _ = try #require(await r.freeRetry(first.session, now: later))
        #expect(r.pending(first.session).isEmpty && first.session.responses.count == 3)
        let calls = r.state.seen.withLock { $0.count }
        #expect(await r.freeRetry(first.session, now: later) == nil)
        #expect(r.state.seen.withLock { $0.count } == calls)
        #expect(r.defaults.string(forKey: AppGroup.Key.lastFreeReplyDay) == stamp)
        #expect(r.limiter.canGenerate(isPro: false, now: later))
    }

    // P2-02: the retry language is the one of the charged attempt where the tone last failed.
    @Test func freeRetryUsesTheLanguageWhereTheToneFailedEvenAfterARegenerate() async throws {
        let r = try RetryRig()
        r.state.failing.withLock { $0 = [toneB.id] }
        let first = try #require(await r.charged([toneA, toneB]))                       // en: B fails
        r.state.language.withLock { $0 = german }
        r.state.failing.withLock { $0 = [] }
        _ = try #require(await r.charged([toneA], replacing: first.session))            // de, B not included
        #expect(first.session.languageCode == german.code)
        #expect(r.pending(first.session) == [toneB.id])
        _ = try #require(await r.freeRetry(first.session))
        #expect(r.state.seen.withLock { $0.last }?.language.code == "en")
        #expect(first.session.languageCode == german.code)
    }

    @Test func tonesPendingInDifferentLanguagesRetryInGroups() async throws {
        let r = try RetryRig()
        r.state.failing.withLock { $0 = [toneB.id] }
        let first = try #require(await r.charged([toneA, toneB]))                       // en: B fails
        r.state.language.withLock { $0 = german }
        r.state.failing.withLock { $0 = [toneC.id] }
        _ = try #require(await r.charged([toneA, toneC], replacing: first.session))     // de: C fails
        #expect(r.pending(first.session) == [toneB.id, toneC.id])
        r.state.failing.withLock { $0 = [] }
        // First pending tone (B, en) decides the group; C (de) stays pending and "Try again" stays available.
        _ = try #require(await r.freeRetry(first.session))
        var last = try #require(r.state.seen.withLock { $0.last })
        #expect(last.tones.map(\.id) == [toneB.id] && last.language.code == "en")
        #expect(r.pending(first.session) == [toneC.id])
        _ = try #require(await r.freeRetry(first.session))
        last = try #require(r.state.seen.withLock { $0.last })
        #expect(last.tones.map(\.id) == [toneC.id] && last.language.code == german.code)
        #expect(r.pending(first.session).isEmpty)
    }

    // Codex r1: a language group that keeps failing moves behind the others, so the next tap tries the next group.
    @Test func aGroupThatKeepsFailingDoesNotBlockTheNext() async throws {
        let r = try RetryRig()
        r.state.failing.withLock { $0 = [toneB.id] }
        let first = try #require(await r.charged([toneA, toneB]))                       // en: B fails
        r.state.language.withLock { $0 = german }
        r.state.failing.withLock { $0 = [toneB.id, toneC.id] }
        _ = try #require(await r.charged([toneA, toneC], replacing: first.session))     // de: C fails
        // B keeps failing; the next tap must reach C (de) instead of B again.
        #expect(await r.freeRetry(first.session) == nil)
        #expect(r.state.seen.withLock { $0.last }?.tones.map(\.id) == [toneB.id])
        r.state.failing.withLock { $0 = [toneB.id] }
        let out = try #require(await r.freeRetry(first.session))
        let last = try #require(r.state.seen.withLock { $0.last })
        #expect(last.tones.map(\.id) == [toneC.id] && last.language.code == german.code)
        #expect(out.failures.isEmpty && r.pending(first.session) == [toneB.id])
        // B is still pending in its own language; nothing was charged.
        #expect(first.session.freeRetryLanguage(for: toneB) == "en")
        #expect(await r.freeRetry(first.session) == nil)
        #expect(r.state.seen.withLock { $0.last }?.tones.map(\.id) == [toneB.id])
    }

    // Codex r2: failures from several charged attempts can exceed the tone limit; each tap sends at most five.
    @Test func moreThanFivePendingTonesRetryInBatches() async throws {
        let r = try RetryRig()
        let extra = (0..<8).map { ToneSnapshot(id: UUID(), name: "T\($0)", emoji: "🙂", instruction: "t\($0)") }
        r.state.failing.withLock { $0 = Set(extra.map(\.id)) }
        let first = try #require(await r.charged([toneA] + extra[0..<4]))
        _ = try #require(await r.charged([toneA] + extra[4..<8], replacing: first.session))
        #expect(r.pending(first.session) == Set(extra.map(\.id)))
        r.state.failing.withLock { $0 = [] }
        let one = try #require(await r.freeRetry(first.session))
        #expect(r.state.seen.withLock { $0.last }?.tones.count == ToneValidation.maxEnabledTones && one.failures.isEmpty)
        #expect(r.pending(first.session).count == 3)
        _ = try #require(await r.freeRetry(first.session))
        #expect(r.pending(first.session).isEmpty)
    }

    @Test func tonePendingAgainInALaterChargedAttemptTakesThatLanguage() async throws {
        let r = try RetryRig()
        r.state.failing.withLock { $0 = [toneB.id] }
        let first = try #require(await r.charged([toneA, toneB]))                       // en: B fails
        r.state.language.withLock { $0 = german }
        _ = try #require(await r.charged([toneA, toneB], replacing: first.session))     // de: B fails again
        r.state.failing.withLock { $0 = [] }
        _ = try #require(await r.freeRetry(first.session))
        #expect(r.state.seen.withLock { $0.last }?.language.code == german.code)
    }

    @Test func legacyPendingToneWithoutRecordedLanguageUsesTheSessionLanguage() async throws {
        let r = try RetryRig()
        r.state.failing.withLock { $0 = [toneB.id] }
        let first = try #require(await r.charged([toneA, toneB]))
        first.session.freeRetryLanguages = [:]                                            // data written before the map existed
        r.state.failing.withLock { $0 = [] }
        _ = try #require(await r.freeRetry(first.session))
        #expect(r.state.seen.withLock { $0.last }?.language.code == "en")
    }

    @Test func regenerateKeepsOutstandingFreeRetryTones() async throws {
        let h = try Harness(FakeGenerator { req in
            req.tones.map { $0.id == toneB.id ? GeneratedReply(tone: $0, outcome: .failure(.invalidOutput)) : ok($0) }
        })
        let first = try #require(await h.run(isPro: true))
        // B is turned off, A is regenerated: B's outstanding free retry must survive.
        _ = try #require(await h.flow.generate(reviewText: "x", platform: .google, customPlatformName: nil, starRating: 4,
                                               tones: [toneA], isPro: true, context: h.context, replacing: first.session))
        #expect(first.session.pendingFreeRetryTones.map(\.id) == [toneB.id])
    }

    @Test func freeRetryIgnoresDetachedSessionData() async throws {
        let h = try Harness(FakeGenerator { $0.tones.map(ok) })
        let first = try #require(await h.run())
        // A detached copy with the same id but fabricated retry tones must not grant anything.
        let fake = ReviewSession(id: first.session.id, platform: .google, reviewText: "fake")
        fake.freeRetryTones = [toneA, toneB]
        #expect(await h.flow.generate(reviewText: "x", platform: .google, customPlatformName: nil, starRating: nil,
                                      tones: [], isPro: false, context: h.context, replacing: fake, freeRetry: true) == nil)
        #expect(h.generator.callCount == 1)
    }

    @Test func freeRetryTonesPersistAcrossContexts() async throws {
        let h = try Harness(FakeGenerator { req in
            req.tones.map { $0.id == toneB.id ? GeneratedReply(tone: $0, outcome: .failure(.invalidOutput)) : ok($0) }
        })
        let first = try #require(await h.run())
        let id = first.session.id
        let fresh = ModelContext(h.context.container)
        let reloaded = try #require(try fresh.fetch(FetchDescriptor<ReviewSession>(predicate: #Predicate { $0.id == id })).first)
        #expect(reloaded.pendingFreeRetryTones.map(\.id) == [toneB.id])
    }

    @Test func successSavesSessionAndUsesFreeReply() async throws {
        let h = try Harness(FakeGenerator { $0.tones.map(ok) })
        let out = try #require(await h.run())
        #expect(out.failures.isEmpty)
        #expect(out.session.responses.count == 2)
        #expect(try h.sessions().count == 1)
        #expect(!h.limiter.canGenerate(isPro: false))
        #expect(h.flow.phase == .idle)
    }

    @Test func partialFailureKeepsSessionAndCountsFreeReply() async throws {
        let h = try Harness(FakeGenerator { r in
            [ok(r.tones[0]), GeneratedReply(tone: r.tones[1], outcome: .failure(.guardrail))]
        })
        let out = try #require(await h.run())
        #expect(out.session.responses.count == 1)
        #expect(out.failures.map(\.error) == [.guardrail])
        #expect(!h.limiter.canGenerate(isPro: false))
    }

    @Test func allFailKeepsFreeReply() async throws {
        let h = try Harness(FakeGenerator { _ in throw ReplyError.rateLimited })
        #expect(await h.run() == nil)
        #expect(h.flow.phase == .failed(.rateLimited))
        #expect(try h.sessions().isEmpty)
        #expect(h.limiter.canGenerate(isPro: false))
    }

    @Test func limitReachedBlocksSecondFreeReplyWithoutCallingGenerator() async throws {
        let h = try Harness(FakeGenerator { $0.tones.map(ok) })
        #expect(await h.run() != nil)
        #expect(await h.run() == nil)
        #expect(h.flow.phase == .limitReached)
        #expect(h.generator.callCount == 1)
    }

    @Test func proBypassesLimit() async throws {
        let h = try Harness(FakeGenerator { $0.tones.map(ok) })
        #expect(await h.run(isPro: true) != nil)
        #expect(await h.run(isPro: true) != nil)
        #expect(h.generator.callCount == 2)
    }

    @Test func unavailableModelDoesNotGenerate() async throws {
        let h = try Harness(FakeGenerator(state: .modelNotReady) { $0.tones.map(ok) })
        #expect(await h.run() == nil)
        #expect(h.flow.phase == .failed(.unavailable(.modelNotReady)))
        #expect(h.generator.callCount == 0)
        #expect(h.limiter.canGenerate(isPro: false))
    }

    @Test func regenerateReplacesResponsesInSameSession() async throws {
        let h = try Harness(FakeGenerator { $0.tones.map(ok) })
        let first = try #require(await h.run(isPro: true))
        let oldIDs = Set(first.session.responses.map(\.id))
        let second = try #require(await h.run(isPro: true, replacing: first.session))
        #expect(second.session.id == first.session.id)
        #expect(second.session.responses.count == 2)
        #expect(oldIDs.isDisjoint(with: second.session.responses.map(\.id)))
        #expect(try h.context.fetchCount(FetchDescriptor<SavedResponse>()) == 2)
        #expect(try h.sessions().count == 1)
    }

    @Test func partialRegenerateKeepsFavoritesAndFailedTonesOldReplies() async throws {
        let calls = Mutex(0)
        let h = try Harness(FakeGenerator { r in
            if calls.withLock({ $0 += 1; return $0 }) == 1 { return r.tones.map(ok) }
            return r.tones.map { $0.id == toneB.id ? GeneratedReply(tone: $0, outcome: .failure(.invalidOutput)) : ok($0) }
        })
        let first = try #require(await h.run(isPro: true))
        let oldA = try #require(first.session.responses.first { $0.toneID == toneA.id })
        let oldB = try #require(first.session.responses.first { $0.toneID == toneB.id })
        let out = try #require(await h.run(isPro: true, replacing: first.session))
        // Tone B failed: its old reply stays. Tone A got a new reply: the old one is gone.
        #expect(out.session.responses.contains { $0.id == oldB.id })
        #expect(!out.session.responses.contains { $0.id == oldA.id })
        #expect(out.session.responses.count == 2)
        // A favorite survives even when its tone is regenerated.
        let newA = try #require(out.session.responses.first { $0.toneID == toneA.id })
        newA.isFavorite = true
        let third = try #require(await h.run(isPro: true, replacing: out.session))
        #expect(third.session.responses.contains { $0.id == newA.id })
        #expect(third.session.responses.count == 3)
    }

    @Test func failedRegenerateKeepsOldReplies() async throws {
        let calls = Mutex(0)
        let h = try Harness(FakeGenerator { r in
            if calls.withLock({ $0 += 1; return $0 }) > 1 { throw ReplyError.rateLimited }
            return r.tones.map(ok)
        })
        let first = try #require(await h.run(isPro: true))
        #expect(await h.run(isPro: true, replacing: first.session) == nil)
        #expect(first.session.responses.count == 2)
    }

    @Test func sharedGateStopsSecondFlowFromRacingTheQuota() async throws {
        let defaults = makeDefaults()
        let context = ModelContext(try DataStore.inMemory(defaults: defaults))
        let gen = SlowGenerator()
        let gate = GenerationGate()
        let a = ReplyFlow(generator: gen, defaults: defaults, gate: gate, resolveLanguage: { _ in german })
        let b = ReplyFlow(generator: gen, defaults: defaults, gate: gate, resolveLanguage: { _ in german })
        let first = Task { await a.generate(reviewText: "Slow", platform: .google, customPlatformName: nil, starRating: nil,
                                            tones: [toneA], isPro: false, context: context) != nil }
        try await Task.sleep(for: .milliseconds(40))
        #expect(gate.isBusy)
        #expect(await b.generate(reviewText: "Slow", platform: .google, customPlatformName: nil, starRating: nil,
                                 tones: [toneA], isPro: false, context: context) == nil)
        #expect(await first.value)
        #expect(!gate.isBusy)
        #expect(gen.calls.withLock { $0 } == 1)
        // After the first success the quota check blocks the second flow.
        #expect(await b.generate(reviewText: "Slow", platform: .google, customPlatformName: nil, starRating: nil,
                                 tones: [toneA], isPro: false, context: context) == nil)
        #expect(b.phase == .limitReached)
        #expect(gen.calls.withLock { $0 } == 1)
    }

    @Test func overLimitInputAndTonesAreRejectedInsideGenerate() async throws {
        let h = try Harness(FakeGenerator { $0.tones.map(ok) })
        let long = String(repeating: "a", count: PromptBuilder.reviewTextLimit + 1)
        #expect(await h.flow.generate(reviewText: long, platform: .google, customPlatformName: nil, starRating: nil,
                                      tones: [toneA], isPro: true, context: h.context) == nil)
        #expect(h.flow.phase == .failed(.contextTooLong))
        let many = (0..<(ToneValidation.maxEnabledTones + 1)).map { ToneSnapshot(id: UUID(), name: "T\($0)", emoji: "💼", instruction: "x") }
        #expect(await h.flow.generate(reviewText: "ok", platform: .google, customPlatformName: nil, starRating: nil,
                                      tones: many, isPro: true, context: h.context) == nil)
        #expect(h.flow.phase == .failed(.tooManyTones))
        #expect(h.generator.callCount == 0)
        #expect(!h.gateBusy)
    }
}

@MainActor
@Suite struct RegenerateDeletedSessionTests {
    @Test func sessionDeletedDuringRegenerateAbortsWithoutChargingOrOrphans() async throws {
        let defaults = makeDefaults()
        let context = ModelContext(try DataStore.inMemory(defaults: defaults))
        let session = ReviewSession(platform: .google, reviewText: "Slow")
        context.insert(session)
        try context.save()
        let flow = ReplyFlow(generator: SlowGenerator(), defaults: defaults, resolveLanguage: { _ in german })
        let run = Task { await flow.generate(reviewText: "Slow", platform: .google, customPlatformName: nil, starRating: nil,
                                             tones: [toneA], isPro: false, context: context, replacing: session) != nil }
        try await Task.sleep(for: .milliseconds(40))
        context.delete(session)
        try context.save()
        #expect(await run.value == false)
        #expect(try context.fetchCount(FetchDescriptor<SavedResponse>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<ReviewSession>()) == 0)
        #expect(UsageLimiter(defaults: defaults).canGenerate(isPro: false))
        #expect(flow.phase == .idle)
    }
}

@MainActor
@Suite struct FlowEdgeTests {
    /// C-03: the free reply is stamped with the day the generation started, not the day it finished.
    @Test func freeReplyIsStampedWithStartTimeNotCompletionTime() async throws {
        let h = try Harness(FakeGenerator { $0.tones.map(ok) })
        let started = date("2020-06-15T12:00:00Z")
        #expect(await h.flow.generate(reviewText: "Slow", platform: .google, customPlatformName: nil, starRating: nil,
                                      tones: [toneA], isPro: false, context: h.context, now: started) != nil)
        #expect(!h.limiter.canGenerate(isPro: false, now: started))
        #expect(h.limiter.canGenerate(isPro: false, now: started.addingTimeInterval(2 * 86_400)))
    }

    /// A-07: kept old replies and new replies follow the tone order, not the creation order.
    @Test func orderedResponsesFollowToneOrderAfterPartialRegenerate() async throws {
        let calls = Mutex(0)
        let h = try Harness(FakeGenerator { r in
            if calls.withLock({ $0 += 1; return $0 }) == 1 { return r.tones.map(ok) }
            return r.tones.map { $0.id == toneB.id ? GeneratedReply(tone: $0, outcome: .failure(.invalidOutput)) : ok($0) }
        })
        let first = try #require(await h.run(isPro: true))
        let out = try #require(await h.run(isPro: true, replacing: first.session))
        // The old B reply is older than the new A reply, so creation order is B, A.
        #expect(out.session.responses.sorted { $0.createdAt < $1.createdAt }.map(\.toneID) == [toneB.id, toneA.id])
        #expect(out.session.orderedResponses(toneOrder: [toneA.id, toneB.id]).map(\.toneID) == [toneA.id, toneB.id])
        // Replies of tones that no longer exist go last, in creation order.
        #expect(out.session.orderedResponses(toneOrder: [toneB.id]).map(\.toneID) == [toneB.id, toneA.id])
    }

    /// A-08 / B-02: a failed card can be dropped; other phases are untouched.
    @Test func clearFailureResetsFailedPhaseOnly() async throws {
        let h = try Harness(FakeGenerator(state: .modelNotReady) { $0.tones.map(ok) })
        _ = await h.run()
        #expect(h.flow.phase == .failed(.unavailable(.modelNotReady)))
        h.flow.clearFailure()
        #expect(h.flow.phase == .idle)
        _ = await h.run(isPro: true)
        h.flow.clearFailure(onlyUnavailable: true)
        #expect(h.flow.phase == .idle)
    }

    @Test func clearFailureOnlyUnavailableKeepsOtherErrors() async throws {
        let h = try Harness(FakeGenerator { _ in throw ReplyError.rateLimited })
        _ = await h.run()
        h.flow.clearFailure(onlyUnavailable: true)
        #expect(h.flow.phase == .failed(.rateLimited))
        h.flow.clearFailure()
        #expect(h.flow.phase == .idle)
    }

    /// C-01: "Your free generation wasn't used." is only true for a failure of the day's first (charged) attempt.
    @Test func freeUnusedNoteIsHiddenOnFreeRetryAndForPro() {
        for e in [ReplyError.guardrail, .rateLimited, .invalidOutput, .saveFailed] {
            #expect(ReplyFlow.showsFreeUnusedNote(for: e, isPro: false, freeRetry: false))
            #expect(!ReplyFlow.showsFreeUnusedNote(for: e, isPro: false, freeRetry: true))
            #expect(!ReplyFlow.showsFreeUnusedNote(for: e, isPro: true, freeRetry: false))
        }
        #expect(!ReplyFlow.showsFreeUnusedNote(for: .cancelled, isPro: false, freeRetry: false))
    }
}
