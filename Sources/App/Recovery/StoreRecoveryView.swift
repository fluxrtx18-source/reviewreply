import SwiftUI

struct StoreRecoveryView: View {
    let error: DataStoreError
    let defaults: UserDefaults
    let root: URL?
    let retry: () -> Void

    @State private var confirmReset = false
    @State private var resetError: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                Text("ReviewReply could not open its data").font(Theme.display(.title)).foregroundStyle(Theme.text)
                Text("Your reviews and replies are stored on this device. Try again first. If it keeps failing, you can set the stored data aside and start fresh. Nothing is deleted.")
                    .foregroundStyle(Theme.secondaryText)
                Text(String(describing: error)).font(.footnote).foregroundStyle(Theme.secondaryText)
                if let resetError { Text(resetError).font(.footnote).foregroundStyle(Theme.warning) }
                Button("Try again", action: retry).buttonStyle(PrimaryButtonStyle())
                if root != nil {
                    Button("Reset local data") { confirmReset = true }.font(Theme.headline()).frame(minHeight: Theme.minTapHeight)
                }
            }
            .padding(Theme.Spacing.l)
            .readableContentWidth()
        }
        .background(Theme.background.ignoresSafeArea())
        .confirmationDialog("Set the stored data aside?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset local data", role: .destructive, action: reset)
        } message: {
            Text("The current data is moved to a backup file next to it, and ReviewReply starts with default tones.")
        }
    }

    private func reset() {
        guard let root else { return }
        do {
            try DataStore.resetLocalData(root: root, defaults: defaults)
            retry()
        } catch {
            resetError = error.localizedDescription
        }
    }
}
