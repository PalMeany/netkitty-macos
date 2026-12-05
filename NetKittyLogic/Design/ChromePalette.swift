import Foundation

/// sRGB color arithmetic on 0xRRGGBB values, for deriving the window chrome from a theme.
enum RGB {
    static func components(_ color: UInt32) -> (Double, Double, Double) {
        (
            Double((color >> 16) & 0xFF) / 255, Double((color >> 8) & 0xFF) / 255,
            Double(color & 0xFF) / 255
        )
    }

    static func make(_ red: Double, _ green: Double, _ blue: Double) -> UInt32 {
        func byte(_ value: Double) -> UInt32 { UInt32((min(max(value, 0), 1) * 255).rounded()) }
        return byte(red) << 16 | byte(green) << 8 | byte(blue)
    }

    /// Moves `color` toward `target` by `amount`, from 0 (none) to 1 (all the way).
    static func mix(_ color: UInt32, toward target: UInt32, by amount: Double) -> UInt32 {
        let (r1, g1, b1) = components(color)
        let (r2, g2, b2) = components(target)
        return make(r1 + (r2 - r1) * amount, g1 + (g2 - g1) * amount, b1 + (b2 - b1) * amount)
    }

    /// WCAG relative luminance.
    static func luminance(_ color: UInt32) -> Double {
        func linear(_ channel: Double) -> Double {
            channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        let (red, green, blue) = components(color)
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG contrast ratio, from 1 to 21.
    static func contrast(_ first: UInt32, _ second: UInt32) -> Double {
        let (lighter, darker) = {
            let a = luminance(first), b = luminance(second)
            return a > b ? (a, b) : (b, a)
        }()
        return (lighter + 0.05) / (darker + 0.05)
    }
}

/// The window chrome around a terminal: tab bar, side panel and pane headers take their
/// colors from the terminal theme, so that a light theme lights up the whole window, as in
/// Termius. Every value is 0xRRGGBB.
struct ChromePalette: Equatable, Sendable {
    let isDark: Bool
    /// Behind the terminal itself.
    let terminal: UInt32
    /// Tab bar and side panel.
    let background: UInt32
    /// Cards, fields and buttons on the chrome.
    let surface: UInt32
    /// Selected item, hover.
    let selected: UInt32
    let text: UInt32
    let secondaryText: UInt32
    /// The active pane's border, focus and highlights.
    let accent: UInt32
    /// Text drawn on `accent`.
    let onAccent: UInt32
    /// The active tab: the accent tinted into the bar, as Termius does, not a solid fill.
    let activeTab: UInt32
    /// The active tab's title: the accent when it reads well on the tint, the text otherwise.
    let activeTabText: UInt32

    /// Text has to stay readable, whatever a theme does.
    static let minimumTextContrast = 4.5

    static func derive(from theme: TerminalTheme) -> ChromePalette {
        // Nearly the terminal itself, so the bar and the terminal read as one surface.
        let background = RGB.mix(theme.background, toward: theme.foreground, by: 0.01)
        let surface = RGB.mix(theme.background, toward: theme.foreground, by: 0.08)
        let selected = RGB.mix(theme.background, toward: theme.foreground, by: 0.16)
        let fallback =
            theme.isDark
            ? DesignTokens.Color.textPrimary.dark : DesignTokens.Color.textPrimary.light
        let text =
            RGB.contrast(theme.foreground, background) >= minimumTextContrast
            ? theme.foreground : fallback
        let secondary = RGB.mix(text, toward: background, by: 0.38)
        let white: UInt32 = 0xFFFFFF
        let ink: UInt32 = 0x111111
        let onAccent =
            RGB.contrast(white, theme.accent) >= RGB.contrast(ink, theme.accent) ? white : ink
        let activeTab = RGB.mix(background, toward: theme.accent, by: theme.isDark ? 0.22 : 0.16)
        let activeTabText = [theme.accent, text, fallback].first {
            RGB.contrast($0, activeTab) >= minimumTextContrast
        } ?? fallback
        return ChromePalette(
            isDark: theme.isDark, terminal: theme.background, background: background,
            surface: surface, selected: selected, text: text, secondaryText: secondary,
            accent: theme.accent, onAccent: onAccent, activeTab: activeTab,
            activeTabText: activeTabText
        )
    }
}
