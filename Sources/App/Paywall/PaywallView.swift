import SwiftUI
import StoreKit

/// Full screen on iPhone, page-sized sheet on iPad.
private struct PaywallPresentation: ViewModifier {
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            content.sheet(isPresented: $isPresented) { PaywallView().presentationSizing(.page) }
        } else {
            content.fullScreenCover(isPresented: $isPresented) { PaywallView() }
        }
    }
}

extension View {
    func paywallPresentation(isPresented: Binding<Bool>) -> some View {
        modifier(PaywallPresentation(isPresented: isPresented))
    }
}

struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(EntitlementStore.self) private var store
    @State private var availability = AIAvailability.current()
    @State private var selectedID = ProductIDs.annual
    @State private var showManage = false

    private var selected: Product? { store.products.first { $0.id == selectedID } ?? store.products.first }
    private var canBuy: Bool {
        availability.isAvailable && store.hasReconciled && selected != nil && EntitlementStore.canStartPurchase(store.purchaseState)
    }

    private var sheetBackground: Color { Theme.paywallBackground }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    Text("ReviewReply Pro").font(.system(.subheadline, design: .rounded, weight: .semibold))
                        .foregroundStyle(Theme.marigold).padding(.top, Theme.Spacing.xl)
                    Text("Unlimited replies").font(Theme.display()).foregroundStyle(Theme.cream)
                        .accessibilityAddTraits(.isHeader)
                    Text("Free: 1 review per day, up to \(ToneValidation.maxEnabledTones) replies")
                        .foregroundStyle(Theme.creamSecondary)
                    if store.isPro { proCard } else { comparison; purchaseSection }
                    // Pushes the buy block and the legal row to the bottom; at accessibility sizes everything just scrolls.
                    Spacer(minLength: Theme.Spacing.m)
                    buyBlock
                    legalLinks.padding(.bottom, Theme.Spacing.s)
                }
                .padding(.horizontal, Theme.Spacing.screenMargin)
                .frame(minHeight: proxy.size.height)
                .readableContentWidth()
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(sheetBackground.ignoresSafeArea())
        .overlay(alignment: .topTrailing) { closeButton }
        .task { if store.loadState != .loaded { await store.loadProducts() } else { await store.refreshEligibility() } }
        .manageSubscriptionsSheet(isPresented: $showManage)
        .onChange(of: scenePhase) { _, p in if p == .active { availability = AIAvailability.current() } }
        .onDisappear { store.resetFeedback() }
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.cream)
                .frame(width: Theme.chipHeight, height: Theme.chipHeight)
                .background(Theme.cream.opacity(0.14), in: .circle)
                .frame(width: Theme.minTapHeight, height: Theme.minTapHeight)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
        .padding(.trailing, Theme.Spacing.screenMargin - 4).padding(.top, Theme.Spacing.xs)
    }

    @ViewBuilder private var comparison: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            column("Free", "1 review a day")
            Rectangle().fill(Theme.cream.opacity(0.14)).frame(width: typeSize.isAccessibilitySize ? nil : 1,
                                                             height: typeSize.isAccessibilitySize ? 1 : nil)
            column("Pro", "Unlimited", systemImage: "infinity", valueTint: Theme.marigold)
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.forestRaised, in: .rect(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.raisedStroke, lineWidth: 1))
        .padding(.vertical, Theme.Spacing.s)
        .accessibilityElement(children: .combine)
    }

    private func column(_ title: LocalizedStringKey, _ value: LocalizedStringKey, systemImage: String? = nil,
                        valueTint: Color = Theme.cream) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Theme.creamSecondary)
            HStack(spacing: Theme.Spacing.xs) {
                if let systemImage { Image(systemName: systemImage).foregroundStyle(valueTint) }
                Text(value).foregroundStyle(Theme.cream)
            }
            .font(Theme.headline())
        }
        .padding(Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var proCard: some View {
        Label("You have ReviewReply Pro. Thank you.", systemImage: "checkmark.seal.fill")
            .font(Theme.headline()).foregroundStyle(Theme.cream)
            .padding(Theme.Spacing.m).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.forestRaised, in: .rect(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.raisedStroke, lineWidth: 1))
    }

    @ViewBuilder private var purchaseSection: some View {
        if !availability.isAvailable {
            AvailabilityBanner(availability: availability) { availability = AIAvailability.current() }
        }
        switch store.loadState {
        case .loading:
            ProgressView("Loading plans…").tint(Theme.cream).foregroundStyle(Theme.creamSecondary)
                .frame(maxWidth: .infinity, minHeight: Theme.minTapHeight)
        case .failed:
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                Label("Plans could not be loaded.", systemImage: "exclamationmark.triangle")
                    .font(Theme.headline()).foregroundStyle(Theme.cream)
                Button { Task { await store.loadProducts() } } label: {
                    Label("Retry", systemImage: "arrow.clockwise")
                }
                .buttonStyle(CreamCapsuleStyle())
            }
            .padding(Theme.Spacing.m).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.forestRaised, in: .rect(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.raisedStroke, lineWidth: 1))
        case .loaded:
            ForEach(store.products) { planRow($0) }
            feedback
        }
    }

    private func planRow(_ p: Product) -> some View {
        let on = p.id == (selected?.id)
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        return Button { selectedID = p.id } label: {
            HStack(spacing: Theme.Spacing.m) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3)
                    .foregroundStyle(on ? Theme.marigold : Theme.cream.opacity(0.4)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text(p.displayName).font(Theme.headline()).foregroundStyle(Theme.cream)
                    Text(store.introText(for: p) ?? store.recurringText(p)).font(.subheadline).foregroundStyle(Theme.creamSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Spacing.m)
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            .background(Theme.forestRaised, in: shape)
            .overlay(shape.strokeBorder(on ? Theme.marigold : Theme.planStroke, lineWidth: on ? 2 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Price or trial line, the button, then the renewal disclosure.
    @ViewBuilder private var buyBlock: some View {
        if !store.isPro, store.loadState == .loaded {
            VStack(spacing: Theme.Spacing.s) {
                if let selected {
                    Text(store.introText(for: selected) ?? store.recurringText(selected))
                        .font(.footnote).foregroundStyle(Theme.creamSecondary).multilineTextAlignment(.center)
                }
                buyButton
                legalText.padding(.top, Theme.Spacing.xs)
            }
        }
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
                .foregroundStyle(Theme.creamSecondary)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.cream)
        default:
            EmptyView()
        }
    }

    private var legalText: some View {
        let text: LocalizedStringKey = if let selected, store.hasFreeTrial(selected) {
            "Payment is charged to your Apple Account when the free trial ends unless you cancel at least 24 hours before. The subscription then renews automatically unless it is canceled at least 24 hours before the end of the current period. Manage or cancel it in your Apple Account settings."
        } else {
            "Payment is charged to your Apple Account at confirmation. The subscription renews automatically unless it is canceled at least 24 hours before the end of the current period. Manage or cancel it in your Apple Account settings."
        }
        return Text(text).font(.caption).foregroundStyle(Theme.cream.opacity(0.65)).multilineTextAlignment(.center)
    }

    /// .footnote is 12 pt below Large; the legal row must stay >= 13 pt (SPEC).
    @ScaledMetric(relativeTo: .footnote) private var legalSize: CGFloat = 13

    private var legalLinks: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Spacing.m) { restore; manage; terms; privacy }.lineLimit(1)
                VStack(spacing: 0) {
                    HStack(spacing: Theme.Spacing.m) { restore; manage }
                    HStack(spacing: Theme.Spacing.m) { terms; privacy }
                }.lineLimit(1)
                VStack(spacing: 0) { restore; manage; terms; privacy }
            }
            RestoreResult(onGreen: true)
        }
        .font(.system(size: max(13, legalSize), weight: .semibold)).tint(Theme.creamSecondary).foregroundStyle(Theme.creamSecondary)
        .frame(maxWidth: .infinity)
    }

    private var restore: some View { RestoreButton(onGreen: true) }
    private var manage: some View { Button("Manage Subscription") { showManage = true }.frame(minHeight: Theme.minTapHeight) }
    private var terms: some View { Link("Terms", destination: AppLinks.terms).accessibilityLabel("Terms of Use").frame(minHeight: Theme.minTapHeight) }
    private var privacy: some View { Link("Privacy", destination: AppLinks.privacy).accessibilityLabel("Privacy Policy").frame(minHeight: Theme.minTapHeight) }
}

/// Cream capsule with forest label, for actions on green.
struct CreamCapsuleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.subheadline, design: .rounded, weight: .semibold))
            .foregroundStyle(Theme.forest)
            .padding(.horizontal, Theme.Spacing.m).frame(minHeight: Theme.chipHeight)
            .background(Theme.cream.opacity(configuration.isPressed ? 0.8 : 1), in: .capsule)
            .frame(minHeight: Theme.minTapHeight).contentShape(.rect)
    }
}

/// Forest capsule (cream in dark mode) for a secondary call to action on cream, e.g. "Write a reply".
struct ForestCapsuleStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.headline())
            .foregroundStyle(scheme == .dark ? Theme.forest : Theme.cream)
            .padding(.horizontal, Theme.Spacing.l).frame(minHeight: Theme.buttonHeight - Theme.Spacing.s)
            .background(scheme == .dark ? Theme.cream : Theme.forest, in: .capsule)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .frame(minHeight: Theme.minTapHeight).contentShape(.rect)
    }
}

/// Screen title in the Greenroom display font (native large titles cannot be rounded).
struct ScreenTitle: View {
    let key: LocalizedStringKey
    init(_ key: LocalizedStringKey) { self.key = key }
    var body: some View {
        Text(key).font(Theme.display()).foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.Spacing.screenMargin).padding(.top, Theme.Spacing.s)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Restore with visible result; always enabled (K2). `onGreen` styles the link for the paywall legal row; the result is then shown by `RestoreResult`.
struct RestoreButton: View {
    @Environment(EntitlementStore.self) private var store
    var onGreen = false

    var body: some View {
        // Spacing 0: an idle (empty) result must not add height to the Settings row.
        VStack(alignment: .leading, spacing: 0) {
            Button { Task { await store.restore() } } label: {
                if store.restoreState == .restoring { ProgressView() }
                else { Text(onGreen ? LocalizedStringKey("Restore") : LocalizedStringKey("Restore Purchases")) }
            }
            .accessibilityLabel("Restore Purchases")
            .frame(minHeight: onGreen ? Theme.minTapHeight : nil) // list rows are 52 pt tall on their own
            .disabled(store.restoreState == .restoring)
            if !onGreen, store.restoreState != .idle { RestoreResult(onGreen: false).padding(.bottom, Theme.Spacing.s) }
        }
    }
}

struct RestoreResult: View {
    @Environment(EntitlementStore.self) private var store
    var onGreen = false

    var body: some View {
        switch store.restoreState {
        case .restoredPro: Text("Pro restored.").font(.footnote).foregroundStyle(onGreen ? Theme.cream : Theme.success)
        case .nothingToRestore: Text("No purchases to restore.").font(.footnote).foregroundStyle(onGreen ? Theme.creamSecondary : Theme.secondaryText)
        case .failed(let m): Text(m).font(.footnote).foregroundStyle(onGreen ? Theme.cream : Theme.warning)
        default: EmptyView()
        }
    }
}
