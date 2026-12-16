import SwiftUI
import SwiftData

struct ComposeView: View {
    let env: AppEnvironment
    @Binding var draft: InboxItem?
    let openTones: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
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
    @State private var showPaywall = false
    private enum Field { case review, platform }
    @FocusState private var focus: Field?
    @State private var showTones = false
    /// Tracks the on-screen keyboard: it can close while a field keeps focus (a tap on the stars,
    /// an interactive scroll dismiss), and the compact typing layout must follow the keyboard, not focus.
    @State private var keyboardVisible = false
    private var editorFocused: Bool { focus != nil && keyboardVisible }

    /// Called after a draft file was removed, so the root can surface the next pending draft (D-04).
    private let draftsConsumed: () -> Void

    init(env: AppEnvironment, draft: Binding<InboxItem?>, draftsConsumed: @escaping () -> Void, openTones: @escaping () -> Void) {
        self.env = env
        _draft = draft
        self.draftsConsumed = draftsConsumed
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

    /// Bumped when the day changes or the app returns to the foreground, so the quota is read again.
    @State private var quotaTick = 0
    private var limitHit: Bool {
        _ = quotaTick
        return !entitlements.isPro && !UsageLimiter(defaults: env.defaults).canGenerate(isPro: false)
    }
    private var isEmpty: Bool { reviewText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                ScrollView {
                    if case .generating(let n) = flow.phase {
                        writingThread(count: n).padding(.top, Theme.Spacing.m).readableContentWidth()
                    } else {
                        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                            if typeSize.isAccessibilitySize && !editorFocused {
                                Text("Reply to a review").font(Theme.display()).foregroundStyle(Theme.text)
                                    .accessibilityAddTraits(.isHeader)
                                Text("Paste it in. Get one reply for each of your tones.")
                                    .font(.subheadline).foregroundStyle(Theme.secondaryText)
                            }
                            if platform == .other {
                                TextField("Platform name", text: $customPlatform)
                                    .focused($focus, equals: .platform)
                                    .frame(minHeight: Theme.minTapHeight)
                                    .padding(.horizontal, Theme.Spacing.m)
                                    .card(padding: 0)
                                    .onChange(of: customPlatform) { _, v in if v.count > 40 { customPlatform = String(v.prefix(40)) } }
                            }
                            reviewCard
                            // The keyboard leaves room for the review card only.
                            if availability.isAvailable { if !editorFocused { tonesRow } }
                            else { AvailabilityBanner(availability: availability) { recheckAvailability() } }
                            if case .failed = flow.phase, availability.isAvailable { ReplyFlowStatus(phase: flow.phase, retry: generate) }
                        }
                        .padding(.horizontal, Theme.Spacing.screenMargin)
                        .padding(.top, Theme.Spacing.m).padding(.bottom, Theme.Spacing.m)
                        .readableContentWidth()
                    }
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .background(Theme.background.ignoresSafeArea().onTapGesture { focus = nil })
            .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $route) { ResponsesView(route: $0, env: env) }
            .navigationDestination(isPresented: $showTones) { TonesView(snapshotDirectory: env.snapshotDirectory) }
        }
        .paywallPresentation(isPresented: $showPaywall)
        .onChange(of: scenePhase) { _, p in if p == .active { recheckAvailability(); quotaTick += 1 } }
        .task {
            // Posted at midnight and on clock or time zone changes: the free allowance may have reset.
            for await _ in NotificationCenter.default.notifications(named: UIApplication.significantTimeChangeNotification).map({ _ in }) {
                quotaTick += 1
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            // A hardware keyboard on iPad shows only the short shortcuts bar; that is not the software keyboard.
            let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect ?? .zero
            // The frame also changes while the keyboard slides off screen; only an on-screen frame counts.
            let screenHeight = (note.object as? UIScreen)?.bounds.height ?? .infinity
            keyboardVisible = frame.height > 120 && frame.minY < screenHeight - 1
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardVisible = false }
        .onChange(of: draft, initial: true) { _, _ in applyDraft() }
        .onChange(of: reviewText) { _, new in
            flow.clearFailure() // the old error was about the old text
            guard new.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            // Clearing the editor is the explicit discard (deferred while a generation is running).
            if let id = ownership.editorCleared(generating: flow.isGenerating) {
                // An undeletable file is remembered as consumed, so the next draft still surfaces.
                env.inbox?.consume(id: id)
                draftsConsumed()
            }
            applyDraft()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            // Collapsed while typing so the editor keeps the room.
            // At accessibility sizes the title scrolls with the content, so the fixed header does not crowd out the editor.
            if !editorFocused && !typeSize.isAccessibilitySize {
                Text("Reply to a review").font(Theme.display()).foregroundStyle(Theme.cream)
                Text("Paste it in. Get one reply for each of your tones.")
                    .font(.subheadline).foregroundStyle(Theme.creamSecondary)
            }
            platformChips.padding(.top, editorFocused ? 0 : Theme.Spacing.s)
        }
        .padding(.horizontal, Theme.Spacing.screenMargin)
        .padding(.top, Theme.Spacing.m).padding(.bottom, Theme.Spacing.l)
        .readableContentWidth()
        .greenHeader()
    }

    private var platformChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Spacing.s) {
                ForEach(ReviewPlatform.allCases) { p in
                    CapsuleChip(title: p.displayName, isSelected: platform == p) { platform = p }
                }
            }
        }
        .contentMargins(.horizontal, Theme.Spacing.screenMargin, for: .scrollContent)
        .padding(.horizontal, -Theme.Spacing.screenMargin)
        // Trailing fade hints that the chips scroll.
        .mask(LinearGradient(stops: [.init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                             startPoint: .leading, endPoint: .trailing))
    }

    private var reviewCard: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Customer review").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondaryText)
                Spacer()
                Button("Paste") { if let s = UIPasteboard.general.string, !s.isEmpty { reviewText = s } }
                    .font(.system(.subheadline, design: .rounded, weight: .semibold)).foregroundStyle(Theme.accent)
                    .frame(minHeight: Theme.minTapHeight)
            }
            .padding(.horizontal, Theme.Spacing.m)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $reviewText)
                    .focused($focus, equals: .review)
                    .accessibilityLabel("Customer review")
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: editorFocused ? 80 : 200)
                    .padding(.horizontal, Theme.Spacing.m - 5) // 5 pt is the editor's own text inset
                if reviewText.isEmpty {
                    Text("Paste the review here")
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.horizontal, Theme.Spacing.m).padding(.top, Theme.Spacing.s)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            if overLimit {
                Text("Shorten the review to \(PromptBuilder.reviewTextLimit.formatted()) characters.")
                    .font(.footnote).foregroundStyle(Theme.warning)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.Spacing.m).padding(.bottom, Theme.Spacing.xs)
            }
            Theme.separator.frame(height: 1)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) { stars; Spacer(); counter }
                VStack(alignment: .leading, spacing: 0) { stars; counter.padding(.bottom, Theme.Spacing.s) }
            }
            .padding(.leading, Theme.Spacing.xs + 1) // glyph (centered in its 44 pt target) lands on the 16 pt card padding
            .padding(.trailing, Theme.Spacing.m)
        }
        .card(padding: 0)
    }

    private var counter: some View {
        Text("\(reviewText.count) / \(PromptBuilder.reviewTextLimit)")
            .font(.footnote.monospacedDigit())
            .foregroundStyle(overLimit ? Theme.warning : Theme.secondaryText)
            .accessibilityLabel("\(reviewText.count) of \(PromptBuilder.reviewTextLimit) characters")
    }

    private var stars: some View {
        HStack(spacing: 0) {
            ForEach(1...5, id: \.self) { n in
                Button { rating = rating == n ? nil : n } label: {
                    Image(systemName: "star.fill")
                        .font(.system(size: 20))
                        .foregroundStyle((rating ?? 0) >= n ? Theme.accent : Theme.text.opacity(0.2))
                        .frame(minWidth: Theme.minTapHeight, minHeight: Theme.minTapHeight)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(n) stars")
                .accessibilityAddTraits(rating == n ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private var tonesRow: some View {
        if enabledTones.isEmpty {
            Button("No tones are turned on. Turn one on in Settings.", action: openTones)
                .frame(minHeight: Theme.minTapHeight)
        } else if tooManyTones {
            Text("At most \(ToneValidation.maxEnabledTones) tones can be on. Turn some off in Settings.")
                .foregroundStyle(Theme.warning)
        } else {
            Button { showTones = true } label: {
                HStack(spacing: Theme.Spacing.s) {
                    Text("Tones").font(.callout.weight(.semibold)).foregroundStyle(Theme.text)
                    Text(enabledTones.map(\.name).joined(separator: ", "))
                        .font(.subheadline).foregroundStyle(Theme.secondaryText).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondaryText)
                }
                .padding(.horizontal, Theme.Spacing.m)
                .frame(minHeight: 56)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .card(padding: 0)
        }
    }

    /// Writing state: the review quote and one skeleton per tone.
    private func writingThread(count: Int) -> some View {
        let names = Array(enabledTones.prefix(count)).map(\.name)
        return VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Text("Writing \(count) replies\u{2026}").font(Theme.display(.title)).foregroundStyle(Theme.text)
                .padding(.horizontal, Theme.Spacing.screenMargin)
            VStack(spacing: 0) {
                ThreadRow(kind: .ring, nodeY: 4, isFirst: true, isLast: names.isEmpty) {
                    ReviewQuote(title: quoteTitle, text: reviewText)
                }
                ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                    ThreadRow(kind: .dot, nodeY: 24, isFirst: false, isLast: i == names.count - 1) { SkeletonCard(title: name) }
                }
            }
        }
    }

    private var quoteTitle: Text {
        let name = platform == .other && !customPlatform.isEmpty ? customPlatform : platform.displayName
        if let n = rating { return Text("\(name) \u{00B7} \(n) stars") }
        return Text(name)
    }

    /// While typing: the button, then a keyboard-toolbar row with Done right above the keyboard.
    /// (`ToolbarItemGroup(placement: .keyboard)` does not render in this layout, so the row is drawn here.)
    @ViewBuilder private var bottomBar: some View {
        if availability.isAvailable || editorFocused {
            VStack(spacing: 0) {
                if availability.isAvailable {
                    VStack(spacing: Theme.Spacing.s) {
                        if !editorFocused {
                            if limitHit { caption("Today's free review is used.") }
                            else if isEmpty { caption("Paste a review to start") }
                            else if !entitlements.isPro { caption("Free: 1 review left today") }
                        }
                        if limitHit {
                            Button("See Pro") { showPaywall = true }.buttonStyle(PrimaryButtonStyle())
                        } else {
                            generateButton
                        }
                    }
                    .padding(.horizontal, Theme.Spacing.screenMargin)
                    .padding(.top, Theme.Spacing.s)
                    .padding(.bottom, editorFocused ? Theme.Spacing.s : 26) // ~28 pt to the floating tab bar
                    .readableContentWidth()
                }
                if editorFocused {
                    Button("Done") { focus = nil }
                        .font(Theme.headline()).foregroundStyle(Theme.accent)
                        .padding(.horizontal, Theme.Spacing.screenMargin)
                        .frame(maxWidth: .infinity, minHeight: Theme.minTapHeight, alignment: .trailing)
                        .background(Theme.surface)
                        .overlay(alignment: .top) { Theme.separator.frame(height: 1) }
                }
            }
            .background(Theme.background)
        }
    }

    private func caption(_ key: LocalizedStringKey) -> some View {
        Text(key).font(.footnote).foregroundStyle(Theme.secondaryText).multilineTextAlignment(.center)
    }

    private var generateButton: some View {
        Button(action: generate) {
            if case .generating(let n) = flow.phase {
                HStack { ProgressView().tint(Theme.onMarigold); Text("Writing \(n) replies\u{2026}") }
            } else {
                Text("Write \(enabledTones.count) replies")
            }
        }
        .buttonStyle(PrimaryButtonStyle())
        .accessibilityIdentifier("Write replies")
        .disabled(!canGenerate)
    }

    /// Re-reads the model state; an "unavailable" card is stale once the model is back.
    private func recheckAvailability() {
        availability = env.generator.availability()
        if availability.isAvailable { flow.clearFailure(onlyUnavailable: true) }
    }

    private func generate() {
        focus = nil
        let snapshots = enabledTones.map { ToneSnapshot(id: $0.id, name: $0.name, emoji: $0.emoji, instruction: $0.instruction) }
        let custom = platform == .other ? customPlatform.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        let submittedText = reviewText, submittedRating = rating, draftID = ownership.applied
        Task {
            let out = await flow.generate(reviewText: submittedText, platform: platform,
                                          customPlatformName: custom?.isEmpty == false ? custom : nil,
                                          starRating: submittedRating, tones: snapshots, isPro: entitlements.isPro, context: context)
            // A model that went away mid-generation shows the banner with its steps, not only the card.
            availability = env.generator.availability()
            let consumed = ownership.generationEnded(submitted: draftID, saved: out != nil)
            for id in consumed { env.inbox?.consume(id: id) }
            if let out {
                route = ResponsesRoute(session: out.session, failures: out.failures)
                // Keep anything the user typed while the model was working.
                if reviewText == submittedText { reviewText = "" }
                if rating == submittedRating { rating = nil }
            }
            // After the editor was emptied above, so the next draft applies at once.
            if !consumed.isEmpty { draftsConsumed() }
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
