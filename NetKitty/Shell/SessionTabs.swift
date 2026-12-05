import AppKit
import Observation
import SwiftUI

/// One session tab of the main window.
@MainActor
@Observable
final class SessionTab: Identifiable {
    let id = UUID()
    let terminal: TerminalTab
    /// Set by Rename. Otherwise the tab shows the host's name.
    var customTitle: String?

    init(terminal: TerminalTab) {
        self.terminal = terminal
    }

    var hostId: String { terminal.model.hostId }
    var title: String { customTitle ?? terminal.model.hostLabel }
    var isLive: Bool { terminal.model.isLive }
}

/// The main window's tabs: the pinned Vaults and SFTP tabs, and one tab per session. Sessions
/// live here rather than in windows, so that locking hides them and unlocking brings them
/// back as they were.
@MainActor
@Observable
final class SessionManager {
    let strip = TabStrip()
    private(set) var tabs: [UUID: SessionTab] = [:]
    /// What the pinned SFTP tab browses. One remote pane until the two-pane browser lands.
    private(set) var files: SftpBrowserModel?
    /// The side panel of terminal tabs (⌘.), and the page it shows. `nil` hides it.
    var sidePanel: TerminalPanelPage?
    /// What the side panel sent to terminals, newest first. Kept for this run only.
    var history = CommandHistory()
    /// For the palette's Recent connections.
    let recent = RecentHosts()

    @ObservationIgnored private let app: AppModel

    init(app: AppModel) {
        self.app = app
        app.onVaultRemoved = { [weak self] in self?.closeAll() }
    }

    var orderedTabs: [SessionTab] { strip.sessions.compactMap { tabs[$0] } }

    var activeTab: SessionTab? { strip.selectedSession.flatMap { tabs[$0] } }

    var activeTerminal: TerminalSessionModel? { activeTab?.terminal.model }

    func toggleSidePanel() {
        sidePanel = sidePanel == nil ? .snippets : nil
    }

    /// Pastes or runs text in the active terminal, and remembers it.
    func send(_ script: String, run: Bool) {
        guard let tab = activeTab, tab.isLive else { return }
        tab.terminal.model.send(SnippetText.bytes(for: script, run: run))
        history.record(script, hostLabel: tab.title)
        let view = tab.terminal.view
        view.window?.makeFirstResponder(view)
    }

    /// The host behind what is showing, for Open Files and New Tab.
    var activeHostId: String? {
        switch strip.selection {
        case .vaults: nil
        case .sftp: files?.hostId
        case .session: activeTab?.hostId
        }
    }

    // MARK: Opening

    func openTerminal(hostId: String) {
        guard let host = app.vault.host(hostId) else { return }
        let terminal = TerminalTab(
            hostId: hostId, hostLabel: host.label, pool: app.pool, settings: app.terminalSettings
        )
        #if DEBUG
            attachOutputLog(to: terminal.model)
            terminal.model.firstCommand = app.firstCommand
        #endif
        let tab = SessionTab(terminal: terminal)
        recent.record(hostId)
        tabs[tab.id] = tab
        strip.add(tab.id)
        Task { await terminal.model.start() }
    }

    /// Shows the SFTP tab on this host.
    func openFiles(hostId: String) {
        guard let host = app.vault.host(hostId) else { return }
        if files?.hostId != hostId {
            files?.close()
            let model = SftpBrowserModel(hostId: hostId, title: host.label, pool: app.pool)
            files = model
            Task { await model.start() }
        }
        strip.select(.sftp)
    }

    func closeFiles() {
        files?.close()
        files = nil
    }

    func duplicate(_ id: UUID) {
        guard let tab = tabs[id] else { return }
        openTerminal(hostId: tab.hostId)
    }

    func rename(_ id: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        tabs[id]?.customTitle = trimmed.isEmpty ? nil : trimmed
    }

    // MARK: Closing

    /// Asks first when something is running in the tab.
    func close(_ id: UUID) {
        guard let tab = tabs[id] else { return }
        if tab.isLive, !confirmClose(count: 1) { return }
        discard(id)
    }

    /// ⌘W: closes the session tab that is showing. On a pinned tab it closes the window.
    func closeActive() {
        if let id = strip.selectedSession {
            close(id)
        } else {
            NSApp.keyWindow?.performClose(nil)
        }
    }

    func closeOthers(than id: UUID) {
        let others = strip.sessions.filter { $0 != id }
        let live = others.filter { tabs[$0]?.isLive == true }.count
        if live > 0, !confirmClose(count: live) { return }
        others.forEach(discard)
    }

    private func discard(_ id: UUID) {
        tabs[id]?.terminal.close()
        tabs[id] = nil
        strip.remove(id)
    }

    /// The vault these sessions came from has left this Mac.
    private func closeAll() {
        strip.sessions.forEach(discard)
        closeFiles()
        recent.forget()
        strip.select(.vaults)
    }

    /// Live sessions that would end when the window closes.
    var liveCount: Int { tabs.values.filter(\.isLive).count }

    private func confirmClose(count: Int) -> Bool {
        let alert = NSAlert()
        alert.messageText = count == 1 ? "Close this session?" : "Close \(count) sessions?"
        alert.informativeText = "Anything running in it will stop."
        alert.addButton(withTitle: "Close")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    #if DEBUG
        /// Lets a UI test read what reached the terminal, which a custom view doesn't expose
        /// to accessibility. Scripted runs only, and it does not exist in a Release build.
        private func attachOutputLog(to model: TerminalSessionModel) {
            guard let path = ProcessInfo.processInfo.environment["NETKITTY_TERMINAL_LOG"]
            else { return }
            FileManager.default.createFile(atPath: path, contents: nil)
            guard let handle = FileHandle(forWritingAtPath: path) else { return }
            model.outputTap = { bytes in
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: Data(bytes))
            }
        }
    #endif
}
