import Foundation
import SwiftData

enum DataStoreError: Error, Equatable {
    case noGroupContainer
    case openFailed(String)
}

enum DataStore {
    static let storeFileName = "ReviewReply2.store"

    static func storeURL(in root: URL) -> URL {
        root.appending(path: "Library/Application Support/\(storeFileName)")
    }

    /// Opens (creating the directory first) the named 2.0 store under `root` and seeds default tones once.
    /// `root` defaults to the App Group container; there is no silent in-memory fallback.
    static func open(root: URL? = AppGroup.containerURL, defaults: UserDefaults = AppGroup.defaults) throws(DataStoreError) -> ModelContainer {
        guard let root else { throw .noGroupContainer }
        let url = storeURL(in: root)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let config = ModelConfiguration(schema: Schema(AppSchema.models), url: url, cloudKitDatabase: .none)
            let container = try ModelContainer(for: Schema(AppSchema.models), configurations: config)
            try seedIfNeeded(container, defaults: defaults, snapshotDirectory: nil)
            // The snapshot is auxiliary: a failure here must not make a healthy database look broken.
            // It is retried on every tone change and when the app becomes active.
            _ = try? writeTonesSnapshot(container, to: root)
            return container
        } catch {
            throw .openFailed(String(describing: error))
        }
    }

    /// In-memory container for the unit-test host and UI tests.
    static func inMemory(defaults: UserDefaults) throws -> ModelContainer {
        let config = ModelConfiguration(schema: Schema(AppSchema.models), isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: Schema(AppSchema.models), configurations: config)
        try seedIfNeeded(container, defaults: defaults, snapshotDirectory: nil)
        return container
    }

    /// Seeds the default tones once; a deleted tone never comes back. Also writes tones.json when a directory is given (errors there are thrown to the caller).
    static func seedIfNeeded(_ container: ModelContainer, defaults: UserDefaults, snapshotDirectory: URL?) throws {
        if !defaults.bool(forKey: AppGroup.Key.tonesSeeded) {
            let context = ModelContext(container)
            for (index, t) in DefaultTones.all.enumerated() {
                context.insert(ToneConfig(id: t.id, name: t.name, instruction: t.instruction, emoji: t.emoji, sortOrder: index))
            }
            try context.save()
            defaults.set(true, forKey: AppGroup.Key.tonesSeeded)
        }
        if let snapshotDirectory { try writeTonesSnapshot(container, to: snapshotDirectory) }
    }

    /// Call after any tone change (and after seeding).
    static func writeTonesSnapshot(_ container: ModelContainer, to directory: URL) throws {
        let context = ModelContext(container)
        let tones = try context.fetch(FetchDescriptor<ToneConfig>(sortBy: [SortDescriptor(\.sortOrder)]))
            .filter(\.isEnabled)
            .map { ToneSnapshot(id: $0.id, name: $0.name, emoji: $0.emoji, instruction: $0.instruction) }
        try TonesSnapshot.write(tones, in: directory)
    }

    /// Moves the store, -wal and -shm aside together and clears the seed flag so defaults are re-seeded. Nothing is deleted.
    /// Destinations are checked first; if a move fails, the files already moved are put back.
    /// `move` is injectable so tests can fail one sidecar.
    @discardableResult
    static func resetLocalData(root: URL, defaults: UserDefaults, now: Date = .now,
                               move: (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) }) throws -> [URL] {
        let stamp = ISO8601DateFormatter().string(from: now).replacingOccurrences(of: ":", with: "")
        let base = storeURL(in: root)
        let fm = FileManager.default
        let pairs = ["", "-wal", "-shm"].map { (URL(fileURLWithPath: base.path + $0), URL(fileURLWithPath: base.path + ".broken-\(stamp)" + $0)) }
            .filter { fm.fileExists(atPath: $0.0.path) }
        if let clash = pairs.first(where: { fm.fileExists(atPath: $0.1.path) }) {
            throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: clash.1.path])
        }
        var moved: [(URL, URL)] = []
        do {
            for (src, dst) in pairs {
                try move(src, dst)
                moved.append((src, dst))
            }
        } catch {
            for (src, dst) in moved.reversed() { try? fm.moveItem(at: dst, to: src) }
            throw error
        }
        defaults.removeObject(forKey: AppGroup.Key.tonesSeeded)
        return moved.map(\.1)
    }
}
