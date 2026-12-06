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
    /// Set by Rename, or the workspace's name. Otherwise the tab shows the host's name.
    var customTitle: String?
    /// A line above the panes, such as which panes of a workspace could not open.
    var note: String?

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

    /// The host behind a pane, for saving the layout.
    func hostId(of paneId: UUID) -> String? { panes[paneId]?.model.hostId }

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
    /// The right pane of the SFTP tab, when it shows a host.
    var files: SftpBrowserModel? { panes.right.remote }
    /// The side panel of terminal tabs (⌘.), and the page it shows. `nil` hides it.
    var sidePanel: TerminalPanelPage?
    /// What the side panel sent to terminals, newest first. Kept for this run only.
    var history = CommandHistory()
    /// The side panel's Search page, kept here so that the Find menu items reach it.
    var search = TerminalSearchState()
    /// The local pane of the SFTP tab. It keeps its folder while other tabs are shown.
    // Read when the SFTP tab first shows it, off the main thread: never at launch.
    let local: LocalBrowserModel
    /// The two panes of the SFTP tab, each this Mac or a host.
    let panes: SftpPanes
    /// For the palette's Recent connections.
    let recent = RecentHosts()
    /// Tabs closed this run, for Reopen Closed Tab.
    private(set) var closedTabs = ClosedTabs()
    /// Saved workspaces, and the tabs to reopen at the next launch.
    let workspaces: WorkspaceStore
    /// Reopen runs once a run, at the first unlock; then what is open gets recorded.
    @ObservationIgnored var reopenDone = false
    @ObservationIgnored var recordTask: Task<Void, Never>?

    @ObservationIgnored let app: AppModel

    init(app: AppModel) {
        self.app = app
        let local = LocalBrowserModel(loadsNow: false)
        self.local = local
        panes = SftpPanes(
            local: local, makeLocal: { LocalBrowserModel(loadsNow: false) },
            makeRemote: { [weak app] hostId in
                guard let app, let host = app.vault.host(hostId) else { return nil }
                return SftpBrowserModel(hostId: hostId, title: host.label, pool: app.pool)
            })
        workspaces = WorkspaceStore(directory: app.environment.dataDirectory, defaults: app.environment.defaults)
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
        case .sftp: files?.hostId ?? panes.left.remote?.hostId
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
        if target.kind == .telnet {
            openTerminal(hostId: app.pool.registerTelnet(target.telnet, label: target.label, command: target.command))
            return nil
        }
        var key: String?
        if let path = target.keyPath {
            switch Self.readPrivateKey(path) {
            case .success(let text): key = text
            case .failure(let message): return message
            }
        }
        // `-J` goes only through saved hosts: each hop signs in with its own credentials.
        let jumpIds: [String]
        switch target.jumpHostIds(among: app.vault.hosts, username: { app.vault.resolvedIdentity(for: $0)?.username }) {
        case .success(let ids): jumpIds = ids
        case .failure(let problem): return problem.message
        }
        let details = target.direct(defaultUser: NSUserName(), privateKey: key, jumpHostIds: jumpIds)
        let label = "\(details.username)@\(target.host)"
        let id = target.kind == .mosh
            ? app.pool.registerMosh(details, label: label, command: target.command)
            : app.pool.registerDirect(details, label: label, command: target.command)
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

    /// A terminal made elsewhere, such as a shared session, in a new tab.
    func openTab(with terminal: TerminalTab) {
        let tab = SessionTab(terminal: terminal)
        tabs[tab.id] = tab
        strip.add(tab.id)
        Task { await terminal.model.start() }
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

    // MARK: Workspaces and reopening

    /// A tab's layout and hosts, as a workspace or Reopen keeps them.
    func savedLayout(of tab: SessionTab) -> SavedTab? {
        SavedTab(title: tab.customTitle, layout: tab.layout) { pane in
            app.multiplayer.viewerPanes.contains(pane) ? nil : tab.hostId(of: pane)
        }
    }

    /// Quick connects aside, a tab has something to save.
    func canSaveWorkspace(_ tab: SessionTab) -> Bool { savedLayout(of: tab) != nil }

    /// ⌘S: saves the tab's layout under a name, and the tab takes the name.
    @discardableResult
    func saveWorkspace(of tabId: UUID, name: String) -> Workspace? {
        guard let tab = tabs[tabId], let saved = savedLayout(of: tab),
            let workspace = workspaces.save(name: name, root: saved.root)
        else { return nil }
        tab.customTitle = workspace.name
        return workspace
    }

    /// Opens a workspace in a new tab and connects every pane.
    func openWorkspace(_ workspace: Workspace) {
        guard openSaved(SavedTab(title: workspace.name, root: workspace.root), title: workspace.name) == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Nothing to open"
        alert.informativeText = "The hosts of “\(workspace.name)” are no longer in the vault."
        alert.runModal()
    }

    /// A tab on a saved layout, each pane connecting. Panes whose host left the vault are
    /// left out, with a note in the tab; `nil` when none is left.
    @discardableResult
    func openSaved(_ saved: SavedTab, title: String?) -> SessionTab? {
        let (root, dropped) = Workspace.resolve(saved.root) { [app] hostId in
            app.vault.host(hostId) != nil || app.vault.serialHost(hostId) != nil || app.pool.directLabel(hostId) != nil
        }
        guard let root else { return nil }
        var terminals: [TerminalTab] = []
        let ids = root.compactMap { pane -> UUID? in
            guard let terminal = makeTerminal(hostId: pane.hostId) else { return nil }
            if !terminal.model.isLocal {
                terminal.model.startupInput = app.vault.startupInput(forHost: pane.hostId)
            }
            terminals.append(terminal)
            return terminal.model.id
        }
        let focus = dropped == 0 ? ids.flatMap { ids in ids.leaves.indices.contains(saved.focused) ? ids.leaves[saved.focused] : nil } : nil
        guard let ids, let layout = PaneLayout(root: ids, focused: focus) else {
            terminals.forEach { $0.close() }
            return nil
        }
        let tab = SessionTab(layout: layout, panes: terminals)
        tab.customTitle = title
        if dropped > 0 {
            tab.note = dropped == 1
                ? "1 pane was left out: its host is no longer in the vault."
                : "\(dropped) panes were left out: their hosts are no longer in the vault."
        }
        tabs[tab.id] = tab
        strip.add(tab.id)
        for terminal in terminals {
            let hostId = terminal.model.hostId
            if !terminal.model.isLocal, !hostId.hasPrefix(ConnectionPool.directPrefix) { recent.record(hostId) }
            Task { await terminal.model.start() }
        }
        return tab
    }

    /// At the first unlock of a run: the tabs open when NetKitty last quit, if Reopen is on.
    /// From then on, what is open is recorded for the next launch.
    func reopenTabsOnce() {
        guard !reopenDone else { return }
        reopenDone = true
        if tabs.isEmpty, let open = workspaces.openTabsToRestore() {
            let opened = open.tabs.map { openSaved($0, title: $0.title)?.id }
            if let index = open.selected, opened.indices.contains(index), let id = opened[index] {
                strip.select(.session(id))
            } else {
                strip.select(.vaults)
            }
        }
        recordOpenTabs()
    }

    /// The session tabs as Reopen keeps them: hosts and layouts, never what was on screen.
    private func openTabsSnapshot() -> OpenTabs {
        var saved: [SavedTab] = []
        var selected: Int?
        for tab in orderedTabs {
            guard let layout = savedLayout(of: tab) else { continue }
            if strip.selection == .session(tab.id) { selected = saved.count }
            saved.append(layout)
        }
        return OpenTabs(tabs: saved, selected: selected)
    }

    /// Writes the open tabs, and again shortly after anything about them changes.
    private func recordOpenTabs() {
        let snapshot = withObservationTracking { openTabsSnapshot() } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.scheduleOpenTabsRecord() }
        }
        workspaces.recordOpenTabs(snapshot)
    }

    private func scheduleOpenTabsRecord() {
        guard recordTask == nil else { return }
        recordTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            self?.recordTask = nil
            self?.recordOpenTabs()
        }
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

    func makeTerminal(hostId: String) -> TerminalTab? {
        if hostId == TerminalSessionModel.localHostId {
            return TerminalTab(localWith: app.pool, settings: app.terminalSettings)
        }
        guard let label = app.vault.host(hostId)?.label ?? app.vault.serialHost(hostId)?.label
            ?? app.pool.directLabel(hostId)
        else { return nil }
        let terminal = TerminalTab(
            hostId: hostId, hostLabel: label, pool: app.pool, settings: app.terminalSettings
        )
        #if DEBUG
            attachOutputLog(to: terminal.model)
            terminal.model.firstCommand = app.firstCommand
        #endif
        applySessionLogPolicy(to: terminal)
        return terminal
    }

    /// Shows the SFTP tab on this host, in the right pane.
    func openFiles(hostId: String) {
        // Telnet has no SSH, so no SFTP.
        guard let host = app.vault.host(hostId), host.hostProtocol.hasSsh else { return }
        showFiles(.host(hostId), on: .right)
        strip.select(.sftp)
    }

    /// Puts this Mac or a host in one pane of the SFTP tab, or the host list for nil.
    func showFiles(_ source: SftpPaneSource?, on side: SftpPaneSide) {
        if let model = panes.show(source, on: side) {
            Task { await model.start() }
        }
    }

    func closeFiles() {
        panes.show(nil, on: .right)
    }

    func duplicate(_ id: UUID) {
        guard let tab = tabs[id] else { return }
        if app.multiplayer.viewerPanes.contains(tab.terminal.model.id) { return }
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
        if let layout = closed.layout {
            openSaved(layout, title: closed.customTitle)
            return
        }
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
        // Someone else's shared session can't be reopened, so it is not offered.
        if let tab = tabs[id], !tab.orderedPanes.contains(where: { app.multiplayer.viewerPanes.contains($0.model.id) }) {
            let focused = tab.terminal.model.id
            let panes = [tab.terminal] + tab.orderedPanes.filter { $0.model.id != focused }
            closedTabs.record(
                ClosedTab(
                    hostIds: panes.map(\.model.hostId), sideBySide: tab.layout.shape != .rows,
                    customTitle: tab.customTitle,
                    layout: tab.layout.root.compactMap { tab.hostId(of: $0).map(WorkspacePane.init) }.map {
                        SavedTab(title: tab.customTitle, root: $0, focused: tab.layout.panes.firstIndex(of: focused) ?? 0)
                    }))
        }
        tabs[id]?.closeAll()
        tabs[id] = nil
        strip.remove(id)
    }

    /// The vault these sessions came from has left this Mac.
    private func closeAll() {
        strip.sessions.forEach(discard)
        closedTabs.forgetAll()
        panes.closeRemotes()
        recent.forget()
        workspaces.forgetAll()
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
