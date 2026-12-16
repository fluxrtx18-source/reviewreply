import SwiftUI
import SwiftData

struct HistoryView: View {
    let env: AppEnvironment
    /// Called by the empty state's "Write a reply" button; the tab container switches to Compose.
    var onWriteReply: () -> Void = {}

    @Environment(\.modelContext) private var context
    @Query(sort: \ReviewSession.createdAt, order: .reverse) private var sessions: [ReviewSession]
    @State private var search = ""
    @State private var favoritesOnly = false

    /// In-memory filtering (amendment 7): review text, platform name and custom platform name.
    private var filtered: [ReviewSession] {
        sessions.filter { s in
            (!favoritesOnly || s.responses.contains(where: \.isFavorite))
                && (search.isEmpty || s.reviewText.localizedStandardContains(search)
                    || s.platformRaw.localizedStandardContains(search)
                    || (s.customPlatformName?.localizedStandardContains(search) ?? false))
        }
    }

    private var groups: [(day: Date, items: [ReviewSession])] {
        Dictionary(grouping: filtered) { Calendar.current.startOfDay(for: $0.createdAt) }
            .map { (day: $0.key, items: $0.value) }
            .sorted { $0.day > $1.day }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 0) {
                    ScreenTitle("History")
                    Button { favoritesOnly.toggle() } label: {
                        Image(systemName: favoritesOnly ? "heart.fill" : "heart")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.accent)
                            .frame(width: Theme.chipHeight, height: Theme.chipHeight)
                            .background(Theme.circleFill, in: .circle)
                            .frame(width: Theme.minTapHeight, height: Theme.minTapHeight)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, Theme.Spacing.screenMargin - Theme.Spacing.xs)
                    .accessibilityLabel("Favorites only")
                    .accessibilityAddTraits(favoritesOnly ? .isSelected : [])
                }
                searchField
                List {
                    ForEach(groups, id: \.day) { group in
                        Section {
                            ForEach(group.items) { s in
                                NavigationLink(value: ResponsesRoute(session: s)) { row(s) }
                                    .listRowBackground(
                                        RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                                            .fill(Theme.surface)
                                            .padding(.vertical, Theme.Spacing.xs).padding(.horizontal, Theme.Spacing.screenMargin))
                                    .listRowInsets(EdgeInsets(top: 12, leading: Theme.Spacing.screenMargin + Theme.Spacing.m, bottom: 12,
                                                              trailing: Theme.Spacing.screenMargin + Theme.Spacing.m))
                                    .listRowSeparator(.hidden)
                            }
                            .onDelete { offsets in offsets.forEach { context.delete(group.items[$0]) } }
                        } header: {
                            Text(group.day, format: .dateTime.weekday(.wide).day().month(.wide))
                                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondaryText)
                                .textCase(nil).padding(.leading, Theme.Spacing.xs)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .listSectionMargins(.horizontal, Theme.Spacing.screenMargin)
                .overlay { emptyState }
            }
            .readableContentWidth()
            .background(Theme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: ResponsesRoute.self) { ResponsesView(route: $0, env: env) }
        }
        .onAppear { _ = try? env.inbox?.importPending(into: context) }
    }

    private var searchField: some View {
        HStack(spacing: Theme.Spacing.s) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondaryText).accessibilityHidden(true)
            TextField("Search", text: $search).foregroundStyle(Theme.text).submitLabel(.search)
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.secondaryText)
                        .frame(width: Theme.minTapHeight, height: Theme.minTapHeight).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
                .padding(.trailing, -Theme.Spacing.m + Theme.Spacing.xs)
            }
        }
        .padding(.horizontal, Theme.Spacing.m)
        .frame(minHeight: Theme.minTapHeight)
        .background(Theme.text.opacity(0.06), in: .capsule)
        .padding(.horizontal, Theme.Spacing.screenMargin).padding(.vertical, Theme.Spacing.s)
    }

    @ViewBuilder private var emptyState: some View {
        if sessions.isEmpty {
            VStack(spacing: Theme.Spacing.s) {
                Image(systemName: "clock").font(.system(size: 44)).foregroundStyle(Theme.accent).accessibilityHidden(true)
                Text("No replies yet").font(.system(.title3, design: .rounded, weight: .semibold)).foregroundStyle(Theme.text)
                Text("Replies you write appear here.").foregroundStyle(Theme.secondaryText).multilineTextAlignment(.center)
                Text("Replies, favorites and custom tones from ReviewReply 1.0 are not carried over to 2.0.")
                    .font(.footnote).foregroundStyle(Theme.secondaryText).multilineTextAlignment(.center)
                Button("Write a reply", action: onWriteReply).buttonStyle(ForestCapsuleStyle()).padding(.top, Theme.Spacing.s)
            }
            .padding(Theme.Spacing.l)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
        } else if filtered.isEmpty {
            if search.isEmpty {
                ContentUnavailableView("No favorites", systemImage: "heart",
                                       description: Text("Tap the heart on a reply to keep it here."))
                    .background(Theme.background)
            } else {
                ContentUnavailableView.search(text: search).background(Theme.background)
            }
        }
    }

    private func row(_ s: ReviewSession) -> some View {
        HStack(spacing: Theme.Spacing.m) {
            Image(systemName: s.platform.icon).foregroundStyle(Theme.accent).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(s.reviewText).lineLimit(2).foregroundStyle(Theme.text)
                let count = String(localized: "\(s.responses.count) replies")
                Text("\(s.customPlatformName ?? s.platform.displayName) · \(count)")
                    .font(.footnote).foregroundStyle(Theme.secondaryText)
            }
        }
        .frame(minHeight: Theme.minTapHeight)
        .accessibilityElement(children: .combine)
    }
}
