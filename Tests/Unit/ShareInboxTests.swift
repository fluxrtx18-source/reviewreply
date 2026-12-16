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
        let inbox = ShareInbox(directory: makeTempDir())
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
        let inbox = ShareInbox(directory: makeTempDir())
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
        let inbox = ShareInbox(directory: makeTempDir())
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

    @Test func malformedFileIsSkipped() throws {
        let dir = makeTempDir()
        let inbox = ShareInbox(directory: dir)
        try Data("{broken".utf8).write(to: dir.appending(path: "junk.json"))
        try inbox.write(item())
        let ctx = ModelContext(try DataStore.inMemory(defaults: makeDefaults()))
        #expect(try inbox.importPending(into: ctx).imported == 1)
        #expect(FileManager.default.fileExists(atPath: dir.appending(path: "junk.json").path))
    }

    @Test func reimportDoesNotDuplicate() throws {
        let inbox = ShareInbox(directory: makeTempDir())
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
        let inbox = ShareInbox(directory: makeTempDir())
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

    @Test func emptyOrMissingDirectory() {
        #expect(ShareInbox(directory: makeTempDir().appending(path: "nope")).pending().isEmpty)
    }

    @Test func resultArrivingBetweenSaveAndCleanupIsNotDeleted() throws {
        let inbox = ShareInbox(directory: makeTempDir())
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
