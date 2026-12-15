import SwiftUI
import StoreKit

struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(EntitlementStore.self) private var store
    @State private var availability = AIAvailability.current()
    @State private var selectedID = ProductIDs.annual
    @State private var showManage = false

    private var selected: Product? { store.products.first { $0.id == selectedID } ?? store.products.first }
    private var canBuy: Bool {
        availability.isAvailable && store.hasReconciled && selected != nil && EntitlementStore.canStartPurchase(store.purchaseState)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                    Text("ReviewReply Pro").font(Theme.display()).foregroundStyle(Theme.text)
                    benefit
                    if store.isPro { proCard } else { purchaseSection }
                    legal
                }
                .padding(Theme.Spacing.m)
                .readableContentWidth()
            }
            .background(Theme.background.ignoresSafeArea())
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .navigationBarTitleDisplayMode(.inline)
        }
        .task { if store.loadState != .loaded { await store.loadProducts() } else { await store.refreshEligibility() } }
        .manageSubscriptionsSheet(isPresented: $showManage)
        .onChange(of: scenePhase) { _, p in if p == .active { availability = AIAvailability.current() } }
        .onDisappear { store.resetFeedback() }
    }

    private var benefit: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Label("Unlimited replies", systemImage: "checkmark.circle.fill")
                .font(.headline).foregroundStyle(Theme.success)
            Text("Free: 1 reply per day").foregroundStyle(Theme.secondaryText)
        }
        .card()
    }

    private var proCard: some View {
        Label("You have ReviewReply Pro. Thank you.", systemImage: "checkmark.seal.fill")
            .foregroundStyle(Theme.success).card()
    }

    @ViewBuilder private var purchaseSection: some View {
        if !availability.isAvailable {
            AvailabilityBanner(availability: availability) { availability = AIAvailability.current() }
        }
        switch store.loadState {
        case .loading:
            ProgressView("Loading plans…").frame(maxWidth: .infinity, minHeight: Theme.minTapHeight)
        case .failed:
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                Label("Plans could not be loaded.", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                Button("Retry") { Task { await store.loadProducts() } }.frame(minHeight: Theme.minTapHeight)
            }
            .card()
        case .loaded:
            ForEach(store.products) { planRow($0) }
            buyButton
            feedback
        }
    }

    private func planRow(_ p: Product) -> some View {
        let on = p.id == (selected?.id)
        return Button { selectedID = p.id } label: {
            HStack(spacing: Theme.Spacing.m) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle").foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text(p.displayName).font(.headline).foregroundStyle(Theme.text)
                    Text(store.introText(for: p) ?? store.recurringText(p)).foregroundStyle(Theme.secondaryText)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: Theme.minTapHeight)
            .card()
            .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius).stroke(on ? Theme.accent : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var buyButton: some View {
        Button {
            // Re-check right before buying: Apple Intelligence may have been turned off while the sheet was open.
            availability = AIAvailability.current()
            if availability.isAvailable, let selected { Task { await store.purchase(selected) } }
        } label: {
            if store.purchaseState == .purchasing { ProgressView() }
            else if let selected, store.hasFreeTrial(selected) { Text("Start Free Trial") }
            else { Text("Subscribe") }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(!canBuy)
    }

    @ViewBuilder private var feedback: some View {
        switch store.purchaseState {
        case .pending:
            Label("Waiting for approval. Pro unlocks when the purchase is approved.", systemImage: "hourglass")
                .foregroundStyle(Theme.secondaryText)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
        default:
            EmptyView()
        }
    }

    private var legal: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            if let selected, store.hasFreeTrial(selected) {
                Text("Payment is charged to your Apple Account when the free trial ends unless you cancel at least 24 hours before. The subscription then renews automatically unless it is canceled at least 24 hours before the end of the current period. Manage or cancel it in your Apple Account settings.")
                    .font(.footnote).foregroundStyle(Theme.secondaryText)
            } else {
                Text("Payment is charged to your Apple Account at confirmation. The subscription renews automatically unless it is canceled at least 24 hours before the end of the current period. Manage or cancel it in your Apple Account settings.")
                    .font(.footnote).foregroundStyle(Theme.secondaryText)
            }
            RestoreButton().font(.footnote)
            Button("Manage Subscription") { showManage = true }.font(.footnote).frame(minHeight: Theme.minTapHeight)
            Link("Terms of Use", destination: AppLinks.terms).font(.footnote).frame(minHeight: Theme.minTapHeight)
            Link("Privacy Policy", destination: AppLinks.privacy).font(.footnote).frame(minHeight: Theme.minTapHeight)
        }
    }
}

/// Restore with visible result; always enabled (K2).
struct RestoreButton: View {
    @Environment(EntitlementStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Button { Task { await store.restore() } } label: {
                if store.restoreState == .restoring { ProgressView() } else { Text("Restore Purchases") }
            }
            .frame(minHeight: Theme.minTapHeight)
            .disabled(store.restoreState == .restoring)
            switch store.restoreState {
            case .restoredPro: Text("Pro restored.").foregroundStyle(Theme.success)
            case .nothingToRestore: Text("No purchases to restore.").foregroundStyle(Theme.secondaryText)
            case .failed(let m): Text(m).foregroundStyle(Theme.warning)
            default: EmptyView()
            }
        }
    }
}
