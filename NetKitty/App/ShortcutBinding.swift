import SwiftUI

extension KeyCombo {
    var keyEquivalent: KeyEquivalent {
        switch key {
        case .character(let character): KeyEquivalent(character)
        case .leftArrow: .leftArrow
        case .rightArrow: .rightArrow
        case .upArrow: .upArrow
        case .downArrow: .downArrow
        case .returnKey: .return
        case .delete: .delete
        case .escape: .escape
        case .home: .home
        case .end: .end
        case .pageUp: .pageUp
        case .pageDown: .pageDown
        }
    }

    var eventModifiers: EventModifiers {
        var result: EventModifiers = []
        if modifiers.contains(.command) { result.insert(.command) }
        if modifiers.contains(.shift) { result.insert(.shift) }
        if modifiers.contains(.option) { result.insert(.option) }
        if modifiers.contains(.control) { result.insert(.control) }
        return result
    }
}

extension View {
    /// The key `Shortcuts` gives this action, so that the menu and Settings → Shortcuts
    /// agree. `index` picks one of a family, such as Go to tab 3.
    @ViewBuilder
    func shortcut(_ action: ShortcutAction, at index: Int = 0) -> some View {
        if let combo = Shortcuts.combo(action, at: index) {
            keyboardShortcut(combo.keyEquivalent, modifiers: combo.eventModifiers)
        } else {
            self
        }
    }
}
