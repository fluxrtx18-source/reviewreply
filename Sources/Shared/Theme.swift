import SwiftUI
import UIKit

private extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
    /// Appearance-adaptive color; an alpha of 0 on one side gives "none" in that mode.
    init(light: UInt32, dark: UInt32, lightAlpha: Double = 1, darkAlpha: Double = 1) {
        self = Color(UIColor {
            $0.userInterfaceStyle == .dark
                ? UIColor(Color(hex: dark, opacity: darkAlpha)) : UIColor(Color(hex: light, opacity: lightAlpha))
        })
    }
}

/// Design tokens, "Greenroom".
enum Theme {
    // Surfaces
    static let background = Color(light: 0xF4EFE2, dark: 0x0B1612)
    static let surface = Color(light: 0xFFFDF7, dark: 0x16261F)
    /// Brand green. Header and paywall background in both modes.
    static let forest = Color(hex: 0x0F3D2E)
    /// Paywall background: forest in light, near-black green in dark.
    static let paywallBackground = Color(light: 0x0F3D2E, dark: 0x0B1612)
    /// Raised elements on the paywall (plan rows, comparison strip); gets `raisedStroke` in dark.
    static let forestRaised = Color(light: 0x14493A, dark: 0x16261F)
    static let raisedStroke = Color(light: 0xEEF0E8, dark: 0xEEF0E8, lightAlpha: 0, darkAlpha: 0.08)
    /// Unselected plan row stroke: cream 14% in light, 8% in dark.
    static let planStroke = Color(light: 0xF4EFE2, dark: 0xEEF0E8, lightAlpha: 0.14, darkAlpha: 0.08)
    // Text and accents
    static let text = Color(light: 0x1B2420, dark: 0xEEF0E8)
    static let secondaryText = Color(light: 0x5C6A62, dark: 0xA3B1A8)
    /// Links, icons, stars, selection on cream.
    static let accent = Color(light: 0x185C45, dark: 0x7FC8A4)
    /// Text and icons on an `accent` fill.
    static let onAccent = Color(light: 0xFFFDF7, dark: 0x0B1612)
    /// Tab bar tint.
    static let tabTint = Color(light: 0x0F3D2E, dark: 0x7FC8A4)
    // Primary action: the one marigold control per screen
    static let marigold = Color(hex: 0xF2B53A)
    static let onMarigold = Color(hex: 0x1B2420)
    // Text on green
    static let cream = Color(hex: 0xF4EFE2)
    static let creamSecondary = Color(hex: 0xF4EFE2, opacity: 0.75)
    // Lines
    static let thread = Color(light: 0x185C45, dark: 0x3E7D63)
    static let separator = Color(light: 0x1B2420, dark: 0xEEF0E8, lightAlpha: 0.10, darkAlpha: 0.10)
    // Status text (AA on background and surface)
    static let success = Color(light: 0x0A7350, dark: 0x4CC38A)
    static let warning = Color(light: 0x8A5A06, dark: 0xE0A93B)
    // Card chrome: shadow in light, inside stroke in dark
    fileprivate static let cardShadow = Color(light: 0x1B2420, dark: 0x1B2420, lightAlpha: 0.06, darkAlpha: 0)
    fileprivate static let cardStroke = Color(light: 0xEEF0E8, dark: 0xEEF0E8, lightAlpha: 0, darkAlpha: 0.08)
    // Copy capsule and icon circles
    fileprivate static let copyFill = Color(light: 0x0F3D2E, dark: 0xF4EFE2)
    fileprivate static let copyLabel = Color(light: 0xF4EFE2, dark: 0x0F3D2E)
    static let circleFill = Color(light: 0x1B2420, dark: 0xEEF0E8, lightAlpha: 0.06, darkAlpha: 0.08)

    // Fonts: rounded for titles, buttons and labels; reading text stays SF Pro. Text styles keep Dynamic Type.
    /// Screen titles (bold rounded).
    static func display(_ style: Font.TextStyle = .largeTitle) -> Font {
        .system(style, design: .rounded, weight: .bold)
    }
    /// Tone names, buttons, labels (semibold rounded).
    static func headline(_ style: Font.TextStyle = .headline) -> Font {
        .system(style, design: .rounded, weight: .semibold)
    }

    /// 4 pt grid.
    enum Spacing {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 16
        static let l: CGFloat = 24
        static let xl: CGFloat = 32
        static let screenMargin: CGFloat = 20
    }

    enum Radius {
        static let card: CGFloat = 22
        static let headerBottom: CGFloat = 28
    }

    /// Card and row radius.
    static let cornerRadius: CGFloat = Radius.card
    static let minTapHeight: CGFloat = 44
    static let buttonHeight: CGFloat = 56
    static let chipHeight: CGFloat = 36
    static let contentMaxWidth: CGFloat = 640
}

/// Visible note that the replies are machine-written.
struct AIDisclosureNote: View {
    var body: some View {
        Text("Written with Apple Intelligence. Review before posting.")
            .font(.footnote).foregroundStyle(Theme.secondaryText)
    }
}

/// Platform / filter chip. On the green header: cream when selected, translucent cream otherwise.
struct CapsuleChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                .foregroundStyle(isSelected ? Theme.forest : Theme.cream)
                .padding(.horizontal, Theme.Spacing.m - Theme.Spacing.xs)
                .frame(minHeight: Theme.chipHeight)
                .background(isSelected ? Theme.cream : Theme.cream.opacity(0.12), in: .capsule)
                .frame(minHeight: Theme.minTapHeight)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 36 pt circular icon button with a 44 pt hit area. `label` is the VoiceOver label.
struct IconCircleButton: View {
    let systemImage: String
    let label: LocalizedStringKey
    var tint: Color = Theme.accent
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: Theme.chipHeight, height: Theme.chipHeight)
                .background(Theme.circleFill, in: .circle)
                .frame(width: Theme.minTapHeight, height: Theme.minTapHeight)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// "Copy" capsule that turns into "Copied" with a checkmark.
struct CopyCapsule: View {
    let isCopied: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(isCopied ? "Copied" : "Copy", systemImage: isCopied ? "checkmark" : "doc.on.doc")
                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                .foregroundStyle(Theme.copyLabel)
                .padding(.horizontal, Theme.Spacing.m)
                .frame(minHeight: Theme.chipHeight)
                .background(Theme.copyFill, in: .capsule)
                .frame(minHeight: Theme.minTapHeight)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

extension View {
    /// Caps content width on iPad and centers it.
    func readableContentWidth() -> some View {
        frame(maxWidth: Theme.contentMaxWidth).frame(maxWidth: .infinity)
    }

    /// Paper card: light shadow in light mode, inside stroke in dark. Pass `padding: 0` for custom layouts.
    func card(padding: CGFloat = Theme.Spacing.m) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        return self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: shape)
            .overlay(shape.strokeBorder(Theme.cardStroke, lineWidth: 1))
            .shadow(color: Theme.cardShadow, radius: 4, x: 0, y: 2)
    }

    /// Green header background: forest with 28 pt bottom corners, extending under the status bar.
    func greenHeader() -> some View {
        background {
            UnevenRoundedRectangle(bottomLeadingRadius: Theme.Radius.headerBottom,
                                   bottomTrailingRadius: Theme.Radius.headerBottom, style: .continuous)
                .fill(Theme.forest).ignoresSafeArea(edges: .top)
        }
    }
}
