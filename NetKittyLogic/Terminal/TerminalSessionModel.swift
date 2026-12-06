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

/// A program on this Mac behind a pseudo-terminal, other than the login shell: Mosh's
/// `mosh-client`. The app runs it with SwiftTerm; tests use a fake.
@MainActor
protocol LocalProgram: AnyObject {
    /// Starts `program`. Returns why it could not, or nil. `environment` is the whole
    /// environment, and may hold a secret: never log it.
    func start(
        program: String, arguments: [String], environment: [String: String], cols: Int, rows: Int,
        output: @escaping ([UInt8]) -> Void, exited: @escaping (Int32?) -> Void
    ) -> String?
    func write(_ bytes: [UInt8])
    func resize(cols: Int, rows: Int)
    func terminate()
}

/// One terminal tab: a shell on a shared connection, a Telnet, Mosh or serial session, or a
/// local shell.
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

    /// What carries the session, as of its last start.
    enum Transport: Equatable {
        case ssh, mosh, telnet, serial, local
    }

    let id = UUID()
    let hostId: String
    let hostLabel: String
    private(set) var phase: Phase = .connecting

    /// Counting down to reopening a dropped session, or given up on it. See `autoReconnect`.
    private(set) var reconnectSchedule = ReconnectSchedule()
    /// Whole seconds until the next automatic try, while counting down.
    private(set) var reconnectSecondsLeft: Int?
    /// Why the last automatic try failed, for the bar under the terminal.
    private(set) var reconnectError: String?
    /// The bell rang while this tab was out of sight. Cleared when it is shown.
    private(set) var bellBadge = false

    /// `TERM` for the next shell. Settings sets it; an open shell keeps its own.
    @ObservationIgnored var term = TerminalSettings.defaultTerminalType
    /// Reopen the shell when the connection drops. Settings sets it.
    @ObservationIgnored var autoReconnect = false
    /// The host's character set, as saved; nil is UTF-8. Output is decoded from it and
    /// typed text encoded to it. The tab sets it from the host, and a change applies at
    /// once: every charset offered has one byte per character, so nothing is half done.
    @ObservationIgnored var charset: String? {
        didSet { if charset != oldValue { codec = TerminalTextCodec(charset: charset) } }
    }
    @ObservationIgnored private var codec: TerminalTextCodec?
    /// The clock the reconnect countdown reads. Tests replace it.
    @ObservationIgnored var now: () -> Date = Date.init
    @ObservationIgnored private var reconnectTicker: Task<Void, Never>?

    /// What carries the session, as of its last start.
    private(set) var transport: Transport = .ssh
    /// The steps of a Telnet or serial attempt, which has no shared connection to keep them.
    private(set) var streamLog = ConnectionLog()
    /// Runs `mosh-client` for a Mosh host. The app sets it; without it Mosh can't start.
    @ObservationIgnored var programRunner: LocalProgram?
    /// The route to use instead of the pool's. Tests set it.
    @ObservationIgnored var routeOverride: ((String) -> SessionRoute)?
    /// Where `mosh-client` is. Tests replace it.
    @ObservationIgnored var findMosh: () -> String? = { findMoshClient() }
    /// How to run `mosh-client` for what `mosh-server` said. Tests replace it.
    @ObservationIgnored var moshLaunch: (MoshBootstrap) throws -> MoshLaunch = { bootstrap in
        MoshLaunch(try moshClientLaunch(bootstrap: bootstrap, clientPath: nil, lang: nil))
    }
    /// The running `mosh-client`, once its SSH connection is closed.
    @ObservationIgnored private var runningProgram: LocalProgram?
    /// The Logs entry of a session that is not a shell on the shared connection: Telnet,
    /// serial, and Mosh once it no longer needs SSH.
    @ObservationIgnored private var historyEntry: UUID?

    #if DEBUG
        /// For the offscreen screen renderer only: a tab drawn in a given state.
        func setPhaseForRendering(_ phase: Phase) { self.phase = phase }

        /// For the offscreen screen renderer only: the countdown bar after a drop.
        func setReconnectForRendering(secondsLeft: Int, attempt: Int) {
            phase = .lost
            reconnectSchedule = ReconnectSchedule()
            reconnectSchedule.dropped(at: Date())
            for _ in 1..<attempt {
                _ = reconnectSchedule.beginNow()
                reconnectSchedule.attemptFailed(at: Date())
            }
            reconnectSecondsLeft = secondsLeft
        }
    #endif
    /// What the remote side set as its title. Comes from the server, and is untrusted.
    private(set) var remoteTitle = ""
    private(set) var connection: ManagedConnection?
    /// Typed into the shell once it is up, for a snippet run on this host. Used once.
    @ObservationIgnored var startupInput: [UInt8]?
    /// Writes what the server sends to a file while set: Start Recording Output, or the
    /// host's session log setting. Only output, never what is typed.
    private(set) var recorder: SessionRecorder?
    /// The log file being written, once it exists.
    private(set) var recordingFile: URL?
    /// Why the log could not be written.
    private(set) var recordingError: String?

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
        transport = .local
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
        switch routeOverride?(hostId) ?? pool.route(for: hostId) {
        case .local, .ssh:
            transport = .ssh
        case .mosh:
            transport = .mosh
            return await startMosh(generation: current)
        case .stream(let target):
            transport = target.kind == .telnet ? .telnet : .serial
            return await openStream(target, generation: current)
        case .unavailable(let message):
            phase = .failed(message)
            return
        }
        guard let ssh = await connectSsh(generation: current) else { return }
        await openShell(on: ssh, generation: current)
    }

    /// The shared SSH connection, once it is up. Nil when it did not come up, with the
    /// phase saying why, or when a newer start took over.
    private func connectSsh(generation current: Int) async -> SshConnection? {
        phase = .connecting
        if connection == nil {
            connection = pool.acquire(hostId: hostId, holder: id)
        }
        guard let connection else {
            phase = .failed("The vault is not available.")
            return nil
        }
        connection.connect()
        guard let ssh = await connection.waitForConnection() else {
            guard current == generation else { return nil }
            switch connection.state {
            case .failed(.message(let message)):
                phase = .failed(message)
            case .failed(.hostKeyChanged):
                // The view shows the blocking review for this state.
                phase = .connecting
            default:
                phase = .ended(exitStatus: nil)
            }
            return nil
        }
        guard current == generation else { return nil }
        return ssh
    }

    // MARK: Telnet and serial

    /// Opens a Telnet or serial terminal. It has no shared connection: the tab keeps its
    /// own log, and its own Logs entry.
    private func openStream(_ target: StreamTarget, generation current: Int) async {
        phase = .connecting
        charset = pool.vault?.host(hostId)?.charset ?? pool.vault?.serialHost(hostId)?.charset
        streamLog.begin(target: target.logTarget)
        streamLog.opening(target.kind == .telnet ? "a Telnet session" : "the serial port")
        endOwnHistory(dropped: false)
        historyEntry = pool.history?.begin(target.history)
        let opened = size
        let pump = makePump(generation: current)
        let cancel = CancelHandle()
        openCancel = cancel
        defer { if openCancel === cancel { openCancel = nil } }
        do {
            let session = try await target.open(UInt32(opened.cols), UInt32(opened.rows), term, pump, cancel)
            guard current == generation else {
                pump.stop()
                Task { try? await session.close() }
                return
            }
            self.pump = pump
            self.session = session
            startInputLoop(session)
            phase = .running
            streamLog.opened(target.kind == .telnet ? "The Telnet session" : "The serial port")
            if let historyEntry {
                pool.history?.connected(historyEntry)
                pool.history?.opened(historyEntry, .shell)
            }
            if size != opened {
                input?.yield(.resize(cols: UInt32(size.cols), rows: UInt32(size.rows)))
            }
        } catch {
            pump.stop()
            guard current == generation else { return }
            if error.isUserChoice {
                phase = .ended(exitStatus: nil)
                streamLog.cancelled()
                if let historyEntry { pool.history?.cancelled(historyEntry) }
            } else {
                phase = .failed(error.displayMessage)
                streamLog.fail(error.displayMessage)
                if let historyEntry { pool.history?.failed(historyEntry, reason: error.displayMessage) }
            }
            historyEntry = nil
        }
    }

    /// Ends this session's own Logs entry, if it has one that is still open.
    private func endOwnHistory(dropped: Bool) {
        guard let entry = historyEntry else { return }
        historyEntry = nil
        pool.history?.ended(entry, dropped: dropped)
    }

    // MARK: Mosh

    /// Signs in over SSH, starts `mosh-server` there, then runs `mosh-client` here and
    /// closes the SSH connection, which Mosh no longer needs. The session key goes from the
    /// core straight into the client's environment: nothing shows or logs it.
    private func startMosh(generation current: Int) async {
        guard let runner = programRunner else {
            phase = .failed("Mosh can’t run here.")
            return
        }
        guard findMosh() != nil else {
            phase = .failed(MoshClientStatus.missingError)
            return
        }
        guard let ssh = await connectSsh(generation: current) else { return }
        let cancel = CancelHandle()
        openCancel = cancel
        defer { if openCancel === cancel { openCancel = nil } }
        connection?.noteOpening("Mosh")
        do {
            let bootstrap = try await ssh.startMosh(options: MoshStartOptions(), cancel: cancel)
            guard current == generation else { return }
            let launch = try moshLaunch(bootstrap)
            connection?.noteCoreLog()
            let failure = runner.start(
                program: launch.program, arguments: launch.arguments,
                environment: launch.processEnvironment(base: ProcessInfo.processInfo.environment, term: term),
                cols: size.cols, rows: size.rows,
                output: { [weak self] bytes in
                    guard let self, current == self.generation else { return }
                    self.deliver(bytes)
                },
                exited: { [weak self] status in
                    guard let self, current == self.generation else { return }
                    self.moshExited(status)
                })
            if let failure {
                phase = .failed(failure)
                connection?.noteFailed(failure)
                return
            }
            runningProgram = runner
            phase = .running
            connection?.noteOpened("Mosh")
            endOwnHistory(dropped: false)
            historyEntry = connection?.takeHistoryEntry()
            // mosh-client talks to the server on its own now.
            pool.release(hostId: hostId, holder: id)
            connection = nil
            if let pending = startupInput {
                startupInput = nil
                runner.write(pending)
            }
        } catch {
            guard current == generation else { return }
            phase = error.isUserChoice ? .ended(exitStatus: nil) : .failed(error.displayMessage)
            if !error.isUserChoice { connection?.noteFailed(error.displayMessage) }
        }
    }

    /// `mosh-client` ended. It rides out network changes by itself, so it ends on its own
    /// only when the session is over (status 0) or the server is gone.
    private func moshExited(_ status: Int32?) {
        runningProgram = nil
        phase = status == 0 ? .ended(exitStatus: 0) : .lost
        endOwnHistory(dropped: phase == .lost)
        if phase == .lost { connectionDropped() }
    }

    /// What a local program printed: to the screen, the recording, and a test's tap.
    private func deliver(_ bytes: [UInt8]) {
        screen.show(bytes: bytes)
        recorder?.append(bytes)
        #if DEBUG
            outputTap?(bytes)
        #endif
    }

    private func startLocal(_ shell: LocalShell, generation current: Int) {
        let failure = shell.start(
            cols: size.cols, rows: size.rows,
            output: { [weak self] bytes in
                guard let self, current == self.generation else { return }
                self.deliver(bytes)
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
        // The host's charset as saved now, so that the first output already decodes.
        charset = pool.vault?.host(hostId)?.charset
        let opened = size
        let pump = makePump(generation: current)
        let cancel = CancelHandle()
        openCancel = cancel
        defer { if openCancel === cancel { openCancel = nil } }
        connection?.noteOpening("a shell")
        do {
            let session = try await ssh.openTerminal(
                cols: UInt32(opened.cols), rows: UInt32(opened.rows), term: term,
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

    /// Where a core terminal's output goes: decoded from the host's charset, to the screen
    /// and any recording.
    private func makePump(generation current: Int) -> TerminalOutputPump {
        let feedTarget = screen
        return TerminalOutputPump(
            feed: { [weak self] raw in
                let bytes = self?.codec?.decode(raw) ?? raw
                feedTarget.show(bytes: bytes)
                self?.recorder?.append(bytes)
                #if DEBUG
                    self?.outputTap?(bytes)
                #endif
            },
            closed: { [weak self] status in self?.shellClosed(status, generation: current) }
        )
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
            continuation.yield(.bytes(encoded(pending)))
        }
        #if DEBUG
            if let firstCommand {
                self.firstCommand = nil
                continuation.yield(.bytes(encoded(Array(firstCommand.utf8))))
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
        endOwnHistory(dropped: phase == .lost)
        if phase == .lost { connectionDropped() }
    }

    /// Stops opening, at whatever stage that has reached. The call that is waiting then
    /// fails with `Cancelled`, and that is what moves the phase on.
    func cancelConnecting() {
        guard phase == .connecting else { return }
        stopAutoReconnect()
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
        stopAutoReconnect()
        feedLocal(isLocal ? "\r\n\u{1B}[2m--- new shell ---\u{1B}[0m\r\n" : "\r\n\u{1B}[2m--- reconnecting ---\u{1B}[0m\r\n")
        Task { await start() }
    }

    /// Ends this tab's shell. The connection stays while another tab uses it.
    func disconnect() {
        stopAutoReconnect()
        if let localShell {
            generation += 1
            localShell.terminate()
            phase = .ended(exitStatus: nil)
            return
        }
        generation += 1
        openCancel?.cancel()
        runningProgram?.terminate()
        runningProgram = nil
        endOwnHistory(dropped: false)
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
        stopRecording()
        guard localShell == nil else { return }
        pool.release(hostId: hostId, holder: id)
        connection = nil
    }

    private func feedLocal(_ text: String) {
        screen.show(text: text)
    }

    // MARK: Reconnecting on its own

    /// The connection went away without the user ending it. Only a remote shell drops:
    /// a local one that ends has exited.
    func connectionDropped() {
        guard autoReconnect, !isLocal, phase == .lost else { return }
        reconnectError = nil
        reconnectSchedule.dropped(at: now())
        tickReconnect()
    }

    /// Reconnect Now in the bar: the next try starts at once.
    func reconnectNow() {
        guard reconnectSchedule.beginNow() else { return reconnect() }
        attemptReconnect()
    }

    /// Cancel in the bar: the tab stays as it is, with Reconnect.
    func cancelAutoReconnect() {
        stopAutoReconnect()
    }

    private func stopAutoReconnect() {
        reconnectTicker?.cancel()
        reconnectTicker = nil
        reconnectSchedule.cancel()
        reconnectSecondsLeft = nil
        reconnectError = nil
    }

    /// Moves the countdown on, and starts the try when its time comes. Returns whether
    /// to keep ticking.
    @discardableResult
    func tickReconnect() -> Bool {
        let time = now()
        if reconnectSchedule.beginIfDue(at: time) {
            reconnectSecondsLeft = nil
            attemptReconnect()
            return false
        }
        reconnectSecondsLeft = reconnectSchedule.secondsLeft(at: time)
        guard reconnectSecondsLeft != nil else { return false }
        if reconnectTicker == nil {
            reconnectTicker = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(250))
                    guard !Task.isCancelled, let keepGoing = self?.tickReconnectFromTimer(), keepGoing
                    else { return }
                }
            }
        }
        return true
    }

    private func tickReconnectFromTimer() -> Bool {
        let keepGoing = tickReconnect()
        if !keepGoing { reconnectTicker = nil }
        return keepGoing
    }

    private func attemptReconnect() {
        reconnectTicker?.cancel()
        reconnectTicker = nil
        reconnectSecondsLeft = nil
        feedLocal("\r\n\u{1B}[2m--- reconnecting ---\u{1B}[0m\r\n")
        Task {
            await start()
            finishAutoAttempt()
        }
    }

    /// After an automatic try: done, or on to the next one. A failed try keeps the terminal
    /// on screen with the countdown, rather than the connection screen, until the last.
    func finishAutoAttempt() {
        guard case .trying = reconnectSchedule.state else { return }
        switch phase {
        case .running:
            reconnectSchedule.succeeded(at: now())
            reconnectError = nil
        case .connecting:
            // A changed host key waits for the user, and that is not something to retry.
            stopAutoReconnect()
        case .failed(let message):
            reconnectError = message
            retryLater()
        case .ended, .lost:
            retryLater()
        }
    }

    private func retryLater() {
        reconnectSchedule.attemptFailed(at: now())
        if reconnectSchedule.isActive {
            phase = .lost
            tickReconnect()
        } else if case .ended = phase {
            // Given up. A failure keeps the connection screen, which shows the log.
            phase = .lost
        }
    }

    // MARK: Recording output

    var isRecording: Bool { recorder != nil }

    /// Starts writing output to a new file. Output from before this is not in it.
    func startRecording(_ recorder: SessionRecorder) {
        stopRecording()
        recordingError = nil
        recordingFile = nil
        let id = ObjectIdentifier(recorder)
        recorder.onOpened = { [weak self] url in
            guard let self, let current = self.recorder, ObjectIdentifier(current) == id else { return }
            self.recordingFile = url
        }
        recorder.onFailed = { [weak self] message in
            guard let self, let current = self.recorder, ObjectIdentifier(current) == id else { return }
            self.recordingError = message
            self.recorder = nil
        }
        self.recorder = recorder
    }

    func stopRecording() {
        recorder?.stop()
        recorder = nil
    }

    // MARK: Bell

    /// The bell rang. Out of sight, the tab is marked until it is shown. Returns whether to
    /// play the sound or the flash.
    func bellRang(_ mode: BellMode, shown: Bool) -> Bool {
        guard mode != .none else { return false }
        if !shown { bellBadge = true }
        return true
    }

    func bellSeen() {
        if bellBadge { bellBadge = false }
    }

    // MARK: From the terminal view

    func send(_ bytes: [UInt8]) {
        if let localShell {
            if phase == .running { localShell.write(bytes) }
            return
        }
        if let runningProgram {
            // Mosh is UTF-8 only.
            if phase == .running { runningProgram.write(bytes) }
            return
        }
        input?.yield(.bytes(encoded(bytes)))
    }

    /// Typed UTF-8 in the host's charset.
    private func encoded(_ bytes: [UInt8]) -> [UInt8] {
        guard codec != nil else { return bytes }
        return codec!.encode(bytes)
    }

    /// A live resize reports every step. Only where it stops matters to the server.
    func sizeChanged(cols: Int, rows: Int) {
        size = (cols, rows)
        if let localShell {
            if phase == .running { localShell.resize(cols: cols, rows: rows) }
            return
        }
        if let runningProgram {
            if phase == .running { runningProgram.resize(cols: cols, rows: rows) }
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
