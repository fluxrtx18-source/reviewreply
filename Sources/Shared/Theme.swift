import SwiftUI
import UIKit

private extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
    init(light: UInt32, dark: UInt32) {
        self = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(Color(hex: dark)) : UIColor(Color(hex: light)) })
    }
}

/// Design tokens, "Correspondence Studio".
enum Theme {
    static let background = Color(light: 0xF6F1E8, dark: 0x1C1917)
    static let surface = Color(light: 0xFFFCF6, dark: 0x26211E)
    static let text = Color(light: 0x302B28, dark: 0xF3ECE2)
    static let secondaryText = Color(light: 0x6B625B, dark: 0xB8AEA3)
    static let accent = Color(light: 0x785244, dark: 0xC9A08C)
    /// Text on accent fills: light text on the light-mode accent, dark text on the dark-mode accent.
    static let onAccent = Color(light: 0xFFFCF6, dark: 0x1C1917)
    static let success = Color(light: 0x0B815A, dark: 0x4CC38A)
    static let warning = Color(light: 0x9D6507, dark: 0xE0A93B)
    static let separator = Color(light: 0xE5DCCD, dark: 0x3A332E)

    /// Display titles use the system serif (New York); text styles keep Dynamic Type working.
    static func display(_ style: Font.TextStyle = .largeTitle) -> Font {
        .system(style, design: .serif, weight: .semibold)
    }

    enum Spacing {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 16
        static let l: CGFloat = 24
        static let xl: CGFloat = 32
    }

    static let cornerRadius: CGFloat = 16
    static let minTapHeight: CGFloat = 44
    static let contentMaxWidth: CGFloat = 640
}

extension View {
    /// Caps content width on iPad and centers it.
    func readableContentWidth() -> some View {
        frame(maxWidth: Theme.contentMaxWidth).frame(maxWidth: .infinity)
    }
}
