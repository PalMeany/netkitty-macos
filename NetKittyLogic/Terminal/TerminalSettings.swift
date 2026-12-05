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

/// The cursor's shape. A program in the terminal may change it for a while, as vim does.
enum CursorShape: String, CaseIterable, Sendable {
    case block, underline, bar

    var title: String {
        switch self {
        case .block: "Block"
        case .underline: "Underline"
        case .bar: "Bar"
        }
    }
}

/// What the terminal bell (BEL) does. A sound or a flash also marks a tab in the background.
enum BellMode: String, CaseIterable, Sendable {
    case none, sound, visual

    var title: String {
        switch self {
        case .none: "None"
        case .sound: "Sound"
        case .visual: "Flash"
        }
    }
}

extension DefaultsKey {
    static let terminalCursorShape = "terminalCursorShape"
    static let terminalCursorBlink = "terminalCursorBlink"
    static let terminalBell = "terminalBell"
    static let terminalSelectToCopy = "terminalSelectToCopy"
    static let terminalBoldIsBright = "terminalBoldIsBright"
    static let terminalAutoReconnect = "terminalAutoReconnect"
    static let terminalType = "terminalType"
}

/// Font, color and behavior settings, shared by every terminal.
@MainActor
@Observable
final class TerminalSettings {
    static let defaultFontSize = DesignTokens.FontSize.terminal
    static let fontSizes = 8.0...36.0
    /// The `TERM` values a shell can be opened with. The emulator is xterm-compatible, so
    /// these are xterm and the older terminals it covers.
    static let terminalTypes = ["xterm-256color", "xterm", "xterm-16color", "vt220", "vt100"]
    static let defaultTerminalType = "xterm-256color"

    var fontName: String { didSet { defaults.set(fontName, forKey: DefaultsKey.terminalFontName) } }
    var fontSize: Double {
        didSet { defaults.set(fontSize, forKey: DefaultsKey.terminalFontSize) }
    }
    var themeId: String { didSet { defaults.set(themeId, forKey: DefaultsKey.terminalTheme) } }
    var optionAsMeta: Bool {
        didSet { defaults.set(optionAsMeta, forKey: DefaultsKey.terminalOptionAsMeta) }
    }
    var scrollback: Int { didSet { defaults.set(scrollback, forKey: DefaultsKey.terminalScrollback) } }
    var cursorShape: CursorShape {
        didSet { defaults.set(cursorShape.rawValue, forKey: DefaultsKey.terminalCursorShape) }
    }
    var cursorBlink: Bool {
        didSet { defaults.set(cursorBlink, forKey: DefaultsKey.terminalCursorBlink) }
    }
    var bell: BellMode { didSet { defaults.set(bell.rawValue, forKey: DefaultsKey.terminalBell) } }
    /// Copies a selection when the mouse is released, and a right click pastes.
    var selectToCopy: Bool {
        didSet { defaults.set(selectToCopy, forKey: DefaultsKey.terminalSelectToCopy) }
    }
    /// Bold text in one of the first eight colors takes its bright variant.
    var boldIsBright: Bool {
        didSet { defaults.set(boldIsBright, forKey: DefaultsKey.terminalBoldIsBright) }
    }
    /// Opens the shell again after the connection drops, but not after the user ends it.
    var autoReconnect: Bool {
        didSet { defaults.set(autoReconnect, forKey: DefaultsKey.terminalAutoReconnect) }
    }
    /// `TERM` for new shells. A shell that is already open keeps what it started with.
    var terminalType: String {
        didSet { defaults.set(terminalType, forKey: DefaultsKey.terminalType) }
    }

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
        cursorShape = defaults.string(forKey: DefaultsKey.terminalCursorShape).flatMap(CursorShape.init) ?? .block
        cursorBlink = defaults.object(forKey: DefaultsKey.terminalCursorBlink) as? Bool ?? true
        bell = defaults.string(forKey: DefaultsKey.terminalBell).flatMap(BellMode.init) ?? .sound
        selectToCopy = defaults.object(forKey: DefaultsKey.terminalSelectToCopy) as? Bool ?? false
        boldIsBright = defaults.object(forKey: DefaultsKey.terminalBoldIsBright) as? Bool ?? false
        autoReconnect = defaults.object(forKey: DefaultsKey.terminalAutoReconnect) as? Bool ?? true
        let type = defaults.string(forKey: DefaultsKey.terminalType) ?? ""
        terminalType = Self.terminalTypes.contains(type) ? type : Self.defaultTerminalType
    }

    /// Everything a terminal view draws or behaves by, to redo it when one changes.
    var signature: String {
        [
            fontName, "\(fontSize)", themeId, "\(optionAsMeta)", "\(scrollback)", cursorShape.rawValue,
            "\(cursorBlink)", bell.rawValue, "\(selectToCopy)", "\(boldIsBright)", "\(autoReconnect)",
            terminalType,
        ].joined(separator: "|")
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
