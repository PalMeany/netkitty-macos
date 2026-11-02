import AppKit
import Observation
import SwiftUI

/// What one window or tab shows.
@MainActor
enum SessionContent {
    case terminal(TerminalTab)
    case files(SftpBrowserModel)

    var hostId: String {
        switch self {
        case .terminal(let tab): tab.model.hostId
        case .files(let model): model.hostId
        }
    }

    var isLive: Bool {
        switch self {
        case .terminal(let tab): tab.model.isLive
        case .files(let model): model.transfers.contains { $0.state == .running }
        }
    }
}

/// Terminal and file windows. They are real `NSWindow`s, so that macOS supplies the tab
/// bar, tab dragging, Merge All Windows and Move Tab to New Window.
@MainActor
@Observable
final class SessionManager {
    static let tabbingIdentifier = "dev.netkitty.session"

    private(set) var controllers: [SessionWindowController] = []
    /// The session in the key window, for the menus.
    private(set) var activeController: SessionWindowController?

    @ObservationIgnored private let app: AppModel

    init(app: AppModel) {
        self.app = app
        app.onVaultRemoved = { [weak self] in self?.closeAll() }
    }

    var activeTerminal: TerminalSessionModel? {
        guard case .terminal(let tab) = activeController?.content else { return nil }
        return tab.model
    }

    /// The vault these sessions came from has left this Mac.
    private func closeAll() {
        controllers.forEach { $0.closeWithoutAsking() }
    }

    func openTerminal(hostId: String, newWindow: Bool = false) {
        guard let host = app.vault.host(hostId) else { return }
        let tab = TerminalTab(
            hostId: hostId, hostLabel: host.label, pool: app.pool, settings: app.terminalSettings
        )
        #if DEBUG
            attachOutputLog(to: tab.model)
            tab.model.firstCommand = app.firstCommand
        #endif
        open(.terminal(tab), newWindow: newWindow)
        Task { await tab.model.start() }
    }

    func openFiles(hostId: String, newWindow: Bool = false) {
        guard let host = app.vault.host(hostId) else { return }
        let model = SftpBrowserModel(hostId: hostId, title: host.label, pool: app.pool)
        open(.files(model), newWindow: newWindow)
        Task { await model.start() }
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

    private func open(_ content: SessionContent, newWindow: Bool) {
        let controller = SessionWindowController(content: content, app: app, manager: self)
        controllers.append(controller)
        guard let window = controller.window else { return }
        if !newWindow, let anchor = NSApp.keyWindow.flatMap(tabAnchor) ?? anyTabAnchor() {
            anchor.addTabbedWindow(window, ordered: .above)
        }
        controller.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        controller.focusContent()
    }

    private func tabAnchor(_ window: NSWindow) -> NSWindow? {
        window.tabbingIdentifier == Self.tabbingIdentifier ? window : nil
    }

    private func anyTabAnchor() -> NSWindow? {
        controllers.compactMap(\.window).last { $0.isVisible }
    }

    fileprivate func didBecomeKey(_ controller: SessionWindowController) {
        activeController = controller
    }

    fileprivate func didResignKey(_ controller: SessionWindowController) {
        if activeController === controller { activeController = nil }
    }

    fileprivate func didClose(_ controller: SessionWindowController) {
        controllers.removeAll { $0 === controller }
        if activeController === controller { activeController = nil }
    }

    func newTabLikeActive() {
        guard let hostId = activeController?.content.hostId else { return }
        openTerminal(hostId: hostId)
    }
}

final class SessionWindowController: NSWindowController, NSWindowDelegate {
    let content: SessionContent
    private weak var manager: SessionManager?
    private var closeConfirmed = false

    init(content: SessionContent, app: AppModel, manager: SessionManager) {
        self.content = content
        self.manager = manager
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        window.tabbingMode = .preferred
        window.tabbingIdentifier = SessionManager.tabbingIdentifier
        window.minSize = NSSize(width: 480, height: 280)
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("NetKittySession")
        super.init(window: window)
        window.delegate = self

        let root = SessionRootView(content: content)
            .environment(app)
            .environment(manager)
        let hosting = NSHostingView(rootView: root)
        // The window sets the size, and the terminal follows it.
        hosting.sizingOptions = []
        window.contentView = hosting
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Session windows are created in code")
    }

    func focusContent() {
        if case .terminal(let tab) = content {
            window?.makeFirstResponder(tab.view)
        }
    }

    func closeWithoutAsking() {
        closeConfirmed = true
        window?.performClose(nil)
    }

    /// The `+` button in the tab bar.
    override func newWindowForTab(_ sender: Any?) {
        manager?.openTerminal(hostId: content.hostId)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        manager?.didBecomeKey(self)
        focusContent()
    }

    func windowDidResignKey(_ notification: Notification) {
        manager?.didResignKey(self)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard content.isLive, !closeConfirmed else { return true }
        let alert = NSAlert()
        alert.messageText = "Close this session?"
        alert.informativeText = "Anything running in it will stop."
        alert.addButton(withTitle: "Close")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: sender) { [weak self, weak sender] response in
            guard response == .alertFirstButtonReturn else { return }
            MainActor.assumeIsolated {
                self?.closeConfirmed = true
                sender?.performClose(nil)
            }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        switch content {
        case .terminal(let tab): tab.close()
        case .files(let model): model.close()
        }
        manager?.didClose(self)
    }
}
