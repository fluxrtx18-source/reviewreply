import SwiftUI
import SwiftData

@main
struct ReviewReplyApp: App {
    @State private var env: AppEnvironment
    @State private var entitlements: EntitlementStore

    init() {
        let e = AppEnvironment.make()
        _env = State(initialValue: e)
        _entitlements = State(initialValue: EntitlementStore(defaults: e.defaults))
    }

    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                switch env.container {
                case .failure(let error):
                    StoreRecoveryView(error: error, defaults: env.defaults, root: env.recoveryRoot) { env = AppEnvironment.make() }
                case .success(let container):
                    RootView(env: env)
                        .tint(Theme.accent)
                        .environment(entitlements)
                        .modelContainer(container)
                }
            }
            #if DEBUG
            // Screenshots: the simulator can ignore its appearance setting, so `-forceDark` pins dark mode.
            .preferredColorScheme(ProcessInfo.processInfo.arguments.contains("-forceDark") ? .dark : nil)
            #endif
            // Reconcile entitlements at launch, before onboarding or the paywall can be reached.
            .task { await entitlements.start() }
            // Pick up renewals and revocations that happened while the app was in the background.
            .onChange(of: scenePhase) { _, p in if p == .active { Task { await entitlements.refresh() } } }
        }
    }
}

private struct RootView: View {
    let env: AppEnvironment
    @AppStorage private var onboardingComplete: Bool
    @Environment(EntitlementStore.self) private var entitlements

    init(env: AppEnvironment) {
        self.env = env
        // env.defaults is a throwaway suite under -uiTesting, so onboarding state never leaks between runs.
        _onboardingComplete = AppStorage(wrappedValue: false, AppGroup.Key.onboardingComplete, store: env.defaults)
    }

    var body: some View {
        if onboardingComplete {
            RootTabView(env: env)
        } else {
            OnboardingView(env: env) { onboardingComplete = true }
        }
    }
}
