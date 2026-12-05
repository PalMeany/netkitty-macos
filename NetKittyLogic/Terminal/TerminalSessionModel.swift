import Foundation
import Observation

/// What a terminal session draws on. SwiftTerm's view in the app, and a recorder in tests.
@MainActor
protocol TerminalScreen: AnyObject {
    func show(bytes: [UInt8])
    func show(text: String)
}

/// A shell on this Mac, behind a pseudo-terminal. The app runs it with SwiftTerm; tests
/// use a fake.
@MainActor
protocol LocalShell: AnyObject {
    /// Starts the shell. Returns why it could not, or nil.
    func start(
        cols: Int, rows: Int, output: @escaping ([UInt8]) -> Void,
        exited: @escaping (Int32?) -> Void
    ) -> String?
    func write(_ bytes: [UInt8])
    func resize(cols: Int, rows: Int)
    func terminate()
}

/// One terminal tab: a shell on a shared connection, or a local shell.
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

    #if DEBUG
        /// For the offscreen screen renderer only: a tab drawn in a given state.
        func setPhaseForRendering(_ phase: Phase) { self.phase = phase }
    #endif
    /// What the remote side set as its title. Comes from the server, and is untrusted.
    private(set) var remoteTitle = ""
    private(set) var connection: ManagedConnection?
    /// Typed into the shell once it is up, for a snippet run on this host. Used once.
    @ObservationIgnored var startupInput: [UInt8]?

    @ObservationIgnored private let screen: TerminalScreen
    @ObservationIgnored private let pool: ConnectionPool
    /// Set for a local terminal, which has no host and no connection.
    @ObservationIgnored private let localShell: LocalShell?
    @ObservationIgnored private var session: TerminalSession?
    @ObservationIgnored private var pump: TerminalOutputPump?
    @ObservationIgnored private var input: AsyncStream<Input>.Continuation?
    @ObservationIgnored private var inputTask: Task<Void, Never>?
    @ObservationIgnored private var resizeTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    /// Stops the shell being opened. The core closes whatever arrives after that.
    @ObservationIgnored private var openCancel: CancelHandle?
    /// What the view last reported. SwiftTerm does not expose it, and it starts at 80x25.
    @ObservationIgnored private var size: (cols: Int, rows: Int) = (80, 25)
    #if DEBUG
        /// Lets a test see what reached the terminal view. Not in a Release build.
        @ObservationIgnored var outputTap: (([UInt8]) -> Void)?
        /// Goes to the first shell, for a scripted run, so that nothing has to be typed.
        @ObservationIgnored var firstCommand: String?
    #endif

    /// The host ID a local terminal reports. No vault item has it.
    static let localHostId = "local"

    init(hostId: String, hostLabel: String, pool: ConnectionPool, screen: TerminalScreen) {
        self.hostId = hostId
        self.hostLabel = hostLabel
        self.pool = pool
        self.screen = screen
        localShell = nil
    }

    init(local shell: LocalShell, label: String, pool: ConnectionPool, screen: TerminalScreen) {
        hostId = Self.localHostId
        hostLabel = label
        self.pool = pool
        self.screen = screen
        localShell = shell
    }

    var isLocal: Bool { localShell != nil }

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
        if let localShell {
            return startLocal(localShell, generation: current)
        }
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

    private func startLocal(_ shell: LocalShell, generation current: Int) {
        let failure = shell.start(
            cols: size.cols, rows: size.rows,
            output: { [weak self] bytes in
                guard let self, current == self.generation else { return }
                self.screen.show(bytes: bytes)
                #if DEBUG
                    self.outputTap?(bytes)
                #endif
            },
            exited: { [weak self] status in
                guard let self, current == self.generation else { return }
                self.phase = .ended(exitStatus: status.map { UInt32(clamping: $0) })
            }
        )
        phase = failure.map(Phase.failed) ?? .running
        if phase == .running, let pending = startupInput {
            startupInput = nil
            shell.write(pending)
        }
    }

    private func openShell(on ssh: SshConnection, generation current: Int) async {
        let opened = size
        let feedTarget = screen
        let pump = TerminalOutputPump(
            feed: { [weak self] bytes in
                feedTarget.show(bytes: bytes)
                #if DEBUG
                    self?.outputTap?(bytes)
                #else
                    _ = self
                #endif
            },
            closed: { [weak self] status in self?.shellClosed(status, generation: current) }
        )
        let cancel = CancelHandle()
        openCancel = cancel
        defer { if openCancel === cancel { openCancel = nil } }
        connection?.noteOpening("a shell")
        do {
            let session = try await ssh.openTerminal(
                cols: UInt32(opened.cols), rows: UInt32(opened.rows), term: "xterm-256color",
                delegate: pump, cancel: cancel
            )
            guard current == generation else {
                pump.stop()
                return
            }
            self.pump = pump
            self.session = session
            startInputLoop(session)
            phase = .running
            connection?.noteOpened("The shell")
            // The window may have been resized while the shell was opening.
            if size != opened {
                input?.yield(.resize(cols: UInt32(size.cols), rows: UInt32(size.rows)))
            }
        } catch {
            pump.stop()
            guard current == generation else { return }
            phase = error.isUserChoice ? .ended(exitStatus: nil) : .failed(error.displayMessage)
            if !error.isUserChoice { connection?.noteFailed(error.displayMessage) }
        }
    }

    /// Keystrokes and resizes go through one queue, so that they stay in order however
    /// long a write takes.
    private func startInputLoop(_ session: TerminalSession) {
        input?.finish()
        inputTask?.cancel()
        let (stream, continuation) = AsyncStream<Input>.makeStream()
        input = continuation
        if let pending = startupInput {
            startupInput = nil
            continuation.yield(.bytes(pending))
        }
        #if DEBUG
            if let firstCommand {
                self.firstCommand = nil
                continuation.yield(.bytes(Array(firstCommand.utf8)))
            }
        #endif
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

    /// Stops opening, at whatever stage that has reached. The call that is waiting then
    /// fails with `Cancelled`, and that is what moves the phase on.
    func cancelConnecting() {
        guard phase == .connecting else { return }
        if let openCancel {
            openCancel.cancel()
        } else if connection?.state == .connecting {
            connection?.cancel()
        } else {
            generation += 1
            phase = .ended(exitStatus: nil)
        }
    }

    func reconnect() {
        guard !isLive else { return }
        feedLocal(isLocal ? "\r\n\u{1B}[2m--- new shell ---\u{1B}[0m\r\n" : "\r\n\u{1B}[2m--- reconnecting ---\u{1B}[0m\r\n")
        Task { await start() }
    }

    /// Ends this tab's shell. The connection stays while another tab uses it.
    func disconnect() {
        if let localShell {
            generation += 1
            localShell.terminate()
            phase = .ended(exitStatus: nil)
            return
        }
        generation += 1
        openCancel?.cancel()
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
        guard localShell == nil else { return }
        pool.release(hostId: hostId, holder: id)
        connection = nil
    }

    private func feedLocal(_ text: String) {
        screen.show(text: text)
    }

    // MARK: From the terminal view

    func send(_ bytes: [UInt8]) {
        if let localShell {
            if phase == .running { localShell.write(bytes) }
            return
        }
        input?.yield(.bytes(bytes))
    }

    /// A live resize reports every step. Only where it stops matters to the server.
    func sizeChanged(cols: Int, rows: Int) {
        size = (cols, rows)
        if let localShell {
            if phase == .running { localShell.resize(cols: cols, rows: rows) }
            return
        }
        resizeTask?.cancel()
        resizeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(40))
            guard !Task.isCancelled else { return }
            self?.input?.yield(.resize(cols: UInt32(cols), rows: UInt32(rows)))
        }
    }

    func titleChanged(_ title: String) {
        remoteTitle = title
    }
}
