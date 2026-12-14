import SwiftUI
import SwiftData

@main
struct ReviewReplyApp: App {

    @AppStorage(UserDefaultsKeys.onboardingComplete) private var onboardingComplete = false
    @Environment(\.scenePhase) private var scenePhase

    // Declared without a default expression so that StoreService.shared is not
    // accessed until AFTER configure() has activated the SKTestSession below.
    // If StoreService.shared were accessed here as a default expression, Swift
    // would initialize it before the init() body runs — firing the product-load
    // Task before the StoreKit daemon has the test configuration loaded.
    @State private var store: StoreService

    init() {
        // Must run BEFORE StoreService.shared is first touched.
        // StoreService.init() enqueues Task { await refreshState() } which calls
        // Product.products(for:) — that call must find the SKTestSession already
        // active or it hits an unconfigured sandbox and returns an empty array.
        #if DEBUG
        StoreKitDebugSession.shared.configure()
        #endif
        _store = State(initialValue: StoreService.shared)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if onboardingComplete {
                    DashboardView()
                } else {
                    OnboardingContainerView()
                }
            }
            .modelContainer(AppModelContainer.shared)
            .environment(store)
            .onChange(of: scenePhase) { _, newPhase in
                // Re-verify entitlements every time the app returns to foreground
                // so expired or revoked subscriptions are detected without a cold launch.
                if newPhase == .active {
                    Task { await store.refreshEntitlements() }
                }
            }
        }
    }
}
