import SwiftUI
import SwiftData

struct ResponsesView: View {
    let route: ResponsesRoute
    let env: AppEnvironment

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(EntitlementStore.self) private var entitlements
    @Query(sort: \ToneConfig.sortOrder) private var tones: [ToneConfig]
    @State private var flow: ReplyFlow
    @State private var failures: [ReplyFlow.ToneFailure]
    @State private var copiedID: UUID?
    @State private var lastWasFreeRetry = false
    /// Names of the tones in the running generation (a retry covers only the failed ones).
    @State private var submittedNames: [String] = []

    init(route: ResponsesRoute, env: AppEnvironment) {
        self.route = route
        self.env = env
        _flow = State(initialValue: ReplyFlow(generator: env.generator, defaults: env.defaults, gate: env.gate))
        _failures = State(initialValue: route.failures)
    }

    private var session: ReviewSession { route.session }
    private var sessionGone: Bool { session.modelContext == nil || session.isDeleted }
    private var responses: [SavedResponse] { session.orderedResponses(toneOrder: tones.map(\.id)) }
    private var enabledTones: [ToneConfig] { tones.filter(\.isEnabled) }

    /// K3: the reply is in the app language when the review's own language was not usable.
    private var fallbackLanguage: ReplyLanguage? {
        guard let code = session.languageCode, LanguageSelection.detectLanguage(session.reviewText) != code else { return nil }
        return ReplyLanguage(code: code, isFallback: true)
    }

    private var platformName: String {
        if session.platform == .other, let n = session.customPlatformName, !n.isEmpty { return n }
        return session.platform.displayName
    }

    private var generatingCount: Int? { if case .generating(let n) = flow.phase { n } else { nil } }
    private var failureItems: Bool {
        !failures.isEmpty || !session.pendingFreeRetryTones.isEmpty
    }
    private var tooManyTones: Bool { enabledTones.count > ToneValidation.maxEnabledTones }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    if let n = generatingCount {
                        Text("Writing \(n) replies\u{2026}").font(Theme.display()).foregroundStyle(Theme.text)
                    } else {
                        Text("\(responses.count) replies").font(Theme.display()).foregroundStyle(Theme.text)
                    }
                    if let lang = fallbackLanguage {
                        Text("Replied in \(lang.displayName)").font(.footnote).foregroundStyle(Theme.secondaryText)
                    }
                    if !responses.isEmpty { AIDisclosureNote() }
                    // Free users learn this before tapping Regenerate in the toolbar.
                    if !entitlements.isPro {
                        Text("Regenerating counts as a new review.").font(.footnote).foregroundStyle(Theme.secondaryText)
                    }
                    ReplyFlowStatus(phase: flow.phase, freeRetry: lastWasFreeRetry, retry: lastWasFreeRetry ? retryFailed : regenerate)
                        .padding(.top, Theme.Spacing.s)
                    if tooManyTones {
                        Text("At most \(ToneValidation.maxEnabledTones) tones can be on. Turn some off in Settings.")
                            .font(.footnote).foregroundStyle(Theme.warning)
                    }
                }
                .padding(.horizontal, Theme.Spacing.screenMargin)
                // The thread owns its margins: line at x = 28, cards from 44 to the 20 pt trailing margin.
                thread.padding(.top, Theme.Spacing.m)
            }
            .padding(.bottom, Theme.Spacing.l)
            .readableContentWidth()
        }
        .background(Theme.background.ignoresSafeArea())
        // Opaque bar so the thread never scrolls visibly under the status bar and the back/regenerate buttons.
        .toolbarBackground(Theme.background, for: .navigationBar)
        .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        .navigationTitle("Replies")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // The nav bar keeps the "Replies" identifier; the large title below replaces its visible text.
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: regenerate) { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Regenerate")
                    .disabled(flow.isGenerating || env.gate.isBusy || enabledTones.isEmpty || tooManyTones)
            }
        }
        .tint(Theme.tabTint)
        .onChange(of: sessionGone, initial: true) { _, gone in if gone { dismiss() } }
    }

    /// Review quote, then one node per reply (or skeleton while writing), then the failed tones.
    private var thread: some View {
        let skeletons = generatingCount == nil ? [] : submittedNames
        let showFailures = generatingCount == nil && failureItems
        let total = 1 + (generatingCount == nil ? responses.count : skeletons.count) + (showFailures ? 1 : 0)
        return VStack(spacing: 0) {
            ThreadRow(kind: .ring, nodeY: 4, isFirst: true, isLast: total == 1) {
                ReviewQuote(title: ratingTitle, text: session.reviewText)
            }
            if generatingCount == nil {
                ForEach(Array(responses.enumerated()), id: \.element.id) { i, r in
                    ThreadRow(kind: .dot, nodeY: 24, isFirst: false, isLast: i + 2 == total) { card(r) }
                }
                if showFailures {
                    ThreadRow(kind: .mutedRing, nodeY: 24, isFirst: false, isLast: true) { failureCard }
                }
            } else {
                ForEach(Array(skeletons.enumerated()), id: \.offset) { i, name in
                    ThreadRow(kind: .dot, nodeY: 24, isFirst: false, isLast: i + 2 == total) { SkeletonCard(title: name) }
                }
            }
        }
    }

    private var ratingTitle: Text {
        if let n = session.starRating { Text("\(platformName) \u{00B7} \(n) stars") } else { Text(platformName) }
    }

    /// Failed tones of this review; the stored set survives navigation, the error text only this visit.
    @ViewBuilder private var failureCard: some View {
        let pending = session.pendingFreeRetryTones
        let shown = failures
        let extra = pending.filter { t in !shown.contains { $0.tone.id == t.id } }
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            ForEach(shown) { f in
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text(f.tone.name).font(Theme.headline()).foregroundStyle(Theme.text)
                    Text(f.error.message).font(.callout).foregroundStyle(Theme.warning)
                }
            }
            ForEach(extra) { t in Text(t.name).font(Theme.headline()).foregroundStyle(Theme.text) }
            if !pending.isEmpty {
                ForestCapsuleButton(title: "Try again", systemImage: "arrow.clockwise", action: retryFailed)
                    .disabled(flow.isGenerating || env.gate.isBusy)
            }
        }
        .card()
    }

    private func card(_ r: SavedResponse) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(r.toneName).font(Theme.headline()).foregroundStyle(Theme.text)
            Text(r.responseText).font(.callout).foregroundStyle(Theme.text).textSelection(.enabled)
            if !r.keyPoints.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    ForEach(r.keyPoints, id: \.self) { Label($0, systemImage: "checkmark").font(.footnote) }
                }
                .foregroundStyle(Theme.secondaryText)
            }
            HStack(spacing: 0) {
                CopyCapsule(isCopied: copiedID == r.id) { copy(r) }
                Spacer(minLength: Theme.Spacing.s)
                ShareLink(item: r.responseText) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.accent)
                        .frame(width: Theme.chipHeight, height: Theme.chipHeight)
                        .background(Theme.text.opacity(0.07), in: .circle)
                        .frame(width: Theme.minTapHeight, height: Theme.minTapHeight)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Share")
                IconCircleButton(systemImage: r.isFavorite ? "heart.fill" : "heart",
                                 label: r.isFavorite ? "Remove from favorites" : "Add to favorites") {
                    r.isFavorite.toggle()
                }
            }
            .padding(.top, Theme.Spacing.xs)
        }
        .card()
    }

    private func copy(_ r: SavedResponse) {
        UIPasteboard.general.string = r.responseText
        copiedID = r.id
        Task {
            try? await Task.sleep(for: .seconds(2))
            if copiedID == r.id { copiedID = nil }
        }
    }

    /// J2: the failed tones of this review, with the original inputs, at no charge.
    private func retryFailed() {
        guard !sessionGone else { dismiss(); return }
        // Same group ReplyFlow sends, so the placeholders match the tones being written.
        let snapshots = session.nextFreeRetryGroup.tones
        lastWasFreeRetry = true
        submittedNames = snapshots.map(\.name)
        Task {
            if let out = await flow.generate(reviewText: session.reviewText, platform: session.platform,
                                             customPlatformName: session.customPlatformName, starRating: session.starRating,
                                             tones: snapshots, isPro: entitlements.isPro, context: context,
                                             replacing: session, freeRetry: true) {
                failures = out.failures
            }
        }
    }

    private func regenerate() {
        guard !sessionGone else { dismiss(); return }
        lastWasFreeRetry = false
        let snapshots = enabledTones.map { ToneSnapshot(id: $0.id, name: $0.name, emoji: $0.emoji, instruction: $0.instruction) }
        submittedNames = snapshots.map(\.name)
        Task {
            if let out = await flow.generate(reviewText: session.reviewText, platform: session.platform,
                                             customPlatformName: session.customPlatformName, starRating: session.starRating,
                                             tones: snapshots, isPro: entitlements.isPro, context: context, replacing: session) {
                failures = out.failures
            }
        }
    }
}

// MARK: - Thread pieces (also used by Compose while writing)

enum ThreadNodeKind { case ring, dot, mutedRing }

/// One item of the Replies thread: a 2 pt line at x = 28 with a 10 pt node, content inset to x = 44.
struct ThreadRow<Content: View>: View {
    let kind: ThreadNodeKind
    let nodeY: CGFloat
    let isFirst: Bool
    let isLast: Bool
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ZStack(alignment: .topLeading) {
                if isLast && !isFirst {
                    Theme.thread.frame(width: 2, height: nodeY).padding(.leading, 27)
                } else if !(isLast && isFirst) {
                    Theme.thread.frame(width: 2).padding(.leading, 27).padding(.top, isFirst ? nodeY : 0)
                }
                node.padding(.leading, 23).padding(.top, nodeY - 5)
            }
            .frame(width: 44, alignment: .topLeading)
            .accessibilityHidden(true)
            content.padding(.bottom, Theme.Spacing.m).padding(.trailing, Theme.Spacing.screenMargin)
        }
    }

    @ViewBuilder private var node: some View {
        switch kind {
        case .ring:
            Circle().fill(Theme.background).overlay(Circle().strokeBorder(Theme.accent, lineWidth: 2)).frame(width: 10, height: 10)
        case .mutedRing:
            Circle().fill(Theme.background).overlay(Circle().strokeBorder(Theme.secondaryText, lineWidth: 2)).frame(width: 10, height: 10)
        case .dot:
            Circle().fill(Theme.marigold).frame(width: 10, height: 10)
                .background(Circle().fill(Theme.background).frame(width: 14, height: 14)) // 2 pt halo, no layout change
        }
    }
}

/// Review quote at the head of the thread: "Google \u{00B7} 3 stars" and the review clamped to two lines.
struct ReviewQuote: View {
    let title: Text
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            title.font(.footnote.weight(.semibold)).foregroundStyle(Theme.text)
            Text(text).font(.subheadline).lineLimit(2).foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Placeholder card while a tone is being written.
struct SkeletonCard: View {
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(Theme.headline()).foregroundStyle(Theme.text)
            ForEach([1.0, 0.98, 0.7], id: \.self) { w in
                RoundedRectangle(cornerRadius: 6).fill(Theme.text.opacity(0.08)).frame(height: 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .scaleEffect(x: w, anchor: .leading)
            }
        }
        .card()
        .accessibilityElement(children: .combine)
    }
}

/// Forest capsule button (cream fill in dark), the same look as `CopyCapsule`.
struct ForestCapsuleButton: View {
    let title: LocalizedStringKey
    let systemImage: String
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                .foregroundStyle(scheme == .dark ? Theme.forest : Theme.cream)
                .padding(.horizontal, Theme.Spacing.m)
                .frame(minHeight: Theme.chipHeight)
                .background(scheme == .dark ? Theme.cream : Theme.forest, in: .capsule)
                .frame(minHeight: Theme.minTapHeight)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
