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

    init(route: ResponsesRoute, env: AppEnvironment) {
        self.route = route
        self.env = env
        _flow = State(initialValue: ReplyFlow(generator: env.generator, defaults: env.defaults, gate: env.gate))
        _failures = State(initialValue: route.failures)
    }

    private var session: ReviewSession { route.session }
    private var sessionGone: Bool { session.modelContext == nil || session.isDeleted }
    private var responses: [SavedResponse] { session.responses.sorted { $0.createdAt < $1.createdAt } }
    private var enabledTones: [ToneConfig] { tones.filter(\.isEnabled) }

    /// K3: the reply is in the app language when the review's own language was not usable.
    private var fallbackLanguage: ReplyLanguage? {
        guard let code = session.languageCode, LanguageSelection.detectLanguage(session.reviewText) != code else { return nil }
        return ReplyLanguage(code: code, isFallback: true)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                Text(session.reviewText).lineLimit(4).foregroundStyle(Theme.secondaryText).card()
                if let lang = fallbackLanguage {
                    Text("Replied in \(lang.displayName)").font(.footnote).foregroundStyle(Theme.secondaryText)
                }
                ForEach(responses) { card($0) }
                failureCard
                ReplyFlowStatus(phase: flow.phase, retry: lastWasFreeRetry ? retryFailed : regenerate)
                regenerateButton
            }
            .padding(Theme.Spacing.m)
            .readableContentWidth()
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Replies")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: sessionGone, initial: true) { _, gone in if gone { dismiss() } }
    }

    /// Failed tones of this review; the stored set survives navigation, the error text only this visit.
    @ViewBuilder private var failureCard: some View {
        let pending = session.pendingFreeRetryTones
        let shown = failures
        let extra = pending.filter { t in !shown.contains { $0.tone.id == t.id } }
        if !shown.isEmpty || !extra.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                ForEach(shown) { f in
                    Label("\(f.tone.emoji) \(f.tone.name): \(f.error.message)", systemImage: "exclamationmark.triangle")
                }
                ForEach(extra) { t in Label("\(t.emoji) \(t.name)", systemImage: "exclamationmark.triangle") }
                if !pending.isEmpty {
                    Button("Try again", action: retryFailed)
                        .frame(minHeight: Theme.minTapHeight)
                        .disabled(flow.isGenerating || env.gate.isBusy)
                }
            }
            .foregroundStyle(Theme.warning)
            .card()
        }
    }

    private func card(_ r: SavedResponse) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack {
                Text("\(r.toneEmoji) \(r.toneName)").font(.headline).foregroundStyle(Theme.text)
                Spacer()
                Button { r.isFavorite.toggle() } label: {
                    Image(systemName: r.isFavorite ? "heart.fill" : "heart")
                        .foregroundStyle(Theme.accent)
                        .frame(minWidth: Theme.minTapHeight, minHeight: Theme.minTapHeight)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(r.isFavorite ? "Remove from favorites" : "Add to favorites")
            }
            Text(r.responseText).foregroundStyle(Theme.text).textSelection(.enabled)
            if !r.keyPoints.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    ForEach(r.keyPoints, id: \.self) { Label($0, systemImage: "checkmark").font(.footnote) }
                }
                .foregroundStyle(Theme.secondaryText)
            }
            HStack {
                Button { copy(r) } label: {
                    if copiedID == r.id { Label("Copied", systemImage: "checkmark").foregroundStyle(Theme.success) }
                    else { Label("Copy", systemImage: "doc.on.doc") }
                }
                ShareLink(item: r.responseText) { Label("Share", systemImage: "square.and.arrow.up") }
            }
            .buttonStyle(.bordered).tint(Theme.accent)
            .frame(minHeight: Theme.minTapHeight)
        }
        .card()
    }

    private var regenerateButton: some View {
        VStack(spacing: Theme.Spacing.xs) {
            Button(action: regenerate) {
                if case .generating(let n) = flow.phase { HStack { ProgressView(); Text("Writing \(n) replies…") } }
                else { Label("Regenerate", systemImage: "arrow.clockwise") }
            }
            .buttonStyle(.bordered).controlSize(.large).tint(Theme.accent)
            .disabled(flow.isGenerating || env.gate.isBusy || enabledTones.isEmpty || enabledTones.count > ToneValidation.maxEnabledTones)
            if enabledTones.count > ToneValidation.maxEnabledTones {
                Text("At most \(ToneValidation.maxEnabledTones) tones can be on. Turn some off in Settings.")
                    .font(.footnote).foregroundStyle(Theme.warning)
            }
        }
        .frame(maxWidth: .infinity)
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
        let snapshots = session.pendingFreeRetryTones
        lastWasFreeRetry = true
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
        Task {
            if let out = await flow.generate(reviewText: session.reviewText, platform: session.platform,
                                             customPlatformName: session.customPlatformName, starRating: session.starRating,
                                             tones: snapshots, isPro: entitlements.isPro, context: context, replacing: session) {
                failures = out.failures
            }
        }
    }
}
