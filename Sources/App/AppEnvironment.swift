import Foundation
import SwiftData

/// Dependency setup: store, generator, defaults. Passed down explicitly; no hidden singletons.
@MainActor
struct AppEnvironment {
    var container: Result<ModelContainer, DataStoreError>
    var generator: any ReplyGenerating
    var defaults: UserDefaults
    /// Share inbox and tones.json directory. Test environments get a private temp directory, never the App Group.
    var inbox: ShareInbox?
    var snapshotDirectory: URL?
    /// Where "Reset local data" may move the store. nil in isolated environments, so tests can never touch production data.
    var recoveryRoot: URL?
    /// Shared by every `ReplyFlow` so free generations never run concurrently.
    var gate = GenerationGate()

    /// Throwaway defaults, in-memory store, temp inbox: never touches the real App Group data.
    private static func isolated(generator: any ReplyGenerating) -> AppEnvironment {
        let defaults = UserDefaults(suiteName: "com.reviewreply.v2.testing-\(UUID().uuidString)") ?? .standard
        let container = Result { try DataStore.inMemory(defaults: defaults) }
            .mapError { DataStoreError.openFailed(String(describing: $0)) }
        let dir = FileManager.default.temporaryDirectory.appending(path: "reviewreply-testing-\(UUID().uuidString)")
        return AppEnvironment(container: container, generator: generator, defaults: defaults,
                              inbox: ShareInbox(directory: dir.appending(path: "ShareInbox"), defaults: defaults), snapshotDirectory: dir,
                              recoveryRoot: nil)
    }

    static func make() -> AppEnvironment {
        let args = ProcessInfo.processInfo.arguments
        let isTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

        #if DEBUG
        let uiTesting = args.contains("-uiTesting")
        if uiTesting || isTestHost { return isolated(generator: PreviewReplyGenerator()) }
        #else
        if isTestHost { return isolated(generator: FoundationModelsReplyGenerator()) }
        #endif

        let defaults = AppGroup.defaults
        let container: Result<ModelContainer, DataStoreError>
        do { container = .success(try DataStore.open(defaults: defaults)) }
        catch { container = .failure(error) }

        #if DEBUG
        // On the simulator without a model, fall back to canned replies so flows can be exercised.
        let generator: any ReplyGenerating = args.contains("-aiState") ? PreviewReplyGenerator() : FoundationModelsReplyGenerator()
        #else
        let generator: any ReplyGenerating = FoundationModelsReplyGenerator()
        #endif
        return AppEnvironment(container: container, generator: generator, defaults: defaults,
                              inbox: .default, snapshotDirectory: AppGroup.containerURL,
                              recoveryRoot: AppGroup.containerURL)
    }
}
