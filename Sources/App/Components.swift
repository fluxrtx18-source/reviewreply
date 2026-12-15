import SwiftUI

struct AvailabilityBanner: View {
    let availability: AIAvailability
    let checkAgain: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Label(availability.message, systemImage: "sparkles").foregroundStyle(Theme.warning)
            if availability.offersCheckAgain {
                Button("Check again", action: checkAgain).frame(minHeight: Theme.minTapHeight)
            }
            if availability.linksToDeviceList, let url = URL(string: "https://www.apple.com/apple-intelligence/") {
                Link("See supported devices", destination: url).frame(minHeight: Theme.minTapHeight)
            }
        }
        .card()
    }
}

/// Error and free-limit cards for a `ReplyFlow`.
struct ReplyFlowStatus: View {
    let phase: ReplyFlow.Phase
    let retry: () -> Void
    @Environment(EntitlementStore.self) private var entitlements
    @State private var showPaywall = false

    var body: some View {
        Group {
            switch phase {
            case .failed(let error):
                VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    Label(error.message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                    if !entitlements.isPro, [.guardrail, .rateLimited, .invalidOutput, .saveFailed].contains(error) {
                        Text("Your free reply wasn't used.").font(.footnote).foregroundStyle(Theme.secondaryText)
                    }
                    if case .unavailable = error {} else {
                        Button("Retry", action: retry).frame(minHeight: Theme.minTapHeight)
                    }
                }
                .card()
            case .limitReached where !entitlements.isPro:
                VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    Text("Today's free reply is used.").font(.headline).foregroundStyle(Theme.text)
                    Text("Pro gives you unlimited replies.").foregroundStyle(Theme.secondaryText)
                    Button("See Pro") { showPaywall = true }.frame(minHeight: Theme.minTapHeight)
                }
                .card()
            case .idle, .generating, .limitReached:
                EmptyView()
            }
        }
        .sheet(isPresented: $showPaywall) { PaywallView() }
    }
}
