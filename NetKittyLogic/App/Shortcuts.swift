import Foundation

/// A key with its modifiers, as a menu item takes it. No AppKit here: the app turns it into
/// a `KeyEquivalent`, and Settings draws it as keycaps.
struct KeyCombo: Hashable, Sendable {
    enum Key: Hashable, Sendable {
        /// A printable key, as the menu matches it: "t", "]", "+", "1".
        case character(Character)
        case leftArrow, rightArrow, upArrow, downArrow
        case returnKey, delete, escape, home, end, pageUp, pageDown
    }

    struct Modifiers: OptionSet, Hashable, Sendable {
        let rawValue: Int
        static let control = Modifiers(rawValue: 1)
        static let option = Modifiers(rawValue: 2)
        static let shift = Modifiers(rawValue: 4)
        static let command = Modifiers(rawValue: 8)
    }

    let key: Key
    let modifiers: Modifiers

    init(_ key: Key, _ modifiers: Modifiers = .command) {
        // Letters are stored lower case, so that "T" and "t" are the same key.
        if case .character(let character) = key {
            self.key = .character(Character(character.lowercased()))
        } else {
            self.key = key
        }
        self.modifiers = modifiers
    }

    init(_ character: Character, _ modifiers: Modifiers = .command) {
        self.init(.character(character), modifiers)
    }

    /// Modifier glyphs in the order macOS menus draw them: ⌃⌥⇧⌘.
    var modifierCaps: [String] {
        var caps: [String] = []
        if modifiers.contains(.control) { caps.append("⌃") }
        if modifiers.contains(.option) { caps.append("⌥") }
        if modifiers.contains(.shift) { caps.append("⇧") }
        if modifiers.contains(.command) { caps.append("⌘") }
        return caps
    }

    var keyCap: String {
        switch key {
        case .character(let character):
            switch character {
            case "-": "−"
            default: character.uppercased()
            }
        case .leftArrow: "←"
        case .rightArrow: "→"
        case .upArrow: "↑"
        case .downArrow: "↓"
        case .returnKey: "↩"
        case .delete: "⌫"
        case .escape: "esc"
        case .home: "↖"
        case .end: "↘"
        case .pageUp: "⇞"
        case .pageDown: "⇟"
        }
    }

    /// One keycap per modifier and one for the key.
    var caps: [String] { modifierCaps + [keyCap] }

    /// As a menu shows it, for help tags: "⇧⌘T".
    var text: String { caps.joined() }
}

/// Every command that has, or could have, a key. The order here is the order in Settings.
enum ShortcutAction: String, CaseIterable, Sendable {
    // General
    case commandPalette, jumpTo, newHost, newGroup, settings, syncNow, lock, hide, quit
    // Tabs
    case newTab, newLocalTerminal, closeTab, reopenClosedTab, duplicateTab, nextTab, previousTab
    case moveTabLeft, moveTabRight, selectTab
    // Terminal
    case copy, paste, selectAll, find, findNext, findPrevious, clearScreen
    case scrollToTop, scrollToBottom, pageUp, pageDown, biggerText, smallerText, actualSize
    case sidePanel, reconnect, disconnect
    // Split
    case splitRight, splitDown, splitWithHost, nextPane, previousPane, focusPane, maximizePane
    case movePaneToNewTab, broadcast, saveWorkspace
    // SFTP
    case openFiles, showSFTP
    // Navigation
    case showVaults, showPortForwarding, showSnippets, showLogs, connectToSelection, editSelection
    case removeSelection
}

/// Where a key works. Keys in one scope must all differ, and a key that works everywhere
/// can't also be one of a narrower scope's, because the menu would take it first.
enum ShortcutScope: Sendable {
    /// A menu command of this app: it works wherever the menu bar does.
    case menu
    /// A menu command macOS or SwiftUI supplies, such as Copy or Settings. Listed, not set.
    case system
    /// On a list of hosts on Vaults, while it has the focus.
    case hostList
}

enum ShortcutGroup: String, CaseIterable, Sendable {
    case general, tabs, terminal, split, sftp, navigation

    var title: String {
        switch self {
        case .general: "General"
        case .tabs: "Tabs"
        case .terminal: "Terminal"
        case .split: "Split"
        case .sftp: "SFTP"
        case .navigation: "Navigation"
        }
    }
}

struct Shortcut: Identifiable, Sendable {
    let action: ShortcutAction
    /// The menu item's name, which Settings also lists.
    let title: String
    let group: ShortcutGroup
    let scope: ShortcutScope
    /// Most actions have one key. Go to tab has nine, ⌘1 to ⌘9, and Move focus four, in
    /// the order left, right, up, down. None means the action has no key.
    let combos: [KeyCombo]
    /// How Settings writes a family of keys: "1…9", "arrows".
    let familyKey: String?

    var id: ShortcutAction { action }
}

/// The one list of keys. The menus take their keys from here and Settings → Shortcuts draws
/// this table, so the two can't disagree.
enum Shortcuts {
    private static func entry(
        _ action: ShortcutAction, _ title: String, _ group: ShortcutGroup, _ combos: [KeyCombo],
        scope: ShortcutScope = .menu, family: String? = nil
    ) -> Shortcut {
        Shortcut(action: action, title: title, group: group, scope: scope, combos: combos, familyKey: family)
    }

    static let all: [Shortcut] = [
        entry(.commandPalette, "Command palette", .general, [KeyCombo("k")]),
        entry(.jumpTo, "Jump to", .general, [KeyCombo("j")]),
        entry(.newHost, "New host", .general, [KeyCombo("n")]),
        entry(.newGroup, "New group", .general, [KeyCombo("n", [.shift, .command])]),
        entry(.settings, "Settings", .general, [KeyCombo(",")], scope: .system),
        entry(.syncNow, "Sync now", .general, [KeyCombo("s", [.option, .command])]),
        entry(.lock, "Lock NetKitty", .general, [KeyCombo("l", [.control, .command])]),
        entry(.hide, "Hide NetKitty", .general, [KeyCombo("h")], scope: .system),
        entry(.quit, "Quit NetKitty", .general, [KeyCombo("q")], scope: .system),

        entry(.newTab, "New tab", .tabs, [KeyCombo("t")]),
        entry(.newLocalTerminal, "Open local terminal", .tabs, [KeyCombo("l")]),
        entry(.closeTab, "Close tab or pane", .tabs, [KeyCombo("w")]),
        entry(.reopenClosedTab, "Reopen closed tab", .tabs, [KeyCombo("t", [.shift, .command])]),
        entry(.duplicateTab, "Duplicate tab", .tabs, [KeyCombo("d", [.shift, .command])]),
        entry(.nextTab, "Next tab", .tabs, [KeyCombo("]", [.shift, .command])]),
        entry(.previousTab, "Previous tab", .tabs, [KeyCombo("[", [.shift, .command])]),
        entry(.moveTabLeft, "Move tab left", .tabs, [KeyCombo(.leftArrow, [.control, .command])]),
        entry(.moveTabRight, "Move tab right", .tabs, [KeyCombo(.rightArrow, [.control, .command])]),
        entry(
            .selectTab, "Switch to tab 1–9", .tabs,
            (1...9).map { KeyCombo(Character("\($0)")) }, family: "1…9"),

        entry(.copy, "Copy", .terminal, [KeyCombo("c")], scope: .system),
        entry(.paste, "Paste", .terminal, [KeyCombo("v")], scope: .system),
        entry(.selectAll, "Select all", .terminal, [KeyCombo("a")], scope: .system),
        entry(.find, "Find", .terminal, [KeyCombo("f")]),
        entry(.findNext, "Find next", .terminal, [KeyCombo("g")]),
        entry(.findPrevious, "Find previous", .terminal, [KeyCombo("g", [.shift, .command])]),
        entry(.clearScreen, "Clear screen", .terminal, [KeyCombo("k", [.shift, .command])]),
        entry(.scrollToTop, "Scroll to top", .terminal, [KeyCombo(.home)]),
        entry(.scrollToBottom, "Scroll to bottom", .terminal, [KeyCombo(.end)]),
        entry(.pageUp, "Page up", .terminal, [KeyCombo(.pageUp)]),
        entry(.pageDown, "Page down", .terminal, [KeyCombo(.pageDown)]),
        entry(.biggerText, "Bigger text", .terminal, [KeyCombo("+")]),
        entry(.smallerText, "Smaller text", .terminal, [KeyCombo("-")]),
        entry(.actualSize, "Actual size", .terminal, [KeyCombo("0", [.option, .command])]),
        entry(.sidePanel, "Show or hide the side panel", .terminal, [KeyCombo(".")]),
        entry(.reconnect, "Reconnect", .terminal, [KeyCombo("r")]),
        entry(.disconnect, "Disconnect", .terminal, []),

        entry(.splitRight, "Split right", .split, [KeyCombo("d")]),
        entry(.splitDown, "Split down", .split, [KeyCombo("d", [.option, .command])]),
        entry(.splitWithHost, "Split with host", .split, []),
        entry(.nextPane, "Next pane", .split, [KeyCombo("]")]),
        entry(.previousPane, "Previous pane", .split, [KeyCombo("[")]),
        entry(
            .focusPane, "Move focus between panes", .split,
            [.leftArrow, .rightArrow, .upArrow, .downArrow].map { KeyCombo($0, [.option, .command]) },
            family: "arrows"),
        entry(.maximizePane, "Maximize pane", .split, [KeyCombo(.returnKey, [.shift, .command])]),
        entry(.movePaneToNewTab, "Move pane to new tab", .split, []),
        entry(.broadcast, "Broadcast input", .split, [KeyCombo("b")]),
        entry(.saveWorkspace, "Save workspace", .split, [KeyCombo("s")]),

        entry(.openFiles, "Open SFTP for this host", .sftp, [KeyCombo("o", [.shift, .command])]),
        entry(.showSFTP, "Show SFTP", .sftp, []),

        entry(.showVaults, "Show Vaults", .navigation, [KeyCombo("0")]),
        entry(.showPortForwarding, "Open Port Forwarding", .navigation, [KeyCombo("p")]),
        entry(.showSnippets, "Open Snippets", .navigation, [KeyCombo("s", [.shift, .command])]),
        entry(.showLogs, "Open Logs", .navigation, []),
        entry(.connectToSelection, "Connect to the selected host", .navigation,
              [KeyCombo(.returnKey, [])], scope: .hostList),
        entry(.editSelection, "Edit the selected card", .navigation, [KeyCombo("e", [])], scope: .hostList),
        entry(.removeSelection, "Remove the selected card", .navigation,
              [KeyCombo(.delete, [])], scope: .hostList),
    ]

    private static let byAction: [ShortcutAction: Shortcut] = Dictionary(
        uniqueKeysWithValues: all.map { ($0.action, $0) })

    static func shortcut(_ action: ShortcutAction) -> Shortcut {
        // Every action is in the list; a test checks it.
        byAction[action]!
    }

    /// The key of an action with one, or nil.
    static func combo(_ action: ShortcutAction) -> KeyCombo? {
        shortcut(action).combos.first
    }

    /// The key at a place in a family: Go to tab 3 is `combo(.selectTab, at: 2)`.
    static func combo(_ action: ShortcutAction, at index: Int) -> KeyCombo? {
        let combos = shortcut(action).combos
        return combos.indices.contains(index) ? combos[index] : nil
    }

    /// For a help tag: "New Tab (⌘T)".
    static func help(_ title: String, _ action: ShortcutAction) -> String {
        combo(action).map { "\(title) (\($0.text))" } ?? title
    }

    /// The table in Settings, group by group.
    static var groups: [(group: ShortcutGroup, shortcuts: [Shortcut])] {
        ShortcutGroup.allCases.map { group in (group, all.filter { $0.group == group }) }
    }
}
