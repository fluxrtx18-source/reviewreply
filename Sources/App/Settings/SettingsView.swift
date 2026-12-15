import SwiftUI
import StoreKit

struct SettingsView: View {
    let env: AppEnvironment
    @Environment(EntitlementStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var availability = AIAvailability.current()
    @State private var showPaywall = false
    @State private var showManage = false

    private var freeLeft: Bool { UsageLimiter(defaults: env.defaults).canGenerate(isPro: false) }
    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Plan") {
                    if store.isPro {
                        Label("ReviewReply Pro", systemImage: "checkmark.seal.fill").foregroundStyle(Theme.success)
                    } else {
                        Text(freeLeft ? "Free: 1 reply left today" : "Free: today's reply is used")
                        Button("Upgrade to Pro") { showPaywall = true }
                    }
                    RestoreButton()
                    Button("Manage Subscription") { showManage = true }
                }
                .listRowBackground(Theme.surface)
                Section("Replies") {
                    NavigationLink("Tones") { TonesView(snapshotDirectory: env.snapshotDirectory) }
                }
                .listRowBackground(Theme.surface)
                Section("Apple Intelligence") {
                    Text(availability.message)
                    if availability.offersCheckAgain {
                        Button("Check again") { availability = AIAvailability.current() }
                    }
                    if availability.linksToDeviceList, let url = URL(string: "https://www.apple.com/apple-intelligence/") {
                        Link("See supported devices", destination: url)
                    }
                }
                .listRowBackground(Theme.surface)
                Section("About") {
                    Link("Privacy Policy", destination: AppLinks.privacy)
                    Link("Terms of Use", destination: AppLinks.terms)
                    Link("Support", destination: AppLinks.support)
                    LabeledContent("Version", value: version)
                }
                .listRowBackground(Theme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Settings")
        }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .manageSubscriptionsSheet(isPresented: $showManage)
        .onChange(of: scenePhase) { _, p in if p == .active { availability = AIAvailability.current() } }
        .onDisappear { store.resetFeedback() }
    }
}
