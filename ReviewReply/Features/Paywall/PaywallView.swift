import SwiftUI
import StoreKit

/// Native StoreKit 2 paywall — no third-party SDK.
struct PaywallView: View {

    let onDismiss: () -> Void
    let isOnboarding: Bool

    @Environment(StoreService.self) private var store
    @State private var purchaseError: String?
    @State private var selectedProduct: Product?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 28) {
                    heroSection
                    featuresSection
                    productCards
                    if let error = purchaseError {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(Theme.Colors.error)
                    }
                }
                .padding(.horizontal, 24)
            }
            // .safeAreaInset properly insets scroll content AND indicators (#29)
            .safeAreaInset(edge: .bottom, spacing: 0) { stickyButtons }
            .background {
                ZStack {
                    Color(.systemBackground)
                    // Background glow
                    Circle()
                        .fill(Theme.Colors.primary.opacity(0.07))
                        .frame(width: 300, height: 300)
                        .blur(radius: 100)
                        .offset(x: -80, y: -200)
                }
                .ignoresSafeArea()
            }
            .toolbar {
                if !isOnboarding {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { onDismiss() } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(Color(.secondaryLabel))
                        }
                        .accessibilityLabel("Close")
                    }
                }
            }
        }
        .task {
            if store.products.isEmpty {
                await store.refreshState()
            }
            // Default to annual if available
            selectedProduct = store.annualProduct ?? store.monthlyProduct
        }
    }

    // MARK: - Hero

    private var heroSection: some View {
        VStack(spacing: 10) {
            Image(systemName: "star.bubble.fill")
                .font(.system(size: 52))
                .foregroundStyle(Theme.Gradients.aiGlow)
                .padding(.top, 24)

            Text("ReviewReply Pro")
                .font(.system(size: 30, weight: .heavy, design: .rounded))

            Text("Unlimited professional replies.\nNo daily limits.")
                .font(.system(size: 16))
                .foregroundStyle(Color(.secondaryLabel))
                .multilineTextAlignment(.center)
        }
    }

    // MARK: - Features

    private let features: [(String, String)] = [
        ("Unlimited replies per day",     "infinity"),
        ("All response tones",            "slider.horizontal.3"),
        ("Full history access",           "clock"),
        ("Keyboard & Share extensions",   "keyboard"),
        ("Priority on-device processing", "bolt.fill")
    ]

    private var featuresSection: some View {
        VStack(spacing: 12) {
            ForEach(features, id: \.0) { label, icon in
                HStack(spacing: 12) {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Theme.Colors.primary)
                        .frame(width: 24)
                    Text(label)
                        .font(.system(size: 15))
                        .foregroundStyle(Color(.label))
                    Spacer()
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.Colors.success)
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: Theme.Layout.cardCornerRadius)
                .fill(Color(.secondarySystemBackground))
        )
    }

    // MARK: - Product Cards

    private var productCards: some View {
        VStack(spacing: 12) {
            if !store.products.isEmpty {
                // ── Loaded ────────────────────────────────────────────────
                ForEach(store.products) { product in
                    ProductCard(
                        product: product,
                        isSelected: selectedProduct?.id == product.id,
                        savingsLabel: product.id == StoreProducts.annual ? store.annualSavingsLabel : nil,
                        trialLabel: introductoryOfferLabel(for: product)
                    ) {
                        withAnimation(.spring(response: 0.25)) { selectedProduct = product }
                    }
                }
            } else if store.isLoadingProducts {
                // ── Loading ───────────────────────────────────────────────
                // isLoadingProducts is true from StoreService.init() through the
                // first loadProducts() completion, so the spinner shows immediately
                // on first presentation — no local "did load" flag needed.
                VStack(spacing: 12) {
                    ProgressView()
                        .scaleEffect(1.2)
                    Text("Loading plans…")
                        .font(.footnote)
                        .foregroundStyle(Color(.secondaryLabel))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 32)
            } else {
                // ── Failed / sandbox not configured ───────────────────────
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 28))
                        .foregroundStyle(Color(.secondaryLabel))
                    Text("Plans couldn't load.")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color(.label))
                    Text("Check your internet connection or try again.")
                        .font(.caption)
                        .foregroundStyle(Color(.secondaryLabel))
                        .multilineTextAlignment(.center)
                    Button {
                        Task { await store.refreshState() }
                    } label: {
                        Text("Retry")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.Colors.primary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 32)
            }
        }
    }

    /// Returns a localised trial badge string like "7-day free trial" if the product
    /// has a free introductory offer, otherwise nil.
    private func introductoryOfferLabel(for product: Product) -> String? {
        guard let offer = product.subscription?.introductoryOffer,
              offer.paymentMode == .freeTrial else { return nil }
        let p = offer.period
        switch p.unit {
        case .day:   return "\(p.value)-day free trial"
        case .week:  return "\(p.value)-week free trial"
        case .month: return "\(p.value)-month free trial"
        case .year:  return "\(p.value)-year free trial"
        @unknown default: return "Free trial"
        }
    }

    // MARK: - Sticky CTA

    private var stickyButtons: some View {
        VStack(spacing: 12) {
            Button {
                Task { await purchaseSelected() }
            } label: {
                HStack(spacing: 8) {
                    if store.isLoading {
                        ProgressView().tint(.white).scaleEffect(0.85)
                    }
                    Text(store.isLoading ? "Processing…" : "Subscribe Now")
                }
            }
            .buttonStyle(PrimaryButtonStyle(isLoading: store.isLoading || selectedProduct == nil))
            .disabled(selectedProduct == nil || store.isLoading)

            if isOnboarding {
                Button("Start Free — 1 Reply/Day") { onDismiss() }
                    .font(.footnote)
                    .foregroundStyle(Color(.secondaryLabel))
            }

            HStack(spacing: 12) {
                Link("Terms of Use", destination: URL(string: "https://fluxrtx18-source.github.io/reviewreply/terms/")!)
                Text("•")
                Link("Privacy Policy", destination: URL(string: "https://fluxrtx18-source.github.io/reviewreply/privacy/")!)
                Text("•")
                Button("Restore Purchases") {
                    Task {
                        do {
                            try await store.restorePurchases()
                            if store.isPremium {
                                onDismiss()
                            } else {
                                purchaseError = "No active subscription found."
                            }
                        } catch {
                            purchaseError = "Restore failed. Please try again."
                        }
                    }
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(Color(.secondaryLabel))
            .tint(Color(.secondaryLabel))

            Text("Payment will be charged to your Apple ID. Subscriptions auto-renew unless cancelled at least 24 hours before the end of the current period.")
                .font(.system(size: 10))
                .foregroundStyle(Color(.quaternaryLabel))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 36)
        .background(
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()
        )
    }

    // MARK: - Purchase Logic

    private func purchaseSelected() async {
        guard let product = selectedProduct else { return }
        purchaseError = nil
        do {
            let success = try await store.purchase(product)
            if success { onDismiss() }
        } catch is StoreKitError {
            purchaseError = "Something went wrong with the App Store. Please try again."
        } catch {
            purchaseError = "Purchase couldn't be completed. Please try again."
        }
    }
}

// MARK: - Product Card

private struct ProductCard: View {

    let product: Product
    let isSelected: Bool
    let savingsLabel: String?
    let trialLabel: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                // Radio
                ZStack {
                    Circle()
                        .strokeBorder(isSelected ? Theme.Colors.primary : Color(.systemFill), lineWidth: 2)
                        .frame(width: 22, height: 22)
                    if isSelected {
                        Circle()
                            .fill(Theme.Colors.primary)
                            .frame(width: 12, height: 12)
                    }
                }

                // Details
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(product.displayName)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color(.label))
                        if let badge = savingsLabel {
                            Text(badge)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Theme.Colors.success))
                        }
                        if let trial = trialLabel {
                            Text(trial)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.Colors.primary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Theme.Colors.primary.opacity(0.1)))
                        }
                    }
                    Text(product.description)
                        .font(.caption)
                        .foregroundStyle(Color(.secondaryLabel))
                        .lineLimit(1)
                }

                Spacer()

                // Price
                Text(product.displayPrice)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(isSelected ? Theme.Colors.primary : Color(.label))
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: Theme.Layout.cardCornerRadius)
                    .fill(Color(.secondarySystemBackground))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Layout.cardCornerRadius)
                            .strokeBorder(
                                isSelected ? Theme.Colors.primary : Color.clear,
                                lineWidth: 2
                            )
                    )
            )
        }
        .buttonStyle(.plain)
    }
}

#Preview {
    PaywallView(onDismiss: {}, isOnboarding: true)
        .environment(StoreService.shared)
}
