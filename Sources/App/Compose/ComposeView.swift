import SwiftUI
import SwiftData

struct ComposeView: View {
    let env: AppEnvironment
    @Binding var draft: InboxItem?
    let openTones: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(EntitlementStore.self) private var entitlements
    @Query(sort: \ToneConfig.sortOrder) private var tones: [ToneConfig]
    @State private var flow: ReplyFlow
    @State private var availability: AIAvailability
    @State private var reviewText = ""
    @State private var platform: ReviewPlatform = .google
    @State private var customPlatform = ""
    @State private var rating: Int?
    @State private var route: ResponsesRoute?
    /// Inbox draft owned by the editor; its file is removed only after the review is saved or discarded.
    @State private var ownership = DraftOwnership()
    @FocusState private var editorFocused: Bool

    init(env: AppEnvironment, draft: Binding<InboxItem?>, openTones: @escaping () -> Void) {
        self.env = env
        _draft = draft
        self.openTones = openTones
        _flow = State(initialValue: ReplyFlow(generator: env.generator, defaults: env.defaults, gate: env.gate))
        _availability = State(initialValue: env.generator.availability())
    }

    private var enabledTones: [ToneConfig] { tones.filter(\.isEnabled) }
    private var overLimit: Bool { reviewText.count > PromptBuilder.reviewTextLimit }
    private var tooManyTones: Bool { enabledTones.count > ToneValidation.maxEnabledTones }
    private var canGenerate: Bool {
        availability.isAvailable && !reviewText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !overLimit && !enabledTones.isEmpty && !tooManyTones && !flow.isGenerating && !env.gate.isBusy
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                    Text("Reply to a review").font(Theme.display()).foregroundStyle(Theme.text)
                    if !availability.isAvailable {
                        AvailabilityBanner(availability: availability) { availability = env.generator.availability() }
                    }
                    platformPills
                    if platform == .other {
                        TextField("Platform name", text: $customPlatform)
                            .frame(minHeight: Theme.minTapHeight)
                            .padding(.horizontal, Theme.Spacing.m)
                            .background(Theme.surface, in: .rect(cornerRadius: Theme.cornerRadius))
                            .onChange(of: customPlatform) { _, v in if v.count > 40 { customPlatform = String(v.prefix(40)) } }
                    }
                    ratingRow
                    editor
                    tonesNote
                    ReplyFlowStatus(phase: flow.phase, retry: generate)
                    generateButton
                }
                .padding(Theme.Spacing.m)
                .readableContentWidth()
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $route) { ResponsesView(route: $0, env: env) }
        }
        .onChange(of: scenePhase) { _, p in if p == .active { availability = env.generator.availability() } }
        .onChange(of: draft, initial: true) { _, _ in applyDraft() }
        .onChange(of: reviewText) { _, new in
            guard new.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            // Clearing the editor is the explicit discard (deferred while a generation is running).
            if let id = ownership.editorCleared(generating: flow.isGenerating) { env.inbox?.remove(id: id) }
            applyDraft()
        }
    }

    private var platformPills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Spacing.s) {
                ForEach(ReviewPlatform.allCases) { p in
                    Button { platform = p } label: {
                        Label(p.displayName, systemImage: p.icon)
                            .padding(.horizontal, Theme.Spacing.m)
                            .frame(minHeight: Theme.minTapHeight)
                            .foregroundStyle(platform == p ? Theme.onAccent : Theme.text)
                            .background(platform == p ? Theme.accent : Theme.surface, in: .capsule)
                            .overlay(Capsule().stroke(Theme.separator))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(platform == p ? .isSelected : [])
                }
            }
            .padding(.horizontal, Theme.Spacing.m)
        }
        // Pills run to the screen edge: cancel the parent's horizontal padding.
        .padding(.horizontal, -Theme.Spacing.m)
    }

    private var ratingRow: some View {
        HStack(spacing: 0) {
            Text("Star rating (optional)").foregroundStyle(Theme.secondaryText)
            Spacer()
            ForEach(1...5, id: \.self) { n in
                Button { rating = rating == n ? nil : n } label: {
                    Image(systemName: (rating ?? 0) >= n ? "star.fill" : "star")
                        .foregroundStyle(Theme.accent)
                        .frame(minWidth: Theme.minTapHeight, minHeight: Theme.minTapHeight)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(n) stars")
                .accessibilityAddTraits(rating == n ? .isSelected : [])
            }
        }
    }

    private var editor: some View {
        VStack(alignment: .trailing, spacing: Theme.Spacing.xs) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $reviewText)
                    .focused($editorFocused)
                    .toolbar {
                        ToolbarItemGroup(placement: .keyboard) {
                            Spacer()
                            Button("Done") { editorFocused = false }
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 180)
                    .padding(Theme.Spacing.s)
                if reviewText.isEmpty {
                    Text("Paste the review here")
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.horizontal, Theme.Spacing.m).padding(.vertical, Theme.Spacing.m)
                        .allowsHitTesting(false)
                }
            }
            .background(Theme.surface, in: .rect(cornerRadius: Theme.cornerRadius))
            .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius).stroke(Theme.separator))
            if overLimit {
                Text("Shorten the review to \(PromptBuilder.reviewTextLimit.formatted()) characters.")
                    .font(.footnote).foregroundStyle(Theme.warning)
            }
            Text("\(reviewText.count) / \(PromptBuilder.reviewTextLimit)")
                .font(.footnote)
                .foregroundStyle(overLimit ? Theme.warning : Theme.secondaryText)
                .accessibilityLabel("\(reviewText.count) of \(PromptBuilder.reviewTextLimit) characters")
        }
    }

    @ViewBuilder private var tonesNote: some View {
        if enabledTones.isEmpty {
            Button("No tones are turned on. Turn one on in Settings.", action: openTones)
                .frame(minHeight: Theme.minTapHeight)
        } else if tooManyTones {
            Text("At most \(ToneValidation.maxEnabledTones) tones can be on. Turn some off in Settings.")
                .foregroundStyle(Theme.warning)
        } else {
            let count = String(localized: "\(enabledTones.count) tones on")
            Text("\(count): \(enabledTones.map { "\($0.emoji) \($0.name)" }.joined(separator: ", "))")
                .font(.footnote).foregroundStyle(Theme.secondaryText)
        }
    }

    private var generateButton: some View {
        Button(action: generate) {
            if case .generating(let n) = flow.phase {
                HStack { ProgressView().tint(Theme.onAccent); Text("Writing \(n) replies…") }
            } else {
                Text("Write replies")
            }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(!canGenerate)
    }

    private func generate() {
        editorFocused = false
        let snapshots = enabledTones.map { ToneSnapshot(id: $0.id, name: $0.name, emoji: $0.emoji, instruction: $0.instruction) }
        let custom = platform == .other ? customPlatform.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        let submittedText = reviewText, submittedRating = rating, draftID = ownership.applied
        Task {
            let out = await flow.generate(reviewText: submittedText, platform: platform,
                                          customPlatformName: custom?.isEmpty == false ? custom : nil,
                                          starRating: submittedRating, tones: snapshots, isPro: entitlements.isPro, context: context)
            for id in ownership.generationEnded(submitted: draftID, saved: out != nil) { env.inbox?.remove(id: id) }
            if let out {
                route = ResponsesRoute(session: out.session, failures: out.failures)
                // Keep anything the user typed while the model was working.
                if reviewText == submittedText { reviewText = "" }
                if rating == submittedRating { rating = nil }
            }
            applyDraft()
        }
    }

    /// An occupied editor is never overwritten: the draft stays pending (its file stays in the inbox)
    /// and is applied once the editor is empty.
    private func applyDraft() {
        guard let d = draft, !flow.isGenerating else { return }
        if d.id == ownership.applied { draft = nil; return }
        guard reviewText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        reviewText = d.reviewText
        platform = ReviewPlatform(rawValue: d.platformRaw) ?? .other
        customPlatform = d.customPlatformName ?? ""
        rating = d.starRating
        ownership.apply(d.id)
        draft = nil
    }
}
