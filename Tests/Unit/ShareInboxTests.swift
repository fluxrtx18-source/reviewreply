import Testing
import Foundation
import SwiftData
@testable import ReviewReply

private struct RetryGenerator: ReplyGenerating {
    func availability() -> AIAvailability { .available }
    func generate(_ request: ReplyRequest) async throws -> [GeneratedReply] {
        request.tones.map { GeneratedReply(tone: $0, outcome: .success(text: "Retry \($0.name)", keyPoints: [])) }
    }
}

@MainActor
struct ShareInboxTests {
    private func item(draft: Bool = false, at: String = "2026-03-01T10:00:00Z") -> InboxItem {
        InboxItem(id: UUID(), createdAt: date(at), reviewText: "Nice place", platformRaw: "Yelp", customPlatformName: nil,
                  starRating: 4, languageCode: "en",
                  replies: draft ? [] : [.init(toneID: nil, toneName: "Grateful", toneEmoji: "🌟", text: "Thanks!", keyPoints: ["kind"])],
                  isDraft: draft)
    }

    @Test func oldInboxFileWithoutFailedTonesStillDecodes() throws {
        let dir = makeTempDir()
        let id = UUID()
        let json = """
        {"id":"\(id.uuidString)","createdAt":"2026-03-01T10:00:00Z","reviewText":"Nice","platformRaw":"Yelp",
         "replies":[],"isDraft":false}
        """
        try Data(json.utf8).write(to: dir.appending(path: "\(id.uuidString).json"))
        let pending = ShareInbox(directory: dir).pending()
        #expect(pending.count == 1 && pending[0].item.failedTones == nil)
    }

    @Test func importedFailedTonesBecomeFreeRetryAndRetryWorksOnceAtLimit() async throws {
        let toneA = ToneSnapshot(id: UUID(), name: "A", emoji: "🙏", instruction: "a")
        let toneB = ToneSnapshot(id: UUID(), name: "B", emoji: "💼", instruction: "b")
        var a = item()
        a.replies = [.init(toneID: toneA.id, toneName: "A", toneEmoji: "🙏", text: "Thanks", keyPoints: [])]
        a.failedTones = [toneB]
        let inbox = ShareInbox(directory: makeTempDir(), defaults: makeDefaults())
        try inbox.write(a)
        let defaults = makeDefaults()
        let ctx = ModelContext(try DataStore.inMemory(defaults: defaults))
        _ = try inbox.importPending(into: ctx)
        let session = try #require(try ctx.fetch(FetchDescriptor<ReviewSession>()).first)
        #expect(session.pendingFreeRetryTones.map(\.id) == [toneB.id])

        // The Share result already used today's free reply.
        let limiter = UsageLimiter(defaults: defaults)
        limiter.recordSuccess()
        let stamp = defaults.string(forKey: AppGroup.Key.lastFreeReplyDay)
        let flow = ReplyFlow(generator: RetryGenerator(), defaults: defaults, resolveLanguage: { _ in german })
        func retry() async -> ReplyFlow.Output? {
            await flow.generate(reviewText: "", platform: .google, customPlatformName: nil, starRating: nil, tones: [],
                                isPro: false, context: ctx, replacing: session, freeRetry: true)
        }
        #expect(await retry() != nil)
        #expect(session.responses.count == 2 && session.pendingFreeRetryTones.isEmpty)
        #expect(defaults.string(forKey: AppGroup.Key.lastFreeReplyDay) == stamp)
        #expect(await retry() == nil)
        #expect(session.responses.count == 2)
    }

    @Test func writeImportRemovesFiles() throws {
        let inbox = ShareInbox(directory: makeTempDir(), defaults: makeDefaults())
        let a = item()
        try inbox.write(a)
        let ctx = ModelContext(try DataStore.inMemory(defaults: makeDefaults()))
        let result = try inbox.importPending(into: ctx)
        #expect(result.imported == 1)
        #expect(inbox.pending().isEmpty)
        let sessions = try ctx.fetch(FetchDescriptor<ReviewSession>())
        #expect(sessions.count == 1)
        #expect(sessions[0].id == a.id)
        #expect(sessions[0].platform == .yelp)
        #expect(sessions[0].responses.map(\.responseText) == ["Thanks!"])
    }

    @Test func importedRepliesKeepTheirOrder() throws {
        let inbox = ShareInbox(directory: makeTempDir(), defaults: makeDefaults())
        var a = item()
        a.replies = ["A", "B", "C"].map { .init(toneID: UUID(), toneName: $0, toneEmoji: "🙂", text: "Reply \($0)", keyPoints: []) }
        try inbox.write(a)
        let ctx = ModelContext(try DataStore.inMemory(defaults: makeDefaults()))
        _ = try inbox.importPending(into: ctx)
        let responses = try #require(try ctx.fetch(FetchDescriptor<ReviewSession>()).first).responses
        // Responses are shown sorted by createdAt, so equal timestamps would leave the order to the store.
        #expect(Set(responses.map(\.createdAt)).count == 3)
        #expect(responses.sorted { $0.createdAt < $1.createdAt }.map(\.toneName) == ["A", "B", "C"])
    }

    @Test func removeReportsWhetherTheFileIsGone() throws {
        let dir = makeTempDir()
        let inbox = ShareInbox(directory: dir, defaults: makeDefaults())
        let a = item(draft: true)
        try inbox.write(a)
        #expect(inbox.remove(id: UUID()))          // never existed: nothing left behind
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }
        #expect(!inbox.remove(id: a.id))           // cannot delete: the caller must not surface the next draft
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        #expect(inbox.remove(id: a.id))
        #expect(inbox.pending().isEmpty)
    }

    // P2-03: a consumed draft whose file cannot be deleted must not hide newer drafts, now or after relaunch.
    private func lock(_ dir: URL) throws { try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path) }
    private func unlock(_ dir: URL) { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }

    @Test func undeletableConsumedDraftIsSkippedAndTheNextOneSurfaces() throws {
        let dir = makeTempDir(), defaults = makeDefaults()
        let inbox = ShareInbox(directory: dir, defaults: defaults)
        let ctx = ModelContext(try DataStore.inMemory(defaults: makeDefaults()))
        let a = item(draft: true, at: "2026-03-01T10:00:00Z"), b = item(draft: true, at: "2026-03-01T11:00:00Z")
        let c = item(draft: true, at: "2026-03-01T12:00:00Z")
        for d in [c, a, b] { try inbox.write(d) }
        #expect(try inbox.importPending(into: ctx).drafts == [a, b, c])      // oldest first
        try lock(dir); defer { unlock(dir) }
        inbox.consume(id: a.id)                                               // file stays: read-only directory
        #expect(try inbox.importPending(into: ctx).drafts == [b, c])
        // Survives a new instance (relaunch) on the same defaults.
        let relaunched = ShareInbox(directory: dir, defaults: defaults)
        #expect(try relaunched.importPending(into: ctx).drafts == [b, c])
        relaunched.consume(id: b.id)
        #expect(try relaunched.importPending(into: ctx).drafts == [c])
        // Gone-file ids leave the list: after the directory is writable again the next import deletes them.
        unlock(dir)
        #expect(try relaunched.importPending(into: ctx).drafts == [c])
        #expect(relaunched.pending().map(\.item.id) == [c.id])
        #expect((defaults.stringArray(forKey: AppGroup.Key.consumedDrafts) ?? []).isEmpty)
    }

    // Codex r2: an unreadable directory is not proof the file is gone; the consumed record must survive it.
    @Test func consumedRecordSurvivesATemporarilyUnreadableDirectory() throws {
        let dir = makeTempDir(), defaults = makeDefaults()
        let inbox = ShareInbox(directory: dir, defaults: defaults)
        let ctx = ModelContext(try DataStore.inMemory(defaults: makeDefaults()))
        let a = item(draft: true, at: "2026-03-01T10:00:00Z"), b = item(draft: true, at: "2026-03-01T11:00:00Z")
        for d in [a, b] { try inbox.write(d) }
        try lock(dir); defer { unlock(dir) }
        inbox.consume(id: a.id)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: dir.path)
        _ = try inbox.importPending(into: ctx)
        #expect(defaults.stringArray(forKey: AppGroup.Key.consumedDrafts) == [a.id.uuidString])
        try lock(dir)
        #expect(try inbox.importPending(into: ctx).drafts == [b])
    }

    @Test func deletableConsumedDraftLeavesNoSkipEntry() throws {
        let defaults = makeDefaults()
        let inbox = ShareInbox(directory: makeTempDir(), defaults: defaults)
        let a = item(draft: true)
        try inbox.write(a)
        inbox.consume(id: a.id)
        #expect(inbox.pending().isEmpty)
        #expect((defaults.stringArray(forKey: AppGroup.Key.consumedDrafts) ?? []).isEmpty)
    }

    // Codex r1: no cap, so many undeletable consumed drafts never come back, even after relaunch.
    @Test func manyUndeletableConsumedDraftsNeverReappear() throws {
        let defaults = makeDefaults(), dir = makeTempDir()
        let inbox = ShareInbox(directory: dir, defaults: defaults)
        let ctx = ModelContext(try DataStore.inMemory(defaults: makeDefaults()))
        let items = (0..<60).map { i in item(draft: true, at: String(format: "2026-03-01T10:%02d:00Z", i)) }
        let last = item(draft: true, at: "2026-03-01T12:00:00Z")
        for d in items + [last] { try inbox.write(d) }
        try lock(dir); defer { unlock(dir) }
        for d in items { inbox.consume(id: d.id) }
        #expect(try inbox.importPending(into: ctx).drafts == [last])
        #expect(try ShareInbox(directory: dir, defaults: defaults).importPending(into: ctx).drafts == [last])
        #expect(defaults.stringArray(forKey: AppGroup.Key.consumedDrafts)?.count == 60)
    }

    // P2-02: the language the failed tones failed in is recorded per tone on import.
    @Test func importRecordsTheFailureLanguageSoALaterRegenerateCannotChangeIt() throws {
        let toneB = ToneSnapshot(id: UUID(), name: "B", emoji: "💼", instruction: "b")
        var a = item()
        a.languageCode = "en"
        a.failedTones = [toneB]
        let inbox = ShareInbox(directory: makeTempDir(), defaults: makeDefaults())
        try inbox.write(a)
        let ctx = ModelContext(try DataStore.inMemory(defaults: makeDefaults()))
        _ = try inbox.importPending(into: ctx)
        let session = try #require(try ctx.fetch(FetchDescriptor<ReviewSession>()).first)
        session.languageCode = "de"                                          // what a later regenerate does
        #expect(session.freeRetryLanguage(for: toneB) == "en")
    }

    @Test func oldInboxFileWithLanguageAndFailedTonesDecodesWithoutNewFields() throws {
        let dir = makeTempDir()
        let id = UUID()
        let json = """
        {"id":"\(id.uuidString)","createdAt":"2026-03-01T10:00:00Z","reviewText":"Nice","platformRaw":"Yelp","languageCode":"en",
         "replies":[],"isDraft":false,"failedTones":[{"id":"\(UUID().uuidString)","name":"B","emoji":"x","instruction":"b"}]}
        """
        try Data(json.utf8).write(to: dir.appending(path: "\(id.uuidString).json"))
        let pending = ShareInbox(directory: dir).pending()
        #expect(pending.count == 1 && pending[0].item.languageCode == "en" && pending[0].item.failedTones?.count == 1)
    }

    @Test func malformedFileIsSkipped() throws {
        let dir = makeTempDir()
        let inbox = ShareInbox(directory: dir, defaults: makeDefaults())
        try Data("{broken".utf8).write(to: dir.appending(path: "junk.json"))
        try inbox.write(item())
        let ctx = ModelContext(try DataStore.inMemory(defaults: makeDefaults()))
        #expect(try inbox.importPending(into: ctx).imported == 1)
        #expect(FileManager.default.fileExists(atPath: dir.appending(path: "junk.json").path))
    }

    @Test func reimportDoesNotDuplicate() throws {
        let inbox = ShareInbox(directory: makeTempDir(), defaults: makeDefaults())
        let a = item()
        let ctx = ModelContext(try DataStore.inMemory(defaults: makeDefaults()))
        try inbox.write(a)
        _ = try inbox.importPending(into: ctx)
        try inbox.write(a) // e.g. file survived a crash after save
        #expect(try inbox.importPending(into: ctx).imported == 0)
        #expect(try ctx.fetchCount(FetchDescriptor<ReviewSession>()) == 1)
        #expect(inbox.pending().isEmpty)
    }

    @Test func draftsStayAndAreReturned() throws {
        let inbox = ShareInbox(directory: makeTempDir(), defaults: makeDefaults())
        let d = item(draft: true)
        try inbox.write(d)
        let ctx = ModelContext(try DataStore.inMemory(defaults: makeDefaults()))
        let result = try inbox.importPending(into: ctx)
        #expect(result.imported == 0)
        #expect(result.drafts == [d])
        #expect(inbox.pending().count == 1)
        inbox.remove(id: d.id)
        #expect(inbox.pending().isEmpty)
    }

    /// D-04: the app re-imports after each draft is consumed, so every draft surfaces, oldest first, one at a time.
    @Test func everyDraftSurfacesOldestFirstAfterEachIsConsumed() throws {
        let inbox = ShareInbox(directory: makeTempDir(), defaults: makeDefaults())
        let ctx = ModelContext(try DataStore.inMemory(defaults: makeDefaults()))
        let a = item(draft: true, at: "2026-03-01T10:00:00Z"), b = item(draft: true, at: "2026-03-01T11:00:00Z")
        try inbox.write(b); try inbox.write(a)
        #expect(try inbox.importPending(into: ctx).drafts.first == a)
        // While A is pending B is behind it; consuming A (ComposeView removes the file) exposes B.
        var own = DraftOwnership()
        own.apply(a.id)
        for id in own.generationEnded(submitted: a.id, saved: true) { inbox.remove(id: id) }
        #expect(try inbox.importPending(into: ctx).drafts == [b])
        own.apply(b.id)
        #expect(own.editorCleared(generating: false) == b.id)
        inbox.remove(id: b.id)
        #expect(try inbox.importPending(into: ctx).drafts.isEmpty)
    }

    @Test func emptyOrMissingDirectory() {
        #expect(ShareInbox(directory: makeTempDir().appending(path: "nope")).pending().isEmpty)
    }

    @Test func resultArrivingBetweenSaveAndCleanupIsNotDeleted() throws {
        let inbox = ShareInbox(directory: makeTempDir(), defaults: makeDefaults())
        try inbox.write(item(at: "2026-03-01T10:00:00Z"))
        let late = item(at: "2026-03-01T10:05:00Z")
        let ctx = ModelContext(try DataStore.inMemory(defaults: makeDefaults()))
        let result = try inbox.importPending(into: ctx, afterSave: { try? inbox.write(late) })
        #expect(result.imported == 1)
        #expect(inbox.pending().map(\.item.id) == [late.id])
        // The next import picks the late item up.
        #expect(try inbox.importPending(into: ctx).imported == 1)
        #expect(inbox.pending().isEmpty)
    }
}
