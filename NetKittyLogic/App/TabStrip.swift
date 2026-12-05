import Foundation
import Observation

/// Which tab of the main window is showing. Vaults and SFTP are pinned at the left, as in
/// Termius; sessions follow in the order the user left them.
enum TabSelection: Hashable, Sendable {
    case vaults
    case sftp
    case session(UUID)
}

/// The order and selection of the main window's tabs, with no views. `SessionManager` keeps
/// what each session tab shows.
@MainActor
@Observable
final class TabStrip {
    private(set) var sessions: [UUID] = []
    var selection: TabSelection = .vaults
    /// Session tabs in the order they were last shown, for picking the next one on close.
    @ObservationIgnored private var recent: [UUID] = []

    var selectedSession: UUID? {
        if case .session(let id) = selection { return id }
        return nil
    }

    /// Every tab in strip order, pinned ones first.
    var all: [TabSelection] { [.vaults, .sftp] + sessions.map(TabSelection.session) }

    func select(_ tab: TabSelection) {
        if case .session(let id) = tab {
            guard sessions.contains(id) else { return }
            recent.removeAll { $0 == id }
            recent.append(id)
        }
        selection = tab
    }

    /// Adds a session after the selected one, or at the end, and shows it.
    func add(_ id: UUID) {
        guard !sessions.contains(id) else { return select(.session(id)) }
        if let current = selectedSession, let index = sessions.firstIndex(of: current) {
            sessions.insert(id, at: index + 1)
        } else {
            sessions.append(id)
        }
        select(.session(id))
    }

    /// Removes a session. Closing the shown one shows the session it was opened from, the
    /// one last shown before it, or Vaults.
    func remove(_ id: UUID) {
        guard let index = sessions.firstIndex(of: id) else { return }
        sessions.remove(at: index)
        recent.removeAll { $0 == id }
        guard selection == .session(id) else { return }
        if let previous = recent.last {
            selection = .session(previous)
        } else if !sessions.isEmpty {
            selection = .session(sessions[min(index, sessions.count - 1)])
        } else {
            selection = .vaults
        }
    }

    func move(_ id: UUID, to index: Int) {
        guard let from = sessions.firstIndex(of: id) else { return }
        sessions.remove(at: from)
        sessions.insert(id, at: max(0, min(index, sessions.count)))
    }

    /// Move Tab Left and Right: the shown session tab swaps with its neighbour. Session tabs
    /// stay after the pinned ones, and the ends do not wrap.
    func moveSelected(by offset: Int) {
        guard let id = selectedSession, let index = sessions.firstIndex(of: id) else { return }
        let target = index + offset
        guard sessions.indices.contains(target) else { return }
        move(id, to: target)
    }

    /// ⌘1 to ⌘8 pick a tab by position, and ⌘9 the last one.
    func select(number: Int) {
        let tabs = all
        guard number >= 1 else { return }
        if number == 9 { return select(tabs[tabs.count - 1]) }
        guard number <= tabs.count else { return }
        select(tabs[number - 1])
    }

    func selectNext() { step(1) }
    func selectPrevious() { step(-1) }

    private func step(_ offset: Int) {
        let tabs = all
        guard let index = tabs.firstIndex(of: selection) else { return select(.vaults) }
        select(tabs[(index + offset + tabs.count) % tabs.count])
    }
}
