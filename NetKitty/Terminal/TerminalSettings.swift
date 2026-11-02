import AppKit
import Observation
import SwiftTerm

struct TerminalTheme: Identifiable, Equatable {
    let id: String
    let name: String
    let foreground: UInt32
    let background: UInt32
    let cursor: UInt32
    /// The 16 ANSI colors.
    let ansi: [UInt32]

    static let systemId = "system"

    static let light = TerminalTheme(
        id: "light", name: "Light", foreground: 0x1D1F21, background: 0xFFFFFF, cursor: 0x4F6AC6,
        ansi: [
            0x1D1F21, 0xC4322E, 0x2F8F3A, 0x9A7300, 0x2F5FC4, 0x9A3FB0, 0x1F8A98, 0xD4D4D4,
            0x6A6E73, 0xE0443E, 0x3AA648, 0xB58900, 0x4078E0, 0xB454CC, 0x2AA3B3, 0xF2F2F2,
        ])
    static let dark = TerminalTheme(
        id: "dark", name: "Dark", foreground: 0xE6E6E6, background: 0x1B1C1F, cursor: 0x7D99F0,
        ansi: [
            0x2A2B30, 0xF0605C, 0x5BC46B, 0xE0B341, 0x6C97F0, 0xC77FE0, 0x4CC3D2, 0xD0D0D0,
            0x6D7075, 0xFF7B77, 0x75DA85, 0xF2CB63, 0x8BAEFA, 0xD79BEC, 0x6AD6E3, 0xFFFFFF,
        ])
    static let solarizedDark = TerminalTheme(
        id: "solarized-dark", name: "Solarized Dark", foreground: 0x839496, background: 0x002B36,
        cursor: 0x93A1A1,
        ansi: [
            0x073642, 0xDC322F, 0x859900, 0xB58900, 0x268BD2, 0xD33682, 0x2AA198, 0xEEE8D5,
            0x002B36, 0xCB4B16, 0x586E75, 0x657B83, 0x839496, 0x6C71C4, 0x93A1A1, 0xFDF6E3,
        ])
    static let solarizedLight = TerminalTheme(
        id: "solarized-light", name: "Solarized Light", foreground: 0x657B83, background: 0xFDF6E3,
        cursor: 0x586E75,
        ansi: [
            0x073642, 0xDC322F, 0x859900, 0xB58900, 0x268BD2, 0xD33682, 0x2AA198, 0xEEE8D5,
            0x002B36, 0xCB4B16, 0x586E75, 0x657B83, 0x839496, 0x6C71C4, 0x93A1A1, 0xFDF6E3,
        ])
    static let nord = TerminalTheme(
        id: "nord", name: "Nord", foreground: 0xD8DEE9, background: 0x2E3440, cursor: 0xD8DEE9,
        ansi: [
            0x3B4252, 0xBF616A, 0xA3BE8C, 0xEBCB8B, 0x81A1C1, 0xB48EAD, 0x88C0D0, 0xE5E9F0,
            0x4C566A, 0xBF616A, 0xA3BE8C, 0xEBCB8B, 0x81A1C1, 0xB48EAD, 0x8FBCBB, 0xECEFF4,
        ])

    static let named = [light, dark, solarizedLight, solarizedDark, nord]
}

extension NSColor {
    convenience init(rgb: UInt32) {
        self.init(
            srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255, alpha: 1
        )
    }
}

/// Font and color settings, shared by every terminal.
@MainActor
@Observable
final class TerminalSettings {
    static let defaultFontSize = 13.0
    static let fontSizes = 8.0...36.0

    var fontName: String { didSet { defaults.set(fontName, forKey: DefaultsKey.terminalFontName) } }
    var fontSize: Double {
        didSet { defaults.set(fontSize, forKey: DefaultsKey.terminalFontSize) }
    }
    var themeId: String { didSet { defaults.set(themeId, forKey: DefaultsKey.terminalTheme) } }
    var optionAsMeta: Bool {
        didSet { defaults.set(optionAsMeta, forKey: DefaultsKey.terminalOptionAsMeta) }
    }
    var scrollback: Int { didSet { defaults.set(scrollback, forKey: DefaultsKey.terminalScrollback) } }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        fontName = defaults.string(forKey: DefaultsKey.terminalFontName) ?? ""
        let size = defaults.double(forKey: DefaultsKey.terminalFontSize)
        fontSize = size > 0 ? size : Self.defaultFontSize
        themeId = defaults.string(forKey: DefaultsKey.terminalTheme) ?? TerminalTheme.systemId
        optionAsMeta = defaults.object(forKey: DefaultsKey.terminalOptionAsMeta) as? Bool ?? true
        let lines = defaults.integer(forKey: DefaultsKey.terminalScrollback)
        scrollback = lines > 0 ? lines : 10_000
    }

    var font: NSFont {
        let size = CGFloat(fontSize)
        if !fontName.isEmpty, let font = NSFont(name: fontName, size: size) {
            return font
        }
        return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    /// The theme to draw with under this appearance.
    func theme(darkAppearance: Bool) -> TerminalTheme {
        if let chosen = TerminalTheme.named.first(where: { $0.id == themeId }) {
            return chosen
        }
        return darkAppearance ? .dark : .light
    }

    func increaseFont() {
        fontSize = min(Self.fontSizes.upperBound, fontSize + 1)
    }

    func decreaseFont() {
        fontSize = max(Self.fontSizes.lowerBound, fontSize - 1)
    }

    func resetFont() {
        fontSize = Self.defaultFontSize
    }

    static var monospacedFamilies: [String] {
        NSFontManager.shared.availableFontFamilies.filter { family in
            guard let font = NSFont(name: family, size: 12) else { return false }
            return font.isFixedPitch
        }
    }
}

/// SwiftTerm's view, with our theme and a hook for appearance changes.
final class NetKittyTerminalView: TerminalView {
    var settings: TerminalSettings?

    func apply(_ settings: TerminalSettings) {
        self.settings = settings
        font = settings.font
        optionAsMetaKey = settings.optionAsMeta
        changeScrollback(settings.scrollback)
        applyTheme()
    }

    private func applyTheme() {
        guard let settings else { return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let theme = settings.theme(darkAppearance: dark)
        nativeForegroundColor = NSColor(rgb: theme.foreground)
        nativeBackgroundColor = NSColor(rgb: theme.background)
        caretColor = NSColor(rgb: theme.cursor)
        installColors(
            theme.ansi.map {
                SwiftTerm.Color(
                    red8: UInt16(($0 >> 16) & 0xFF), green8: UInt16(($0 >> 8) & 0xFF),
                    blue8: UInt16($0 & 0xFF)
                )
            })
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyTheme()
    }
}
