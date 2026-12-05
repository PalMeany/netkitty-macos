import Foundation
import Observation

struct TerminalTheme: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let isDark: Bool
    let foreground: UInt32
    let background: UInt32
    let cursor: UInt32
    let selection: UInt32
    /// Paints the active tab and pane. See `ChromePalette`.
    let accent: UInt32
    /// The 16 ANSI colors.
    let ansi: [UInt32]

    /// Follows the system appearance: NetKitty Dark or NetKitty Light.
    static let systemId = "system"
    static let defaultDarkId = "netkitty-dark"
    static let defaultLightId = "netkitty-light"

    /// IDs the first builds saved, before the shared catalog.
    static let legacyIds = ["dark": defaultDarkId, "light": defaultLightId]

    static func named(_ id: String) -> TerminalTheme? {
        let id = legacyIds[id] ?? id
        return catalog.first { $0.id == id }
    }

    static func system(dark: Bool) -> TerminalTheme {
        named(dark ? defaultDarkId : defaultLightId) ?? catalog[0]
    }
}

/// Font and color settings, shared by every terminal.
@MainActor
@Observable
final class TerminalSettings {
    static let defaultFontSize = DesignTokens.FontSize.terminal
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

    @ObservationIgnored private let defaults: PreferenceStore

    init(defaults: PreferenceStore) {
        self.defaults = defaults
        fontName = defaults.string(forKey: DefaultsKey.terminalFontName) ?? ""
        let size = defaults.double(forKey: DefaultsKey.terminalFontSize)
        fontSize = size > 0 ? size : Self.defaultFontSize
        let stored = defaults.string(forKey: DefaultsKey.terminalTheme) ?? TerminalTheme.systemId
        themeId = TerminalTheme.legacyIds[stored] ?? stored
        optionAsMeta = defaults.object(forKey: DefaultsKey.terminalOptionAsMeta) as? Bool ?? true
        let lines = defaults.integer(forKey: DefaultsKey.terminalScrollback)
        scrollback = lines > 0 ? lines : 10_000
    }

    /// The theme to draw with under this appearance.
    func theme(darkAppearance: Bool) -> TerminalTheme {
        TerminalTheme.named(themeId) ?? .system(dark: darkAppearance)
    }

    /// The theme for a host: its own when it has one that still exists, else the default.
    func theme(darkAppearance: Bool, hostThemeId: String?) -> TerminalTheme {
        hostThemeId.flatMap(TerminalTheme.named) ?? theme(darkAppearance: darkAppearance)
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
}
