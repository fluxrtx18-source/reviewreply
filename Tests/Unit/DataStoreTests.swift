import Testing
import Foundation
import SwiftData
@testable import ReviewReply

@MainActor
struct DataStoreTests {
    private func tones(_ c: ModelContainer) throws -> [ToneConfig] {
        try ModelContext(c).fetch(FetchDescriptor<ToneConfig>(sortBy: [SortDescriptor(\.sortOrder)]))
    }

    @Test func opensSeedsOnceAndWritesSnapshot() throws {
        let root = makeTempDir(), defaults = makeDefaults()
        let c = try DataStore.open(root: root, defaults: defaults)
        #expect(try tones(c).count == 3)
        #expect(FileManager.default.fileExists(atPath: DataStore.storeURL(in: root).path))
        #expect(TonesSnapshot.read(from: root).count == 3)
    }

    @Test func deletedToneStaysDeleted() throws {
        let root = makeTempDir(), defaults = makeDefaults()
        let c = try DataStore.open(root: root, defaults: defaults)
        let ctx = ModelContext(c)
        ctx.delete(try #require(try ctx.fetch(FetchDescriptor<ToneConfig>()).first))
        try ctx.save()
        let again = try DataStore.open(root: root, defaults: defaults)
        #expect(try tones(again).count == 2)
    }

    @Test func resetMovesStoreAsideAndReseeds() throws {
        let root = makeTempDir(), defaults = makeDefaults()
        do { _ = try DataStore.open(root: root, defaults: defaults) }
        let moved = try DataStore.resetLocalData(root: root, defaults: defaults)
        #expect(!moved.isEmpty)
        #expect(moved.allSatisfy { FileManager.default.fileExists(atPath: $0.path) && $0.lastPathComponent.contains(".broken-") })
        #expect(!FileManager.default.fileExists(atPath: DataStore.storeURL(in: root).path))
        let fresh = try DataStore.open(root: root, defaults: defaults)
        #expect(try tones(fresh).count == 3)
    }

    @Test(arguments: ["-wal", "-shm"])
    func resetRollsBackWhenASidecarMoveFails(failing: String) throws {
        struct Boom: Error {}
        let root = makeTempDir(), defaults = makeDefaults()
        let base = DataStore.storeURL(in: root)
        try FileManager.default.createDirectory(at: base.deletingLastPathComponent(), withIntermediateDirectories: true)
        for suffix in ["", "-wal", "-shm"] { try Data(suffix.utf8).write(to: URL(fileURLWithPath: base.path + suffix)) }
        defaults.set(true, forKey: AppGroup.Key.tonesSeeded)

        #expect(throws: Boom.self) {
            try DataStore.resetLocalData(root: root, defaults: defaults) { src, dst in
                if src.path.hasSuffix(failing) { throw Boom() }
                try FileManager.default.moveItem(at: src, to: dst)
            }
        }
        for suffix in ["", "-wal", "-shm"] {
            #expect(try Data(contentsOf: URL(fileURLWithPath: base.path + suffix)) == Data(suffix.utf8))
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: base.deletingLastPathComponent().path)
        #expect(!names.contains { $0.contains(".broken-") })
        #expect(defaults.bool(forKey: AppGroup.Key.tonesSeeded))
    }

    @Test func resetRefusesToOverwriteAnExistingBackup() throws {
        let root = makeTempDir(), defaults = makeDefaults()
        let base = DataStore.storeURL(in: root)
        try FileManager.default.createDirectory(at: base.deletingLastPathComponent(), withIntermediateDirectories: true)
        let now = date("2026-03-01T10:00:00Z")
        let stamp = ISO8601DateFormatter().string(from: now).replacingOccurrences(of: ":", with: "")
        try Data("a".utf8).write(to: base)
        try Data("b".utf8).write(to: URL(fileURLWithPath: base.path + ".broken-\(stamp)-wal"))
        try Data("w".utf8).write(to: URL(fileURLWithPath: base.path + "-wal"))
        #expect(throws: (any Error).self) { try DataStore.resetLocalData(root: root, defaults: defaults, now: now) }
        #expect(FileManager.default.fileExists(atPath: base.path))
        #expect(FileManager.default.fileExists(atPath: base.path + "-wal"))
    }

    @Test func missingContainerIsTypedError() {
        #expect(throws: DataStoreError.noGroupContainer) { _ = try DataStore.open(root: nil, defaults: makeDefaults()) }
    }

    @Test func unopenableStoreIsTypedError() throws {
        let root = makeTempDir()
        // A file where the Library directory must be makes directory creation fail.
        try Data().write(to: root.appending(path: "Library"))
        do {
            _ = try DataStore.open(root: root, defaults: makeDefaults())
            Issue.record("expected openFailed")
        } catch {
            guard case .openFailed = error else { Issue.record("wrong error \(error)"); return }
        }
    }

    @Test func sessionDeleteCascadesToResponses() throws {
        let c = try DataStore.inMemory(defaults: makeDefaults())
        let ctx = ModelContext(c)
        let s = ReviewSession(platform: .google, reviewText: "r")
        ctx.insert(s)
        let r = SavedResponse(toneID: nil, toneName: "t", toneEmoji: "x", responseText: "hi", keyPoints: ["a"])
        ctx.insert(r)
        r.session = s
        try ctx.save()
        #expect(s.responses.count == 1)
        ctx.delete(s)
        try ctx.save()
        #expect(try ctx.fetchCount(FetchDescriptor<SavedResponse>()) == 0)
    }
}

struct TonesSnapshotTests {
    @Test func roundTrip() throws {
        let dir = makeTempDir()
        try TonesSnapshot.write([sampleTone], in: dir)
        #expect(TonesSnapshot.read(from: dir) == [sampleTone])
    }
    @Test func validEmptyListMeansNoTones() throws {
        let dir = makeTempDir()
        try TonesSnapshot.write([], in: dir)
        #expect(TonesSnapshot.read(from: dir).isEmpty)
    }
    @Test func missingOrBrokenFallsBackToDefaults() throws {
        let dir = makeTempDir()
        #expect(TonesSnapshot.read(from: dir).count == 3)
        try Data("nope".utf8).write(to: dir.appending(path: TonesSnapshot.fileName))
        #expect(TonesSnapshot.read(from: dir).count == 3)
        #expect(TonesSnapshot.read(from: nil).count == 3)
    }
}

@MainActor
struct SnapshotFailureTests {
    @Test func snapshotWriteFailureDoesNotMakeTheDatabaseUnopenable() throws {
        let root = makeTempDir(), defaults = makeDefaults()
        // A directory where tones.json belongs makes the atomic write fail.
        try FileManager.default.createDirectory(at: root.appending(path: TonesSnapshot.fileName), withIntermediateDirectories: true)
        let c = try DataStore.open(root: root, defaults: defaults)
        #expect(try ModelContext(c).fetchCount(FetchDescriptor<ToneConfig>()) == 3)
        #expect(throws: (any Error).self) { try DataStore.writeTonesSnapshot(c, to: root) }
    }
}
