import SwiftUI
import SwiftData

struct HistoryView: View {
    let env: AppEnvironment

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
            List {
                ForEach(groups, id: \.day) { group in
                    Section {
                        ForEach(group.items) { s in
                            NavigationLink(value: ResponsesRoute(session: s)) { row(s) }
                                .listRowBackground(Theme.surface)
                        }
                        .onDelete { offsets in offsets.forEach { context.delete(group.items[$0]) } }
                    } header: {
                        Text(group.day, format: .dateTime.weekday(.wide).day().month(.wide))
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .overlay { emptyState }
            .navigationTitle("History")
            .searchable(text: $search)
            .toolbar {
                Button { favoritesOnly.toggle() } label: {
                    Image(systemName: favoritesOnly ? "heart.fill" : "heart")
                }
                .accessibilityLabel("Favorites only")
                .accessibilityAddTraits(favoritesOnly ? .isSelected : [])
            }
            .navigationDestination(for: ResponsesRoute.self) { ResponsesView(route: $0, env: env) }
        }
        .onAppear { _ = try? env.inbox?.importPending(into: context) }
    }

    @ViewBuilder private var emptyState: some View {
        if sessions.isEmpty {
            ContentUnavailableView("No replies yet", systemImage: "clock",
                                   description: Text("Replies you write appear here."))
        } else if filtered.isEmpty {
            if search.isEmpty {
                ContentUnavailableView("No favorites", systemImage: "heart",
                                       description: Text("Tap the heart on a reply to keep it here."))
            } else {
                ContentUnavailableView.search(text: search)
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
