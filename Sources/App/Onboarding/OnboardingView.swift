import SwiftUI

struct OnboardingView: View {
    let env: AppEnvironment
    let onFinish: () -> Void

    @Environment(EntitlementStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var page = 0
    @State private var availability = AIAvailability.current()
    @State private var showPaywall = false

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                intro.tag(0)
                steps.tag(1)
                check.tag(2)
            }
            .tabViewStyle(.page)
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            footer
                .padding(Theme.Spacing.m)
                .readableContentWidth()
        }
        .background(Theme.background.ignoresSafeArea())
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .onChange(of: page) { _, p in if p == 2 { availability = AIAvailability.current() } }
        // Returning from Settings (Apple Intelligence on/off) must update the footer and the banner.
        .onChange(of: scenePhase) { _, p in if p == .active { availability = AIAvailability.current() } }
    }

    private func pageLayout<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) { content() }
                .padding(Theme.Spacing.l)
                .readableContentWidth()
        }
    }

    private var intro: some View {
        pageLayout {
            Text("Replies to your reviews, written on your device.").font(Theme.display()).foregroundStyle(Theme.text)
            Text("Paste a customer review and ReviewReply writes a reply in each of your tones. Everything is generated on your device with Apple Intelligence. Your reviews are never sent to a server.")
                .foregroundStyle(Theme.secondaryText)
            VStack(alignment: .leading) {
                Text("Already subscribed?").foregroundStyle(Theme.secondaryText)
                RestoreButton()
            }
            .card()
        }
    }

    private var steps: some View {
        pageLayout {
            Text("How it works").font(Theme.display()).foregroundStyle(Theme.text)
            step("1.circle", "Paste the review")
            step("2.circle", "Pick the platform")
            step("3.circle", "Get a reply for each tone")
        }
    }

    private func step(_ icon: String, _ text: LocalizedStringKey) -> some View {
        Label(text, systemImage: icon).font(.title3).foregroundStyle(Theme.text).card()
    }

    private var check: some View {
        pageLayout {
            Text("Apple Intelligence").font(Theme.display()).foregroundStyle(Theme.text)
            if availability.isAvailable {
                Label(availability.message, systemImage: "checkmark.circle.fill").foregroundStyle(Theme.success).card()
                Text("The free plan includes 1 reply per day.").foregroundStyle(Theme.secondaryText)
            } else {
                AvailabilityBanner(availability: availability) { availability = AIAvailability.current() }
            }
        }
    }

    @ViewBuilder private var footer: some View {
        if page < 2 {
            Button("Next") { if reduceMotion { page += 1 } else { withAnimation { page += 1 } } }.buttonStyle(PrimaryButtonStyle())
        } else if availability.isAvailable {
            VStack(spacing: Theme.Spacing.s) {
                Button("Start Free — 1 Reply/Day", action: onFinish).buttonStyle(PrimaryButtonStyle())
                Button("See Pro") { showPaywall = true }.frame(minHeight: Theme.minTapHeight)
            }
        } else {
            Button("Continue", action: onFinish).buttonStyle(PrimaryButtonStyle())
        }
    }
}
