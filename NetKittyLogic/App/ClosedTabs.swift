import Foundation

/// A session tab that was closed, enough to open it again: its hosts, pane by pane, and the
/// name it was given.
struct ClosedTab: Equatable, Sendable {
    /// The focused pane's host first, so that it opens the tab.
    var hostIds: [String]
    /// True when the panes sat side by side, false when stacked.
    var sideBySide: Bool
    var customTitle: String?
    /// The whole layout, splits and sizes, when the tab had one.
    var layout: SavedTab? = nil
}

/// Reopen Closed Tab (⇧⌘T): the last tabs closed, newest last. Only for this run, and only
/// host IDs: nothing that was on screen is kept.
struct ClosedTabs: Sendable {
    static let limit = 10
    private(set) var tabs: [ClosedTab] = []

    var isEmpty: Bool { tabs.isEmpty }

    mutating func record(_ tab: ClosedTab) {
        guard !tab.hostIds.isEmpty else { return }
        tabs.append(tab)
        if tabs.count > Self.limit { tabs.removeFirst(tabs.count - Self.limit) }
    }

    mutating func popLast() -> ClosedTab? {
        tabs.popLast()
    }

    mutating func forgetAll() {
        tabs = []
    }
}
