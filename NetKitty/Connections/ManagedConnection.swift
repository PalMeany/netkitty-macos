import Foundation
import Observation

/// What a connection needs the user to answer.
enum ConnectionPrompt: Identifiable {
    case newHostKey(PresentedHostKey)
    case auth(AuthPromptRequest)

    var id: String {
        switch self {
        case .newHostKey(let key): "key-\(key.fingerprintSha256)"
        case .auth(let request): "auth-\(request.name)-\(request.instructions)-\(request.fields.count)"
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

    @ObservationIgnored private let core: NetKittyCore
    @ObservationIgnored private var holders: Set<UUID> = []
    /// Cancels the attempt in progress. The core closes the socket and interrupts anything
    /// waiting on the user, so even a server that has gone silent can't hold this up.
    @ObservationIgnored private var cancelHandle: CancelHandle?
    @ObservationIgnored private var hostKeyReply: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var authReply: CheckedContinuation<AuthPromptResponse, Never>?
    @ObservationIgnored private var waiters: [CheckedContinuation<SshConnection?, Never>] = []
    @ObservationIgnored private var watcher: Task<Void, Never>?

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
        let bridge = ConnectionBridge(owner: self)
        Task { [core, hostId] in
            do {
                let ssh = try await core.connectHost(
                    hostId: hostId, verifier: bridge, prompter: bridge, cancel: cancel
                )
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
            resolveWaiters(nil)
            Task { try? await ssh.close() }
            return
        }
        self.ssh = ssh
        state = .connected
        resolveWaiters(ssh)
        watch(ssh)
    }

    private func finish(failed error: Error) {
        cancelHandle = nil
        answerOpenPrompts()
        switch error {
        case CoreError.HostKeyChanged(let host, let port, let trusted, let presented):
            state = .failed(
                .hostKeyChanged(host: host, port: port, trusted: trusted, presented: presented)
            )
        case _ where error.isUserChoice:
            state = .idle
        default:
            state = .failed(.message(error.displayMessage))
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
    }

    /// Ends the connection and everything on it.
    func close() {
        watcher?.cancel()
        watcher = nil
        let ssh = self.ssh
        self.ssh = nil
        if state == .connected { state = .idle }
        if let ssh {
            Task { try? await ssh.close() }
        }
    }

    // MARK: Prompts

    // The cancelled checks close a race. The bridge's cancellation handler answers an open
    // prompt, so a prompt raised after it ran would otherwise wait forever and leak.

    fileprivate func askHostKey(_ key: PresentedHostKey) async -> Bool {
        guard state == .connecting, !Task.isCancelled else { return false }
        return await withCheckedContinuation { continuation in
            hostKeyReply = continuation
            prompt = .newHostKey(key)
        }
    }

    fileprivate func askAuth(_ request: AuthPromptRequest) async -> AuthPromptResponse {
        guard state == .connecting, !Task.isCancelled else { return .cancelled }
        return await withCheckedContinuation { continuation in
            authReply = continuation
            prompt = .auth(request)
        }
    }

    func answerHostKey(trust: Bool) {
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
        guard let owner = await owner else { return false }
        return await withTaskCancellationHandler {
            await owner.askHostKey(key)
        } onCancel: {
            Task { @MainActor in owner.answerOpenPrompts() }
        }
    }

    func prompt(request: AuthPromptRequest) async -> AuthPromptResponse {
        guard let owner = await owner else { return .cancelled }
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
    private(set) var connections: [String: ManagedConnection] = [:]

    func acquire(hostId: String, holder: UUID) -> ManagedConnection? {
        guard let core else { return nil }
        let connection = connections[hostId] ?? ManagedConnection(hostId: hostId, core: core)
        connections[hostId] = connection
        connection.retain(holder)
        return connection
    }

    func release(hostId: String, holder: UUID) {
        guard let connection = connections[hostId] else { return }
        if connection.release(holder) {
            connections[hostId] = nil
        }
    }
}
