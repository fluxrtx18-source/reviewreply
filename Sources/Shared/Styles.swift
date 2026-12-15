import SwiftUI

// Shared by the app and the Share extension.

/// The one marigold action per screen: full width, 56 pt, capsule.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.headline())
            .foregroundStyle(Theme.onMarigold.opacity(isEnabled ? 1 : 0.45))
            .frame(maxWidth: .infinity, minHeight: Theme.buttonHeight)
            .padding(.horizontal, Theme.Spacing.m)
            .background(Theme.marigold.opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.35), in: .capsule)
            .contentShape(.capsule)
    }
}
