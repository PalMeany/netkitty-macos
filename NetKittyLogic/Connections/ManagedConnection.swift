import Foundation
import Observation

/// What a connection needs the user to answer.
enum ConnectionPrompt: Identifiable {
    case newHostKey(PresentedHostKey)
    case auth(AuthPromptRequest)

    var id: String {
        switch self {
        case .newHostKey(let key): "key-\(key.jumpIndex.map(String.init) ?? "dest")-\(key.fingerprintSha256)"
        case .auth(let request):
            "auth-\(request.jumpIndex.map(String.init) ?? "dest")-\(request.name)-\(request.instructions)-\(request.fields.count)"
        }
    }
}

enum ConnectionProblem: Equatable {
    /// There is no "connect anyway": the user reviews both fingerprints.
    case hostKeyChanged(host: String, port: UInt16, trusted: [String], presented: PresentedHostKey)
    case message(String)
}

/// One SSH connection to a saved host, shared by every terminal tab, file browser and port
/// forward on that host, so that a second tab does not sign in again.
@MainActor
@Observable
final class ManagedConnection: Identifiable {
    enum State: Equatable {
        case idle
        case connecting
        case connected
        case failed(ConnectionProblem)
        /// It was up, and it dropped.
        case lost
    }

    let hostId: String
    private(set) var state: State = .idle
    private(set) var prompt: ConnectionPrompt?
    /// Who shows `prompt`, so that two windows on one host do not both raise a sheet.
    private(set) var presenter: UUID?
    private(set) var ssh: SshConnection?
    /// The steps of the current or last attempt, for the connection screen.
    private(set) var log = ConnectionLog()
    /// The jump hosts and proxy of the current or last attempt, worked out when it starts.
    private(set) var route = HostRoute.direct
    /// Where on the route the last attempt failed, when the error says.
    private(set) var failedAt: HostRoute.Point?
    /// Works the route out from the vault as it is now. Set by the pool.
    @ObservationIgnored var resolveRoute: (() -> HostRoute)?
    /// What prompts call the destination when the route has jump hosts. Set by the pool.
    @ObservationIgnored var destinationName = "Destination"
    /// How much of the core's own log is already in `log`.
    @ObservationIgnored private var coreLogSeen = 0
    /// `user@address:port`, for the log. Set by the pool from the vault.
    @ObservationIgnored var target: String?
    /// The Logs section's store, and who this connection is to, for its entries. Set by
    /// the pool. Each attempt is one entry.
    @ObservationIgnored var history: ConnectionHistory?
    @ObservationIgnored var historyTarget: ConnectionHistory.Target?
    @ObservationIgnored private var historyEntry: UUID?

    @ObservationIgnored private let core: NetKittyCore
    @ObservationIgnored private var holders: Set<UUID> = []
    /// Cancels the attempt in progress. The core closes the socket and interrupts anything
    /// waiting on the user, so even a server that has gone silent can't hold this up.
    @ObservationIgnored private var cancelHandle: CancelHandle?
    @ObservationIgnored private var hostKeyReply: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var authReply: CheckedContinuation<AuthPromptResponse, Never>?
    @ObservationIgnored private var waiters: [CheckedContinuation<SshConnection?, Never>] = []
    @ObservationIgnored private var watcher: Task<Void, Never>?
    /// Set for a quick connect: the details to connect with, as there is no saved host.
    @ObservationIgnored var direct: DirectConnection?

    init(hostId: String, core: NetKittyCore) {
        self.hostId = hostId
        self.core = core
    }

    var isIdleForReconnect: Bool {
        switch state {
        case .idle, .failed, .lost: true
        case .connecting, .connected: false
        }
    }

    // MARK: Holders

    func retain(_ holder: UUID) {
        holders.insert(holder)
        if presenter == nil { presenter = holder }
    }

    /// Returns true when nobody is left, and the pool can drop this connection.
    func release(_ holder: UUID) -> Bool {
        holders.remove(holder)
        if presenter == holder { presenter = holders.first }
        guard holders.isEmpty else { return false }
        cancel()
        close()
        return true
    }

    // MARK: Connecting

    /// Starts connecting if needed. Everyone waiting shares the one attempt.
    func connect() {
        guard isIdleForReconnect else { return }
        let cancel = CancelHandle()
        cancelHandle = cancel
        state = .connecting
        route = resolveRoute?() ?? .direct
        failedAt = nil
        coreLogSeen = 0
        log.begin(target: target)
        historyEntry = historyTarget.flatMap { history?.begin($0) }
        let bridge = ConnectionBridge(owner: self)
        Task { [core, hostId, direct] in
            do {
                let ssh: SshConnection
                if let direct {
                    ssh = try await core.connectDirect(
                        details: direct, verifier: bridge, prompter: bridge, cancel: cancel)
                } else {
                    ssh = try await core.connectHost(
                        hostId: hostId, verifier: bridge, prompter: bridge, cancel: cancel
                    )
                }
                self.finish(connected: ssh)
            } catch {
                self.finish(failed: error)
            }
        }
    }

    /// Stops the attempt. `connectHost` then returns `CoreError.Cancelled`, and that is
    /// what moves the state on. It does nothing once the connection is up.
    func cancel() {
        guard state == .connecting else { return }
        cancelHandle?.cancel()
        answerOpenPrompts()
    }

    private func finish(connected ssh: SshConnection) {
        cancelHandle = nil
        // Everyone may have left while this was finishing.
        guard !holders.isEmpty else {
            state = .idle
            if let historyEntry { history?.cancelled(historyEntry) }
            resolveWaiters(nil)
            Task { try? await ssh.close() }
            return
        }
        self.ssh = ssh
        state = .connected
        log.connected()
        if let historyEntry { history?.connected(historyEntry) }
        noteCoreLog()
        resolveWaiters(ssh)
        watch(ssh)
    }

    private func finish(failed error: Error) {
        cancelHandle = nil
        answerOpenPrompts()
        failedAt = HostRoute.point(of: error)
        switch error {
        case CoreError.HostKeyChanged(let host, let port, let trusted, let presented):
            state = .failed(
                .hostKeyChanged(host: host, port: port, trusted: trusted, presented: presented)
            )
            log.fail("The host key has changed since it was trusted")
            if let historyEntry { history?.failed(historyEntry, reason: "The host key has changed") }
        case _ where error.isUserChoice:
            state = .idle
            log.cancelled()
            if let historyEntry { history?.cancelled(historyEntry) }
        default:
            state = .failed(.message(error.displayMessage))
            log.fail(error.displayMessage)
            if let historyEntry { history?.failed(historyEntry, reason: error.displayMessage) }
        }
        resolveWaiters(nil)
    }

    /// Waits for the current attempt. `nil` means it did not end in a connection, and
    /// `state` says why.
    func waitForConnection() async -> SshConnection? {
        switch state {
        case .connected: return ssh
        case .connecting:
            return await withCheckedContinuation { waiters.append($0) }
        default: return nil
        }
    }

    private func resolveWaiters(_ value: SshConnection?) {
        let pending = waiters
        waiters = []
        pending.forEach { $0.resume(returning: value) }
    }

    /// Nothing else reports a dropped connection when only SFTP or a forward is using it.
    private func watch(_ ssh: SshConnection) {
        watcher?.cancel()
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                if ssh.isClosed() {
                    self?.markLost()
                    return
                }
            }
        }
    }

    private func markLost() {
        guard state == .connected else { return }
        ssh = nil
        state = .lost
        if let historyEntry { history?.ended(historyEntry, dropped: true) }
    }

    /// Ends the connection and everything on it.
    func close() {
        watcher?.cancel()
        watcher = nil
        let ssh = self.ssh
        self.ssh = nil
        if state == .connected {
            state = .idle
            if let historyEntry { history?.ended(historyEntry, dropped: false) }
        }
        if let ssh {
            Task { try? await ssh.close() }
        }
    }

    // MARK: Log

    /// Hands this attempt's Logs entry to a Mosh session, which outlives the SSH connection
    /// that started it: closing the connection then leaves the entry open, and the session
    /// ends it.
    func takeHistoryEntry() -> UUID? {
        defer { historyEntry = nil }
        return historyEntry
    }

    /// A tab opening its channel on the connection: a shell or SFTP.
    func noteOpening(_ what: String) { log.opening(what) }
    func noteOpened(_ what: String) {
        log.opened(what)
        if let historyEntry { history?.opened(historyEntry, what == "SFTP" ? .sftp : .shell) }
        // Opening a shell sends the environment and asks for the agent, so the core may
        // have more to say now.
        noteCoreLog()
    }

    /// Copies what the core logged since the last look: each hop, the proxy, and what the
    /// host refused, which the Logs section keeps too.
    func noteCoreLog() {
        guard let ssh else { return }
        noteCoreLog(ssh.connectionLog())
    }

    func noteCoreLog(_ entries: [ConnectionLogEntry]) {
        guard entries.count > coreLogSeen else { return }
        for entry in entries[coreLogSeen...] {
            log.core(entry)
            if entry.level == .warning, let historyEntry { history?.warned(historyEntry, entry.message) }
        }
        coreLogSeen = entries.count
    }

    /// Who asks a question: nil for the destination of a direct route, which needs no
    /// name, and otherwise the hop or the destination by name.
    func askerName(jumpIndex: UInt32?) -> String? {
        guard jumpIndex != nil || !route.hops.isEmpty else { return nil }
        return jumpIndex == nil ? "Destination · \(destinationName)" : route.name(forJumpIndex: jumpIndex, destination: destinationName)
    }
    func noteFailed(_ message: String) { log.fail(message) }

    // MARK: Prompts

    // The cancelled checks close a race. The bridge's cancellation handler answers an open
    // prompt, so a prompt raised after it ran would otherwise wait forever and leak.

    fileprivate func askHostKey(_ key: PresentedHostKey) async -> Bool {
        guard state == .connecting, !Task.isCancelled else { return false }
        log.newHostKey(fingerprint: key.fingerprintSha256, hop: askerName(jumpIndex: key.jumpIndex))
        return await withCheckedContinuation { continuation in
            hostKeyReply = continuation
            prompt = .newHostKey(key)
        }
    }

    fileprivate func askAuth(_ request: AuthPromptRequest) async -> AuthPromptResponse {
        guard state == .connecting, !Task.isCancelled else { return .cancelled }
        log.authPrompt(
            asking: request.kind == .password ? "a password" : "answers to its questions",
            hop: askerName(jumpIndex: request.jumpIndex))
        return await withCheckedContinuation { continuation in
            authReply = continuation
            prompt = .auth(request)
        }
    }

    func answerHostKey(trust: Bool) {
        if hostKeyReply != nil, state == .connecting { log.hostKeyAnswered(trusted: trust) }
        prompt = nil
        hostKeyReply?.resume(returning: trust)
        hostKeyReply = nil
    }

    func answerAuth(_ response: AuthPromptResponse) {
        prompt = nil
        authReply?.resume(returning: response)
        authReply = nil
    }

    fileprivate func answerOpenPrompts() {
        answerHostKey(trust: false)
        answerAuth(.cancelled)
    }

    /// Replaces the trusted key after the user reviewed both fingerprints.
    func replaceKeyAndReconnect(vault: VaultModel) throws {
        guard case .failed(.hostKeyChanged(_, _, _, let presented)) = state else { return }
        try vault.replaceKnownHost(presented)
        state = .idle
        connect()
    }
}

/// The async foreign traits for one attempt. They are called on a core thread. Cancelling
/// cancels the Swift task behind them, and a parked continuation doesn't notice that by
/// itself, so each one has a handler that answers it.
private final class ConnectionBridge: HostKeyVerifier, AuthPrompter, @unchecked Sendable {
    private weak var owner: ManagedConnection?

    @MainActor
    init(owner: ManagedConnection) {
        self.owner = owner
    }

    func confirmNewHost(key: PresentedHostKey) async -> Bool {
        guard let owner else { return false }
        return await withTaskCancellationHandler {
            await owner.askHostKey(key)
        } onCancel: {
            Task { @MainActor in owner.answerOpenPrompts() }
        }
    }

    func prompt(request: AuthPromptRequest) async -> AuthPromptResponse {
        guard let owner else { return .cancelled }
        return await withTaskCancellationHandler {
            await owner.askAuth(request)
        } onCancel: {
            Task { @MainActor in owner.answerOpenPrompts() }
        }
    }
}

/// Hands out shared connections.
@MainActor
@Observable
final class ConnectionPool {
    @ObservationIgnored var core: NetKittyCore?
    @ObservationIgnored weak var vault: VaultModel?
    /// Where connections record themselves for the Logs section.
    @ObservationIgnored var history: ConnectionHistory?
    private(set) var connections: [String: ManagedConnection] = [:]
    /// Quick connects: an id that stands in for a host, with what to connect to. They are
    /// never saved; they last as long as the app runs.
    @ObservationIgnored private var directs: [String: (details: DirectConnection, label: String, command: String?)] = [:]
    /// Quick connects that are not SSH: Telnet and serial ones, and which SSH ones run Mosh.
    /// See `SessionRoutes.swift`.
    @ObservationIgnored var quickStreams: [String: QuickStream] = [:]
    @ObservationIgnored var quickMosh: Set<String> = []

    static let directPrefix = "quick:"

    /// Makes an id for a connection to a host that is not in the vault.
    /// `command` is what the Logs keep to connect again with, when it says more than
    /// `user@host:port`, such as jump hosts.
    func registerDirect(_ details: DirectConnection, label: String, command: String? = nil) -> String {
        let id = Self.directPrefix + UUID().uuidString
        directs[id] = (details, label, command)
        return id
    }

    /// The label of a quick connect, or nil for any other id.
    func directLabel(_ hostId: String) -> String? { directs[hostId]?.label ?? quickStreams[hostId]?.label }

    func acquire(hostId: String, holder: UUID) -> ManagedConnection? {
        guard let core else { return nil }
        let connection = connections[hostId] ?? ManagedConnection(hostId: hostId, core: core)
        if let direct = directs[hostId] {
            connection.direct = direct.details
            let port = direct.details.port == 22 ? "" : ":\(direct.details.port)"
            connection.target = "\(direct.details.host)\(port)"
            connection.historyTarget = ConnectionHistory.Target(
                hostId: "", hostLabel: direct.label, address: connection.target ?? direct.details.host,
                username: direct.details.username,
                quickConnect: direct.command ?? QuickConnectTarget(
                    username: direct.details.username, host: direct.details.host, port: direct.details.port
                ).label,
                protocolName: quickMosh.contains(hostId) ? "mosh" : nil)
            connection.destinationName = direct.label
            let details = direct.details
            connection.resolveRoute = { [weak self] in
                guard let vault = self?.vault else { return .direct }
                return vault.route(jumpIds: details.jumpHostIds, destinationId: nil, proxy: details.proxy)
            }
        } else {
            let host = vault?.host(hostId)
            connection.target = host.map(Self.target)
            connection.historyTarget = host.map { host in
                ConnectionHistory.Target(
                    hostId: host.itemId, hostLabel: host.label, address: Self.target(host),
                    username: vault?.resolvedIdentity(for: host)?.username,
                    protocolName: host.hostProtocol == .mosh ? "mosh" : nil)
            }
            if let host { connection.destinationName = host.label }
            connection.resolveRoute = { [weak self] in
                guard let vault = self?.vault, let host = vault.host(hostId) else { return .direct }
                return vault.route(jumpIds: host.jumpHostIds, destinationId: hostId, proxy: host.proxy)
            }
        }
        connection.history = history
        connections[hostId] = connection
        connection.retain(holder)
        return connection
    }

    /// What the log calls the host.
    static func target(_ host: HostRecord) -> String {
        let port = host.port == 22 ? "" : ":\(host.port)"
        return "\(host.address)\(port)"
    }

    func release(hostId: String, holder: UUID) {
        guard let connection = connections[hostId] else { return }
        if connection.release(holder) {
            connections[hostId] = nil
        }
    }
}
