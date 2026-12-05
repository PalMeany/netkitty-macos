import AppKit
import Observation
import SwiftUI

/// One session tab of the main window: one terminal, or several in nested splits.
@MainActor
@Observable
final class SessionTab: Identifiable {
    let id = UUID()
    private(set) var layout: PaneLayout
    private var panes: [UUID: TerminalTab] = [:]
    /// Set by Rename. Otherwise the tab shows the host's name.
    var customTitle: String?

    init(terminal: TerminalTab) {
        layout = PaneLayout(first: terminal.model.id)
        attach(terminal)
    }

    /// A tab made of panes that already exist, as a saved workspace opens.
    init(layout: PaneLayout, panes: [TerminalTab]) {
        self.layout = layout
        panes.forEach(attach)
    }

    /// The focused pane. Menus, the side panel and the tab's title act on it.
    var terminal: TerminalTab { panes[layout.focused]! }
    var orderedPanes: [TerminalTab] { layout.panes.compactMap { panes[$0] } }

    var hostId: String { terminal.model.hostId }
    var title: String {
        if let customTitle { return customTitle }
        return layout.isSplit ? "\(terminal.model.hostLabel) +\(layout.panes.count - 1)" : terminal.model.hostLabel
    }
    var isLive: Bool { panes.values.contains { $0.model.isLive } }
    var liveCount: Int { panes.values.filter { $0.model.isLive }.count }

    var broadcast: Bool {
        get { layout.broadcast }
        set { layout.broadcast = newValue }
    }

    func add(_ pane: TerminalTab, axis: PaneLayout.Axis) -> Bool {
        guard layout.split(adding: pane.model.id, axis: axis) else { return false }
        attach(pane)
        return true
    }

    /// Returns false for the last pane: closing that closes the tab.
    func remove(_ paneId: UUID) -> Bool {
        guard layout.remove(paneId) else { return false }
        panes.removeValue(forKey: paneId)?.close()
        return true
    }

    func focus(_ paneId: UUID) { layout.focus(paneId) }

    // MARK: Moving panes

    /// Takes a pane out without ending it, for a tab of its own. Not the last one.
    func detach(_ paneId: UUID) -> TerminalTab? {
        guard panes[paneId] != nil, layout.remove(paneId) else { return nil }
        return panes.removeValue(forKey: paneId)
    }

    /// Takes every pane of another tab, as it is laid out, beside one of this tab's panes.
    /// Their sessions keep running. Broadcast stops, so that no host joins it unseen.
    func absorb(_ other: SessionTab, beside paneId: UUID, on side: PaneLayout.Direction) -> Bool {
        guard other !== self,
            layout.insert(other.layout.root, beside: paneId, on: side, focus: other.layout.focused)
        else { return false }
        other.panes.values.forEach(attach)
        other.panes = [:]
        layout.broadcast = false
        return true
    }

    func move(_ paneId: UUID, beside target: UUID, on side: PaneLayout.Direction) -> Bool {
        layout.move(paneId, beside: target, on: side)
    }

    func swap(_ a: UUID, _ b: UUID) -> Bool {
        layout.swap(a, b)
    }

    func contains(_ paneId: UUID) -> Bool { panes[paneId] != nil }

    func toggleZoom(_ paneId: UUID) {
        layout.toggleZoom(paneId)
        terminal.view.window?.makeFirstResponder(terminal.view)
    }

    func focus(_ direction: PaneLayout.Direction) {
        layout.focus(direction, in: paneArea)
        terminal.view.window?.makeFirstResponder(terminal.view)
    }

    /// The size the panes were last drawn in, so that the arrows follow what is on screen.
    @ObservationIgnored var paneArea = CGSize(width: 1, height: 1)

    /// Dragging a divider.
    func setRatio(_ ratio: Double, at path: [SplitSide]) {
        layout.setRatio(ratio, at: path)
    }

    /// Double-clicking a divider.
    func equalize(at path: [SplitSide]) {
        layout.equalize(at: path)
    }

    func focusNext() {
        layout.focusNext()
        terminal.view.window?.makeFirstResponder(terminal.view)
    }

    func focusPrevious() {
        layout.focusPrevious()
        terminal.view.window?.makeFirstResponder(terminal.view)
    }

    /// Ends every pane. The panes stay, so that a view drawn once more still finds them.
    func closeAll() {
        panes.values.forEach { $0.close() }
    }

    private func attach(_ pane: TerminalTab) {
        let paneId = pane.model.id
        panes[paneId] = pane
        pane.view.onFocus = { [weak self] in self?.layout.focus(paneId) }
        pane.inputRoute = { [weak self] bytes in self?.input(bytes, from: paneId) }
    }

    /// Text from the side panel: it goes where typing in the focused pane goes, so to every
    /// pane while broadcasting.
    func send(_ bytes: [UInt8]) {
        input(bytes, from: layout.focused)
    }

    /// The side panel sends to the focused pane, so that pane has to be up.
    var canSend: Bool { terminal.model.isLive }

    private func input(_ bytes: [UInt8], from source: UUID) {
        for target in layout.targets(forInputFrom: source) {
            panes[target]?.model.send(bytes)
        }
    }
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
    /// The side panel's Search page, kept here so that the Find menu items reach it.
    var search = TerminalSearchState()
    /// The local pane of the SFTP tab. It keeps its folder while other tabs are shown.
    let local = LocalBrowserModel()
    /// Files the local pane sends to the remote pane.
    var uploadRequest: [URL] = []
    /// For the palette's Recent connections.
    let recent = RecentHosts()
    /// Tabs closed this run, for Reopen Closed Tab.
    private(set) var closedTabs = ClosedTabs()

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
        guard let tab = activeTab, tab.canSend else { return }
        tab.send(SnippetText.bytes(for: script, run: run))
        history.record(script, hostLabel: tab.title)
        let view = tab.terminal.view
        view.window?.makeFirstResponder(view)
    }

    /// The host behind what is showing, for Open Files and New Tab.
    var activeHostId: String? {
        switch strip.selection {
        case .vaults: nil
        case .sftp: files?.hostId
        case .session: activeTab.flatMap { $0.terminal.model.isLocal ? nil : $0.hostId }
        }
    }

    // MARK: Opening

    func openTerminal(hostId: String, startupInput: [UInt8]? = nil) {
        guard let terminal = makeTerminal(hostId: hostId) else { return }
        // A snippet run on this host wins over the host's own startup snippet.
        terminal.model.startupInput = startupInput ?? app.vault.startupInput(forHost: hostId)
        let tab = SessionTab(terminal: terminal)
        // A quick connect is not a saved host, so it is not a recent one either.
        if !hostId.hasPrefix(ConnectionPool.directPrefix) { recent.record(hostId) }
        tabs[tab.id] = tab
        strip.add(tab.id)
        Task { await terminal.model.start() }
    }

    /// Runs a snippet on each host, in a tab of its own, once the shell is up. Every tab
    /// asks for whatever its host needs, as a normal connection does.
    func run(_ script: String, on hostIds: [String]) {
        let bytes = SnippetText.bytes(for: script, run: true)
        for hostId in hostIds {
            openTerminal(hostId: hostId, startupInput: bytes)
        }
        if let host = hostIds.first.flatMap(app.vault.host) {
            history.record(script, hostLabel: hostIds.count > 1 ? "\(host.label) +\(hostIds.count - 1)" : host.label)
        }
    }

    /// Quick connect, as Termius does it: `user@host` from the omnibox or the palette opens a
    /// terminal tab at once, without saving a host. Returns why it could not, if it could not.
    @discardableResult
    func openQuickConnect(_ target: QuickConnectTarget) -> String? {
        var key: String?
        if let path = target.keyPath {
            switch Self.readPrivateKey(path) {
            case .success(let text): key = text
            case .failure(let message): return message
            }
        }
        let details = target.direct(defaultUser: NSUserName(), privateKey: key)
        let id = app.pool.registerDirect(details, label: "\(details.username)@\(target.host)")
        openTerminal(hostId: id)
        return nil
    }

    private enum KeyRead { case success(String), failure(String) }

    /// The key named by `-i`, read once here. A private key is small; anything larger, or
    /// not text, is not one.
    private static func readPrivateKey(_ path: String) -> KeyRead {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
            return .failure("NetKitty can’t read the key file \(path).")
        }
        guard size <= 64 * 1024, let data = try? Data(contentsOf: url),
            let text = String(data: data, encoding: .utf8), text.contains("PRIVATE KEY")
        else { return .failure("\(path) is not a private key file.") }
        return .success(text)
    }

    /// ⌘L: a shell on this Mac, in a new tab.
    func openLocalTerminal() {
        let terminal = TerminalTab(localWith: app.pool, settings: app.terminalSettings)
        let tab = SessionTab(terminal: terminal)
        tabs[tab.id] = tab
        strip.add(tab.id)
        Task { await terminal.model.start() }
    }

    /// Splits the active tab with a new pane on a host, the tab's own host by default.
    func split(_ axis: PaneLayout.Axis, hostId: String? = nil) {
        guard let tab = activeTab, tab.layout.canSplit,
            let terminal = makeTerminal(hostId: hostId ?? tab.hostId)
        else { return }
        guard tab.add(terminal, axis: axis) else { return terminal.close() }
        // Recent connections are hosts; a local shell is not one.
        if !terminal.model.isLocal { recent.record(terminal.model.hostId) }
        Task { await terminal.model.start() }
        DispatchQueue.main.async { terminal.view.window?.makeFirstResponder(terminal.view) }
    }

    /// Closes one pane of a split tab, or the tab when it is the last.
    func closePane(_ paneId: UUID, in tabId: UUID) {
        guard let tab = tabs[tabId] else { return }
        guard tab.layout.isSplit else { return close(tabId) }
        let pane = tab.orderedPanes.first { $0.model.id == paneId }
        if pane?.model.isLive == true, !confirmClose(count: 1) { return }
        _ = tab.remove(paneId)
        DispatchQueue.main.async { tab.terminal.view.window?.makeFirstResponder(tab.terminal.view) }
    }

    // MARK: Drag to split

    /// What is being dragged inside the window, set when the drag starts. A drop checks the
    /// item it gets against this, so a stale value after a cancelled drag does no harm.
    @ObservationIgnored var dragging: PaneDragPayload?

    /// Whether a drag can land on a tab's terminals.
    func accepts(_ payload: PaneDragPayload, on tabId: UUID) -> Bool {
        guard let tab = tabs[tabId] else { return false }
        switch payload {
        case .tab(let source):
            guard source != tabId, let other = tabs[source] else { return false }
            return tab.layout.panes.count + other.layout.panes.count <= PaneLayout.maxPanes
        case .pane(let pane):
            return tab.contains(pane) && tab.layout.isSplit
        }
    }

    /// Drops a tab or a pane next to a pane of a tab. A tab leaves the strip and its
    /// sessions move into the split as they are, still connected.
    @discardableResult
    func drop(_ payload: PaneDragPayload, on tabId: UUID, at paneId: UUID, target: PaneDropTarget) -> Bool {
        dragging = nil
        guard accepts(payload, on: tabId), let tab = tabs[tabId] else { return false }
        let moved: Bool
        switch (payload, target) {
        case (.tab(let source), .edge(let side)):
            guard let other = tabs[source], tab.absorb(other, beside: paneId, on: side) else { return false }
            tabs[source] = nil
            strip.remove(source)
            strip.select(.session(tabId))
            moved = true
        case (.tab, .center):
            moved = false
        case (.pane(let pane), .edge(let side)):
            moved = tab.move(pane, beside: paneId, on: side)
        case (.pane(let pane), .center):
            moved = tab.swap(pane, paneId)
        }
        if moved { DispatchQueue.main.async { tab.terminal.view.window?.makeFirstResponder(tab.terminal.view) } }
        return moved
    }

    /// A pane of a split tab goes to a tab of its own, after its tab or at `index` in the
    /// strip, and shows. Its session keeps running.
    func moveToNewTab(_ paneId: UUID, from tabId: UUID, at index: Int? = nil) {
        dragging = nil
        guard let tab = tabs[tabId], let pane = tab.detach(paneId) else { return }
        let new = SessionTab(terminal: pane)
        tabs[new.id] = new
        strip.select(.session(tabId))
        strip.add(new.id)
        if let index { strip.move(new.id, to: index) }
        DispatchQueue.main.async { pane.view.window?.makeFirstResponder(pane.view) }
    }

    /// The tab that holds a pane.
    func tab(holding paneId: UUID) -> SessionTab? {
        tabs.values.first { $0.contains(paneId) }
    }

    func toggleBroadcast() {
        guard let tab = activeTab, tab.layout.isSplit else { return }
        tab.broadcast.toggle()
    }

    private func makeTerminal(hostId: String) -> TerminalTab? {
        if hostId == TerminalSessionModel.localHostId {
            return TerminalTab(localWith: app.pool, settings: app.terminalSettings)
        }
        guard let label = app.vault.host(hostId)?.label ?? app.pool.directLabel(hostId) else { return nil }
        let terminal = TerminalTab(
            hostId: hostId, hostLabel: label, pool: app.pool, settings: app.terminalSettings
        )
        #if DEBUG
            attachOutputLog(to: terminal.model)
            terminal.model.firstCommand = app.firstCommand
        #endif
        return terminal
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
        if tab.terminal.model.isLocal { return openLocalTerminal() }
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
        if tab.isLive, !confirmClose(count: tab.liveCount) { return }
        discard(id)
    }

    /// ⌘W: closes the focused pane of a split tab, the session tab that is showing, or on a
    /// pinned tab the window.
    func closeActive() {
        if let id = strip.selectedSession {
            if let tab = tabs[id], tab.layout.isSplit {
                closePane(tab.layout.focused, in: id)
            } else {
                close(id)
            }
        } else {
            NSApp.keyWindow?.performClose(nil)
        }
    }

    func closeOthers(than id: UUID) {
        let others = strip.sessions.filter { $0 != id }
        let live = others.compactMap { tabs[$0]?.liveCount }.reduce(0, +)
        if live > 0, !confirmClose(count: live) { return }
        others.forEach(discard)
    }

    /// ⇧⌘T: the last tab closed, on the same hosts, split the same way.
    func reopenClosedTab() {
        guard let closed = closedTabs.popLast(), let first = closed.hostIds.first else { return }
        let before = strip.selectedSession
        if first == TerminalSessionModel.localHostId {
            openLocalTerminal()
        } else {
            openTerminal(hostId: first)
        }
        // The host may have left the vault since.
        guard let tab = activeTab, tab.id != before else { return }
        tab.customTitle = closed.customTitle
        for hostId in closed.hostIds.dropFirst() {
            split(closed.sideBySide ? .horizontal : .vertical, hostId: hostId)
        }
    }

    private func discard(_ id: UUID) {
        if let tab = tabs[id] {
            let focused = tab.terminal.model.id
            let panes = [tab.terminal] + tab.orderedPanes.filter { $0.model.id != focused }
            closedTabs.record(
                ClosedTab(
                    hostIds: panes.map(\.model.hostId), sideBySide: tab.layout.shape != .rows,
                    customTitle: tab.customTitle))
        }
        tabs[id]?.closeAll()
        tabs[id] = nil
        strip.remove(id)
    }

    /// The vault these sessions came from has left this Mac.
    private func closeAll() {
        strip.sessions.forEach(discard)
        closedTabs.forgetAll()
        closeFiles()
        recent.forget()
        strip.select(.vaults)
    }

    /// Live sessions that would end when the window closes.
    var liveCount: Int { tabs.values.map(\.liveCount).reduce(0, +) }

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
