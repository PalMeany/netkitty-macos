import Foundation

/// Opens a terminal that is not a shell on an SSH connection: Telnet, or a serial port. The
/// core drives each like an SSH shell, through a `TerminalSession`.
typealias StreamOpener = @MainActor (
    _ cols: UInt32, _ rows: UInt32, _ term: String, _ delegate: TerminalDelegate, _ cancel: CancelHandle
) async throws -> TerminalSession

/// A Telnet or serial terminal, as a tab opens it.
struct StreamTarget {
    enum Kind: String, Sendable {
        case telnet, serial
    }

    let kind: Kind
    /// Where it goes, for the first line of the connection log: `host:port` or the device.
    let logTarget: String
    /// Who it is to, for the Logs section.
    let history: ConnectionHistory.Target
    let open: StreamOpener
}

/// What a terminal tab runs, worked out from its host id each time it starts, so that a
/// host switched to another protocol uses it from the next connect on.
enum SessionRoute {
    case local
    /// A shell on the shared SSH connection.
    case ssh
    /// SSH starts `mosh-server`, then `mosh-client` runs here.
    case mosh
    case stream(StreamTarget)
    /// Nothing can open it, and this says why.
    case unavailable(String)
}

/// A quick connect that does not go over SSH.
enum QuickStream {
    case telnet(TelnetConnection, label: String, command: String)
    case serial(SerialSettings, label: String)

    var label: String {
        switch self {
        case .telnet(_, let label, _): label
        case .serial(_, let label): label
        }
    }
}

extension ConnectionPool {
    /// Makes an id for a Telnet quick connect. It lasts as long as the app runs.
    func registerTelnet(_ details: TelnetConnection, label: String, command: String) -> String {
        let id = Self.directPrefix + UUID().uuidString
        quickStreams[id] = .telnet(details, label: label, command: command)
        return id
    }

    /// Makes an id for a serial port opened from the Serial sheet without saving it.
    func registerSerial(_ settings: SerialSettings, label: String) -> String {
        let id = Self.directPrefix + UUID().uuidString
        quickStreams[id] = .serial(settings, label: label)
        return id
    }

    /// A quick connect that signs in over SSH, then runs Mosh.
    func registerMosh(_ details: DirectConnection, label: String, command: String) -> String {
        let id = registerDirect(details, label: label, command: command)
        quickMosh.insert(id)
        return id
    }

    func route(for hostId: String) -> SessionRoute {
        if hostId == TerminalSessionModel.localHostId { return .local }
        if let quick = quickStreams[hostId] { return quickRoute(quick) }
        if quickMosh.contains(hostId) { return .mosh }
        if hostId.hasPrefix(Self.directPrefix) { return .ssh }
        if let serial = vault?.serialHost(hostId) { return serialRoute(serial) }
        guard let host = vault?.host(hostId) else { return .ssh }
        switch host.hostProtocol {
        case .ssh: return .ssh
        case .mosh: return .mosh
        case .telnet: return telnetRoute(host)
        case .other(let name):
            return .unavailable("This host connects with \(name), which this version of NetKitty does not know. Update NetKitty to connect.")
        }
    }

    private func telnetRoute(_ host: HostRecord) -> SessionRoute {
        guard let core else { return .unavailable("The vault is not available.") }
        let hostId = host.itemId
        let target = "\(host.address):\(host.effectiveTelnetPort)"
        return .stream(
            StreamTarget(
                kind: .telnet, logTarget: target,
                history: ConnectionHistory.Target(
                    hostId: hostId, hostLabel: host.label, address: target, username: nil, protocolName: "telnet"),
                open: { cols, rows, term, delegate, cancel in
                    try await core.openTelnet(
                        hostId: hostId, cols: cols, rows: rows, term: term, delegate: delegate, cancel: cancel)
                }))
    }

    private func serialRoute(_ serial: SerialHostRecord) -> SessionRoute {
        guard let core else { return .unavailable("The vault is not available.") }
        let serialId = serial.itemId
        let target = "\(serial.path) at \(serial.lineSummary)"
        return .stream(
            StreamTarget(
                kind: .serial, logTarget: target,
                history: ConnectionHistory.Target(
                    hostId: serialId, hostLabel: serial.label, address: target, username: nil,
                    protocolName: "serial"),
                open: { _, _, _, delegate, _ in
                    try await core.openSerialHost(serialId: serialId, delegate: delegate)
                }))
    }

    private func quickRoute(_ quick: QuickStream) -> SessionRoute {
        guard let core else { return .unavailable("The vault is not available.") }
        switch quick {
        case .telnet(let details, let label, let command):
            let target = "\(details.host):\(details.port)"
            return .stream(
                StreamTarget(
                    kind: .telnet, logTarget: target,
                    history: ConnectionHistory.Target(
                        hostId: "", hostLabel: label, address: target, username: nil, quickConnect: command,
                        protocolName: "telnet"),
                    open: { cols, rows, term, delegate, cancel in
                        try await core.openTelnetDirect(
                            details: details, cols: cols, rows: rows, term: term, delegate: delegate, cancel: cancel)
                    }))
        case .serial(let settings, let label):
            let target = "\(settings.path) at \(settings.baudRate)"
            return .stream(
                StreamTarget(
                    kind: .serial, logTarget: target,
                    history: ConnectionHistory.Target(
                        hostId: "", hostLabel: label, address: target, username: nil, protocolName: "serial"),
                    open: { _, _, _, delegate, _ in
                        try await openSerialPort(settings: settings, delegate: delegate)
                    }))
        }
    }
}
