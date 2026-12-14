import SwiftUI
import SwiftData
import OSLog

struct HistoryView: View {

    @State private var searchText = ""
    @State private var expandedSession: UUID?

    var body: some View {
        NavigationStack {
            // Child view owns @Query so its predicate is rebuilt whenever
            // searchText changes — filter is pushed into SQLite, not Swift (#15).
            SessionListView(searchText: searchText, expandedSession: $expandedSession)
                .navigationTitle("History")
                .navigationBarTitleDisplayMode(.large)
        }
        .searchable(text: $searchText, prompt: "Search reviews…")
    }
}

// MARK: - Session List (SQLite-pushed predicate via dynamic @Query)

private struct SessionListView: View {

    let searchText: String
    @Binding var expandedSession: UUID?
    @Environment(\.modelContext) private var modelContext

    @Query private var sessions: [ReviewSession]

    init(searchText: String, expandedSession: Binding<UUID?>) {
        self.searchText = searchText
        self._expandedSession = expandedSession
        if searchText.isEmpty {
            _sessions = Query(sort: \ReviewSession.createdAt, order: .reverse)
        } else {
            _sessions = Query(
                filter: #Predicate<ReviewSession> { session in
                    session.reviewText.localizedStandardContains(searchText) ||
                    session.platformRaw.localizedStandardContains(searchText)
                },
                sort: \ReviewSession.createdAt,
                order: .reverse
            )
        }
    }

    var body: some View {
        if sessions.isEmpty {
            if searchText.isEmpty {
                HistoryEmptyState()
            } else {
                ContentUnavailableView.search(text: searchText)
            }
        } else {
            List {
                ForEach(sessions) { session in
                    HistorySessionRow(
                        session: session,
                        isExpanded: expandedSession == session.id
                    ) {
                        withAnimation(.spring(response: 0.35)) {
                            expandedSession = expandedSession == session.id ? nil : session.id
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                .onDelete(perform: deleteSessions)
            }
            .listStyle(.plain)
        }
    }

    private static let logger = Logger(subsystem: "com.reviewreply", category: "Persistence")

    private func deleteSessions(at offsets: IndexSet) {
        for i in offsets { modelContext.delete(sessions[i]) }
        do {
            try modelContext.save()
        } catch {
            Self.logger.error("Failed to delete sessions: \(error)")
        }
    }
}

// MARK: - Session Row

private struct HistorySessionRow: View {

    let session: ReviewSession
    let isExpanded: Bool
    let onToggle: () -> Void

    private var sortedResponses: [SavedResponse] {
        session.responses.sorted { $0.createdAt < $1.createdAt }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {

            // ── Summary ──────────────────────────────────────────────────
            Button(action: onToggle) {
                HStack(spacing: 12) {
                    // Platform icon badge
                    ZStack {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(session.platform.color.opacity(0.12))
                            .frame(width: 40, height: 40)
                        Image(systemName: session.platform.icon)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(session.platform.color)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(session.displayPlatform)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color(.secondaryLabel))
                            if let stars = session.starRating {
                                Text("· \(stars)★")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.Colors.warning)
                            }
                            Spacer()
                            Text(session.createdAt.formatted(.relative(presentation: .named)))
                                .font(.caption)
                                .foregroundStyle(Color(.tertiaryLabel))
                        }

                        Text(session.reviewText)
                            .font(.system(size: 14))
                            .foregroundStyle(Color(.label))
                            .lineLimit(isExpanded ? nil : 2)
                            .lineSpacing(3)
                    }

                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color(.tertiaryLabel))
                        .padding(.leading, 4)
                }
                .padding(14)
            }
            .buttonStyle(.plain)

            // ── Expanded Responses ────────────────────────────────────────
            if isExpanded && !session.responses.isEmpty {
                Divider().padding(.horizontal, 14)

                VStack(spacing: 12) {
                    ForEach(sortedResponses) { saved in
                        ResponseCard(response: saved)
                    }
                }
                .padding(14)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: Theme.Layout.cardCornerRadius)
                .fill(Color(.secondarySystemBackground))
        )
    }
}

// MARK: - Empty State

private struct HistoryEmptyState: View {
    var body: some View {
        ContentUnavailableView {
            Label("No Replies Yet", systemImage: "clock")
        } description: {
            Text("Your generated review replies will appear here once you start composing.")
        }
    }
}
