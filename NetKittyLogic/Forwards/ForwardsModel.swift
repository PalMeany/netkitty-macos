import Foundation
import Observation

/// What is running, per saved forward. This is local state: a forward's record syncs, and
/// whether it is running on this Mac does not.
@MainActor
@Observable
final class ForwardsModel {
    enum Status: Equatable {
        case stopped
        case connecting
        case running(port: UInt16)
        case failed(String)
    }

    private struct Running {
        let holder: UUID
        let hostId: String
        var handle: PortForwardHandle?
    }

    private(set) var statuses: [String: Status] = [:]
    @ObservationIgnored weak var pool: ConnectionPool?
    @ObservationIgnored private var running: [String: Running] = [:]
    @ObservationIgnored private var watchers: [String: Task<Void, Never>] = [:]

    func status(of id: String) -> Status {
        statuses[id] ?? .stopped
    }

    func connection(for record: PortForwardRecord) -> ManagedConnection? {
        pool?.connections[record.hostId]
    }

    func presenter(for record: PortForwardRecord) -> UUID? {
        running[record.itemId]?.holder
    }

    func start(_ record: PortForwardRecord) {
        let id = record.itemId
        guard running[id] == nil else { return }
        let holder = UUID()
        guard let connection = pool?.acquire(hostId: record.hostId, holder: holder) else {
            return
        }
        running[id] = Running(holder: holder, hostId: record.hostId)
        statuses[id] = .connecting
        connection.connect()
        Task {
            guard let ssh = await connection.waitForConnection() else {
                self.didFail(id, connection: connection)
                return
            }
            do {
                let handle = try await ssh.startSavedForward(forwardId: id)
                self.didStart(id, handle: handle, connection: connection)
            } catch {
                self.stopRunning(id)
                self.statuses[id] = .failed(error.displayMessage)
            }
        }
    }

    private func didFail(_ id: String, connection: ManagedConnection) {
        stopRunning(id)
        switch connection.state {
        case .failed(.message(let message)):
            statuses[id] = .failed(message)
        case .failed(.hostKeyChanged(let host, _, _, _)):
            statuses[id] = .failed(
                "The host key for \(host) changed. Open a terminal to this host to review it."
            )
        default:
            statuses[id] = .stopped
        }
    }

    private func didStart(
        _ id: String, handle: PortForwardHandle, connection: ManagedConnection
    ) {
        guard running[id] != nil else {
            // Stopped while it was starting.
            Task { try? await handle.stop() }
            return
        }
        running[id]?.handle = handle
        statuses[id] = .running(port: handle.port())
        watchers[id] = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                if connection.state != .connected {
                    self?.didLose(id)
                    return
                }
            }
        }
    }

    private func didLose(_ id: String) {
        stopRunning(id)
        statuses[id] = .failed("The connection dropped.")
    }

    func stop(_ id: String) {
        let handle = running[id]?.handle
        stopRunning(id)
        statuses[id] = .stopped
        if let handle {
            Task { try? await handle.stop() }
        }
    }

    func stopAll() {
        for id in Array(running.keys) {
            stop(id)
        }
    }

    /// Cancels an attempt that has not reached the running state.
    func cancel(_ record: PortForwardRecord) {
        connection(for: record)?.cancel()
    }

    private func stopRunning(_ id: String) {
        watchers[id]?.cancel()
        watchers[id] = nil
        if let entry = running.removeValue(forKey: id) {
            pool?.release(hostId: entry.hostId, holder: entry.holder)
        }
    }
}
