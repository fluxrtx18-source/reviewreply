import SwiftUI
import StoreKit

struct SettingsView: View {
    let env: AppEnvironment
    @Environment(EntitlementStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    private let isPad = UIDevice.current.userInterfaceIdiom == .pad
    @State private var availability = AIAvailability.current()
    @State private var showPaywall = false
    @State private var showManage = false

    private var freeLeft: Bool { UsageLimiter(defaults: env.defaults).canGenerate(isPro: false) }
    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }

    private func sectionHeader(_ key: LocalizedStringKey) -> some View {
        Text(key).font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondaryText).textCase(nil)
            .padding(.leading, -Theme.Spacing.m)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
            ScreenTitle("Settings")
            Form {
                Section {
                    if store.isPro {
                        Label("ReviewReply Pro", systemImage: "checkmark.seal.fill").foregroundStyle(Theme.success)
                    } else {
                        Text(freeLeft ? "Free: 1 generation left today" : "Free: today's generation is used")
                        Button("Upgrade to Pro") { showPaywall = true }
                            .buttonStyle(PrimaryButtonStyle())
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: Theme.Spacing.s, leading: Theme.Spacing.m, bottom: Theme.Spacing.m - Theme.Spacing.xs, trailing: Theme.Spacing.m))
                    }
                    RestoreButton()
                    Button("Manage Subscription") { showManage = true }
                } header: {
                    sectionHeader("Plan")
                }
                .listRowBackground(Theme.surface)
                Section {
                    NavigationLink("Tones") { TonesView(snapshotDirectory: env.snapshotDirectory) }
                } header: {
                    sectionHeader("Replies")
                }
                .listRowBackground(Theme.surface)
                Section {
                    Text(availability.message)
                    if availability.offersCheckAgain {
                        Button("Check again") { availability = AIAvailability.current() }
                    }
                    if availability.linksToDeviceList, let url = URL(string: "https://www.apple.com/apple-intelligence/") {
                        Link("See supported devices", destination: url)
                    }
                } header: {
                    sectionHeader("Apple Intelligence")
                }
                .listRowBackground(Theme.surface)
                Section {
                    Link("Privacy Policy", destination: AppLinks.privacy)
                    Link("Terms of Use", destination: AppLinks.terms)
                    Link("Support", destination: AppLinks.support)
                    LabeledContent("Version", value: version)
                } header: {
                    sectionHeader("About")
                }
                .listRowBackground(Theme.surface)
            }
            .scrollContentBackground(.hidden)
            // The floating tab bar (about 61 pt + its bottom gap) sits over the last row: keep it scrollable clear of it.
            .contentMargins(.bottom, 96, for: .scrollContent)
            // Cards sit at the 20 pt screen margin: the grouped form's own inset is 16 pt on iPhone (+4); on iPad it already is 20.
            .padding(.horizontal, isPad ? 0 : Theme.Spacing.xs)
            }
            .readableContentWidth()
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Settings")
            .toolbar(.hidden, for: .navigationBar)
        }
        .paywallPresentation(isPresented: $showPaywall)
        .manageSubscriptionsSheet(isPresented: $showManage)
        .onChange(of: scenePhase) { _, p in if p == .active { availability = AIAvailability.current() } }
        .onDisappear { store.resetFeedback() }
    }
}
