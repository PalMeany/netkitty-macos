import AppKit
import Foundation
import Observation
import SwiftTerm

/// One terminal tab: a shell on a shared connection, and the view that draws it.
@MainActor
@Observable
final class TerminalSessionModel: Identifiable {
    enum Phase: Equatable {
        case connecting
        case running
        /// The shell ended and the connection may still be up.
        case ended(exitStatus: UInt32?)
        case lost
        case failed(String)
    }

    private enum Input {
        case bytes([UInt8])
        case resize(cols: UInt32, rows: UInt32)
    }

    let id = UUID()
    let hostId: String
    let hostLabel: String
    private(set) var phase: Phase = .connecting
    /// What the remote side set as its title. Comes from the server, and is untrusted.
    private(set) var remoteTitle = ""
    private(set) var connection: ManagedConnection?

    @ObservationIgnored let terminalView: NetKittyTerminalView
    @ObservationIgnored private let pool: ConnectionPool
    @ObservationIgnored private var session: TerminalSession?
    @ObservationIgnored private var pump: TerminalOutputPump?
    @ObservationIgnored private var input: AsyncStream<Input>.Continuation?
    @ObservationIgnored private var inputTask: Task<Void, Never>?
    @ObservationIgnored private var resizeTask: Task<Void, Never>?
    @ObservationIgnored private var bridge: TerminalViewBridge?
    @ObservationIgnored private var generation = 0
    /// What the view last reported. SwiftTerm does not expose it, and it starts at 80x25.
    @ObservationIgnored private var size: (cols: Int, rows: Int) = (80, 25)
    #if DEBUG
        /// Lets a test see what reached the terminal view. Not in a Release build.
        @ObservationIgnored var outputTap: (([UInt8]) -> Void)?
    #endif

    init(hostId: String, hostLabel: String, pool: ConnectionPool, settings: TerminalSettings) {
        self.hostId = hostId
        self.hostLabel = hostLabel
        self.pool = pool
        terminalView = NetKittyTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        terminalView.apply(settings)
        let bridge = TerminalViewBridge(model: self)
        self.bridge = bridge
        terminalView.terminalDelegate = bridge
    }

    var title: String {
        let remote = UntrustedText.singleLine(remoteTitle, limit: 60)
        return remote.isEmpty ? hostLabel : "\(hostLabel) — \(remote)"
    }

    var isLive: Bool { phase == .running }

    // MARK: Lifecycle

    /// Connects if needed, then opens a shell. Also what Reconnect does.
    func start() async {
        generation += 1
        let current = generation
        phase = .connecting
        if connection == nil {
            connection = pool.acquire(hostId: hostId, holder: id)
        }
        guard let connection else {
            phase = .failed("The vault is not available.")
            return
        }
        connection.connect()
        guard let ssh = await connection.waitForConnection() else {
            guard current == generation else { return }
            switch connection.state {
            case .failed(.message(let message)):
                phase = .failed(message)
            case .failed(.hostKeyChanged):
                // The view shows the blocking review for this state.
                phase = .connecting
            default:
                phase = .ended(exitStatus: nil)
            }
            return
        }
        guard current == generation else { return }
        await openShell(on: ssh, generation: current)
    }

    private func openShell(on ssh: SshConnection, generation current: Int) async {
        let opened = size
        let feedTarget = terminalView
        let pump = TerminalOutputPump(
            feed: { [weak self] bytes in
                feedTarget.feed(byteArray: bytes[...])
                #if DEBUG
                    self?.outputTap?(bytes)
                #else
                    _ = self
                #endif
            },
            closed: { [weak self] status in self?.shellClosed(status, generation: current) }
        )
        do {
            let session = try await ssh.openTerminal(
                cols: UInt32(opened.cols), rows: UInt32(opened.rows), term: "xterm-256color",
                delegate: pump
            )
            guard current == generation else {
                pump.stop()
                Task { try? await session.close() }
                return
            }
            self.pump = pump
            self.session = session
            startInputLoop(session)
            phase = .running
            // The window may have been resized while the shell was opening.
            if size != opened {
                input?.yield(.resize(cols: UInt32(size.cols), rows: UInt32(size.rows)))
            }
        } catch {
            pump.stop()
            phase = .failed(error.displayMessage)
        }
    }

    /// Keystrokes and resizes go through one queue, so that they stay in order however
    /// long a write takes.
    private func startInputLoop(_ session: TerminalSession) {
        input?.finish()
        inputTask?.cancel()
        let (stream, continuation) = AsyncStream<Input>.makeStream()
        input = continuation
        inputTask = Task.detached {
            for await item in stream {
                switch item {
                case .bytes(let bytes):
                    try? await session.write(bytes: Data(bytes))
                case .resize(let cols, let rows):
                    try? await session.resize(cols: cols, rows: rows)
                }
            }
        }
    }

    private func shellClosed(_ status: UInt32?, generation current: Int) {
        guard current == generation else { return }
        session = nil
        pump = nil
        input?.finish()
        input = nil
        if let ssh = connection?.ssh, !ssh.isClosed() {
            phase = .ended(exitStatus: status)
        } else {
            phase = status == nil ? .lost : .ended(exitStatus: status)
        }
    }

    func cancelConnecting() {
        connection?.cancel()
    }

    func reconnect() {
        guard !isLive else { return }
        feedLocal("\r\n\u{1B}[2m--- reconnecting ---\u{1B}[0m\r\n")
        Task { await start() }
    }

    /// Ends this tab's shell. The connection stays while another tab uses it.
    func disconnect() {
        generation += 1
        let session = self.session
        self.session = nil
        pump?.stop()
        pump = nil
        input?.finish()
        input = nil
        phase = .ended(exitStatus: nil)
        Task { try? await session?.close() }
    }

    func close() {
        disconnect()
        terminalView.terminalDelegate = nil
        bridge = nil
        pool.release(hostId: hostId, holder: id)
        connection = nil
    }

    private func feedLocal(_ text: String) {
        terminalView.feed(text: text)
    }

    // MARK: From the terminal view

    fileprivate func send(_ bytes: [UInt8]) {
        input?.yield(.bytes(bytes))
    }

    /// A live resize reports every step. Only where it stops matters to the server.
    fileprivate func sizeChanged(cols: Int, rows: Int) {
        size = (cols, rows)
        resizeTask?.cancel()
        resizeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(40))
            guard !Task.isCancelled else { return }
            self?.input?.yield(.resize(cols: UInt32(cols), rows: UInt32(rows)))
        }
    }

    fileprivate func titleChanged(_ title: String) {
        remoteTitle = title
    }
}

/// `TerminalViewDelegate`. SwiftTerm calls this on the main thread.
private final class TerminalViewBridge: TerminalViewDelegate {
    private weak var model: TerminalSessionModel?

    @MainActor
    init(model: TerminalSessionModel) {
        self.model = model
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        MainActor.assumeIsolated { model?.sizeChanged(cols: newCols, rows: newRows) }
    }

    func setTerminalTitle(source: TerminalView, title: String) {
        MainActor.assumeIsolated { model?.titleChanged(title) }
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        let bytes = Array(data)
        MainActor.assumeIsolated { model?.send(bytes) }
    }

    func scrolled(source: TerminalView, position: Double) {}

    /// Remote output can name any link, so only plain web links open.
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        guard let url = URL(string: link), let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https"
        else { return }
        MainActor.assumeIsolated { _ = NSWorkspace.shared.open(url) }
    }

    func bell(source: TerminalView) {
        MainActor.assumeIsolated { NSSound.beep() }
    }

    /// OSC 52 would let any server overwrite the Mac's clipboard, so it does nothing.
    func clipboardCopy(source: TerminalView, content: Data) {}

    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}
