import SwiftUI

/// Apple Intelligence off / unsupported / downloading: title, body and, when it is only turned off, numbered steps.
struct AvailabilityBanner: View {
    let availability: AIAvailability
    let checkAgain: () -> Void

    private var steps: [LocalizedStringKey] {
        availability == .appleIntelligenceNotEnabled
            ? ["Open Settings", "Apple Intelligence & Siri", "Turn on Apple Intelligence"] : []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            if availability == .appleIntelligenceNotEnabled {
                Text("Apple Intelligence is off").font(Theme.headline()).foregroundStyle(Theme.text)
                Text("Replies are written on this device with Apple Intelligence. To turn it on:")
                    .font(.subheadline).foregroundStyle(Theme.secondaryText)
            } else {
                Text("Apple Intelligence").font(Theme.headline()).foregroundStyle(Theme.text)
                Text(availability.message).font(.subheadline).foregroundStyle(Theme.secondaryText)
            }
            ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                    Text("\(i + 1).").monospacedDigit()
                    Text(step)
                }
                .font(.subheadline).foregroundStyle(Theme.text)
            }
            if availability.offersCheckAgain {
                ForestCapsuleButton(title: "Check again", systemImage: "arrow.clockwise", action: checkAgain)
            }
            if availability.linksToDeviceList, let url = URL(string: "https://www.apple.com/apple-intelligence/") {
                Link("See supported devices", destination: url).foregroundStyle(Theme.accent).frame(minHeight: Theme.minTapHeight)
            }
        }
        .card()
    }
}

/// Error and free-limit cards for a `ReplyFlow`.
struct ReplyFlowStatus: View {
    let phase: ReplyFlow.Phase
    var freeRetry = false
    let retry: () -> Void
    @Environment(EntitlementStore.self) private var entitlements
    @State private var showPaywall = false

    var body: some View {
        Group {
            switch phase {
            case .failed(let error):
                VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    Label(error.message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                    if ReplyFlow.showsFreeUnusedNote(for: error, isPro: entitlements.isPro, freeRetry: freeRetry) {
                        Text("Your free review wasn't used.").font(.footnote).foregroundStyle(Theme.secondaryText)
                    }
                    if case .unavailable = error {} else {
                        Button("Retry", action: retry).frame(minHeight: Theme.minTapHeight)
                    }
                }
                .card()
            case .limitReached where !entitlements.isPro:
                VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    Text("Today's free review is used.").font(Theme.headline()).foregroundStyle(Theme.text)
                    Text("Regenerating counts as a new review.").foregroundStyle(Theme.secondaryText)
                    Text("Pro removes the daily limit.").foregroundStyle(Theme.secondaryText)
                    Button("See Pro") { showPaywall = true }.font(Theme.headline()).frame(minHeight: Theme.minTapHeight)
                }
                .card()
            case .idle, .generating, .limitReached:
                EmptyView()
            }
        }
        .paywallPresentation(isPresented: $showPaywall)
    }
}
