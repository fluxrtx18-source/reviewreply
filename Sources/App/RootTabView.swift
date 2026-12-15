import SwiftUI
import SwiftData

struct RootTabView: View {
    let env: AppEnvironment

    private enum Screen: Hashable { case compose, history, settings }

    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection: Screen = .compose
    @State private var draft: InboxItem?
    /// Last draft that switched the tab; later scene activations with the same draft must not pull the user back.
    @State private var surfacedDraftID: UUID?

    var body: some View {
        TabView(selection: $selection) {
            Tab("Compose", systemImage: "square.and.pencil", value: Screen.compose) {
                ComposeView(env: env, draft: $draft) { selection = .settings }
            }
            Tab("History", systemImage: "clock", value: Screen.history) { HistoryView(env: env) }
            Tab("Settings", systemImage: "gearshape", value: Screen.settings) { SettingsView(env: env) }
        }
        .tint(Theme.accent)
        .onChange(of: scenePhase, initial: true) { _, p in if p == .active { importInbox() } }
    }

    /// Imports finished share results; the first K6 draft opens pre-filled in Compose.
    private func importInbox() {
        guard let result = try? env.inbox?.importPending(into: context) else { return }
        if draft == nil, let d = result.drafts.first {
            draft = d
            if d.id != surfacedDraftID { selection = .compose }
            surfacedDraftID = d.id
        }
    }
}
