import SwiftData
import Foundation
import OSLog

// MARK: - App Model Container

enum AppModelContainer {

    private static let logger = Logger(subsystem: "com.reviewreply", category: "Persistence")

    static let shared: ModelContainer = {
        let schema = Schema([ReviewSession.self, SavedResponse.self, ToneConfig.self])
        // Wire the App Group so Share and Keyboard extensions share the same store.
        let config = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: false,
            groupContainer: .identifier("group.com.reviewreply.shared")
        )
        do {
            let container = try ModelContainer(
                for: schema,
                migrationPlan: AppMigrationPlan.self,
                configurations: config
            )
            // Seed default tones synchronously here — before ANY view body runs —
            // so ComposeViewModel.loadTones() always finds tones on first launch.
            // DashboardView.task still calls seedDefaultTonesIfNeeded() as an idempotent
            // safety net, but this call wins the race.
            seedOnBoot(container: container)
            return container
        } catch {
            // Fallback to in-memory so the app stays usable, but surface the real error.
            // Using fatalError in DEBUG so engineers see the root cause; in RELEASE the
            // in-memory fallback prevents a crash while preserving a meaningful message.
            #if DEBUG
            fatalError("[AppModelContainer] Persistent store failed — fix before shipping: \(error)")
            #else
            let fallback = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            guard let container = try? ModelContainer(for: schema, configurations: fallback) else {
                fatalError("[AppModelContainer] Both persistent and in-memory stores failed: \(error)")
            }
            return container
            #endif
        }
    }()

    // MARK: - Default tone seeding

    /// Called once during `shared` initialisation — no actor isolation needed because
    /// this runs before SwiftUI attaches to the container and uses a fresh local context.
    private static func seedOnBoot(container: ModelContainer) {
        let context = ModelContext(container)
        let count = (try? context.fetchCount(FetchDescriptor<ToneConfig>())) ?? 0
        guard count == 0 else { return }
        for (i, data) in ToneConfig.seedData.enumerated() {
            context.insert(ToneConfig(
                name: data.name,
                instruction: data.instruction,
                emoji: data.emoji,
                sortOrder: i
            ))
        }
        do { try context.save() }
        catch { logger.error("Boot seed failed: \(error)") }
    }

    /// Idempotent — safe to call again from DashboardView.task as a belt-and-suspenders check.
    @MainActor
    static func seedDefaultTonesIfNeeded(context: ModelContext) {
        let descriptor = FetchDescriptor<ToneConfig>()
        let count = (try? context.fetchCount(descriptor)) ?? 0
        guard count == 0 else { return }

        for (i, data) in ToneConfig.seedData.enumerated() {
            let tone = ToneConfig(
                name: data.name,
                instruction: data.instruction,
                emoji: data.emoji,
                sortOrder: i
            )
            context.insert(tone)
        }
        do {
            try context.save()
        } catch {
            logger.error("Failed to seed default tones: \(error)")
        }
    }
}
