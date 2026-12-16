import Foundation
import SwiftData

/// A generated result (or a draft after a transient failure, K6) handed from the extension to the app.
struct InboxItem: Codable, Equatable, Sendable {
    struct Reply: Codable, Equatable, Sendable {
        var toneID: UUID?
        var toneName: String
        var toneEmoji: String
        var text: String
        var keyPoints: [String]
    }
    var id: UUID
    var createdAt: Date
    var reviewText: String
    var platformRaw: String
    var customPlatformName: String?
    var starRating: Int?
    var languageCode: String?
    /// Empty for drafts.
    var replies: [Reply]
    var isDraft: Bool
    /// J2: tones that failed in a charged Share result; nil in files written before 2.0 added it.
    var failedTones: [ToneSnapshot]? = nil
}

struct ShareInbox: Sendable {
    let directory: URL

    init(directory: URL) { self.directory = directory }

    static var `default`: ShareInbox? {
        AppGroup.containerURL.map { ShareInbox(directory: $0.appending(path: "ShareInbox")) }
    }

    func write(_ item: InboxItem) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(item).write(to: directory.appending(path: "\(item.id.uuidString).json"), options: .atomic)
    }

    /// Valid items oldest first. Malformed files are skipped and left in place.
    func pending() -> [(url: URL, item: InboxItem)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return files.filter { $0.pathExtension == "json" }
            .compactMap { url in (try? decoder.decode(InboxItem.self, from: Data(contentsOf: url))).map { (url, $0) } }
            .sorted { $0.item.createdAt < $1.item.createdAt }
    }

    func remove(id: UUID) {
        try? FileManager.default.removeItem(at: directory.appending(path: "\(id.uuidString).json"))
    }

    struct ImportResult: Equatable { var imported: Int; var drafts: [InboxItem] }

    /// Imports result items into SwiftData, then deletes exactly the files of the batch it read. Drafts stay in
    /// the inbox and are returned so the app can open them pre-filled; call `remove(id:)` once consumed.
    /// `afterSave` is a test hook that runs between the save and the cleanup.
    @MainActor
    func importPending(into context: ModelContext, afterSave: () -> Void = {}) throws -> ImportResult {
        let batch = pending()
        var imported = 0
        var drafts: [InboxItem] = []
        for (_, item) in batch {
            if item.isDraft { drafts.append(item); continue }
            let id = item.id
            let exists = try context.fetchCount(FetchDescriptor<ReviewSession>(predicate: #Predicate { $0.id == id })) > 0
            if !exists {
                let session = ReviewSession(id: item.id, platform: ReviewPlatform(rawValue: item.platformRaw) ?? .other,
                                            customPlatformName: item.customPlatformName, reviewText: item.reviewText,
                                            starRating: item.starRating, languageCode: item.languageCode, createdAt: item.createdAt)
                session.freeRetryTones = item.failedTones ?? []
                context.insert(session)
                for (i, r) in item.replies.enumerated() {
                    // Same offset as ReplyFlow: keeps the tone order when responses are sorted by createdAt.
                    let response = SavedResponse(toneID: r.toneID, toneName: r.toneName, toneEmoji: r.toneEmoji,
                                                 responseText: r.text, keyPoints: r.keyPoints,
                                                 createdAt: item.createdAt.addingTimeInterval(Double(i) * 0.001))
                    context.insert(response)
                    response.session = session
                }
                imported += 1
            }
        }
        if context.hasChanges { try context.save() }
        afterSave()
        // Only files of this batch, and only after the save succeeded; files that arrived meanwhile stay.
        for (url, item) in batch where !item.isDraft { try? FileManager.default.removeItem(at: url) }
        return ImportResult(imported: imported, drafts: drafts)
    }
}
