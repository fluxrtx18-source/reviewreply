import SwiftUI
import SwiftData
import UIKit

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
            Tab(value: Screen.compose) {
                ComposeView(env: env, draft: $draft, draftsConsumed: importInbox) { selection = .settings }
            } label: { tabLabel("Compose", "square.and.pencil") }
            Tab(value: Screen.history) { HistoryView(env: env, onWriteReply: { selection = .compose }) } label: { tabLabel("History", "clock") }
            Tab(value: Screen.settings) { SettingsView(env: env) } label: { tabLabel("Settings", "gearshape") }
        }
        .tint(Theme.tabTint)
        .onChange(of: scenePhase, initial: true) { _, p in if p == .active { importInbox() } }
    }

    /// Outline symbols: the tab bar swaps symbol images for filled variants, a bitmap it leaves alone.
    private func tabLabel(_ title: LocalizedStringKey, _ symbol: String) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(uiImage: Self.outline(symbol))
        }
    }

    private static func outline(_ name: String) -> UIImage {
        let config = UIImage.SymbolConfiguration(pointSize: 22, weight: .regular)
        guard let symbol = UIImage(systemName: name, withConfiguration: config)?
            .withTintColor(.black, renderingMode: .alwaysOriginal) else { return UIImage() }
        return UIGraphicsImageRenderer(size: symbol.size).image { _ in symbol.draw(at: .zero) }
            .withRenderingMode(.alwaysTemplate)
    }

    /// Imports finished share results; the oldest unconsumed K6 draft opens pre-filled in Compose;
    /// Compose calls this again after each draft is consumed, so the next one follows.
    private func importInbox() {
        guard let result = try? env.inbox?.importPending(into: context) else { return }
        if draft == nil, let d = result.drafts.first {
            draft = d
            if d.id != surfacedDraftID { selection = .compose }
            surfacedDraftID = d.id
        }
    }
}
