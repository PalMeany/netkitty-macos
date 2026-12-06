import Foundation

/// How the app reaches a saved host. The core stores `ssh` (or nothing), `telnet` or `mosh`;
/// any other value came from a newer version and is kept as it is.
enum HostProtocol: Hashable, Sendable {
    case ssh
    case telnet
    case mosh
    case other(String)

    /// What the picker offers.
    static let choices: [HostProtocol] = [.ssh, .telnet, .mosh]

    init(stored: String?) {
        switch stored {
        case nil, "", "ssh": self = .ssh
        case "telnet": self = .telnet
        case "mosh": self = .mosh
        case let value?: self = .other(value)
        }
    }

    /// What goes into `HostRecord.protocol`: nothing for SSH, the default.
    var stored: String? {
        switch self {
        case .ssh: nil
        case .telnet: "telnet"
        case .mosh: "mosh"
        case .other(let value): value
        }
    }

    var title: String {
        switch self {
        case .ssh: "SSH"
        case .telnet: "Telnet"
        case .mosh: "Mosh"
        case .other(let value): "\(value) (not known here)"
        }
    }

    /// The card's subtitle and the Logs column: lower case, as Termius writes "ssh".
    var short: String {
        switch self {
        case .ssh: "ssh"
        case .telnet: "telnet"
        case .mosh: "mosh"
        case .other(let value): value
        }
    }

    /// Telnet signs in at the server's own prompt, so the vault's credentials are not used.
    var usesCredentials: Bool { self != .telnet }

    /// SFTP and port forwards need SSH, which a Mosh host has too.
    var hasSsh: Bool { self == .ssh || self == .mosh }
}

extension HostRecord {
    var hostProtocol: HostProtocol {
        get { HostProtocol(stored: self.protocol) }
        set { self.protocol = newValue.stored }
    }

    static let defaultTelnetPort: UInt16 = 23

    /// The port Telnet dials: its own, or 23.
    var effectiveTelnetPort: UInt16 { telnetPort ?? Self.defaultTelnetPort }

    /// "telnet example.com:2323", "mosh", or "SSH example.com:22", for the connection screen.
    var connectionSummary: String {
        switch hostProtocol {
        case .telnet: "Telnet \(address):\(effectiveTelnetPort)"
        case .mosh: "Mosh \(address), started over SSH on \(port)"
        case .ssh, .other: "SSH \(address):\(port)"
        }
    }
}

/// The local `mosh-client` Mosh needs, as Host Details reports it.
enum MoshClientStatus: Equatable, Sendable {
    case found(String)
    case missing

    /// Looks in `PATH` and where Homebrew, MacPorts and Nix put it.
    static func detect(find: () -> String? = findMoshClient) -> MoshClientStatus {
        find().map(MoshClientStatus.found) ?? .missing
    }

    var path: String? {
        if case .found(let path) = self { return path }
        return nil
    }

    var message: String {
        switch self {
        case .found(let path): "Uses mosh-client at \(path)."
        case .missing: "Mosh needs mosh-client on this Mac. Install it with: brew install mosh"
        }
    }

    /// Why a Mosh session can't start, before anything reaches the host.
    static let missingError = "mosh-client is not installed on this Mac. Install it with “brew install mosh”, then reconnect."
}

/// What a Mosh session runs on this Mac: `mosh-client` and how to start it. The environment
/// holds the session key, so this never goes into a log, a title or an error.
struct MoshLaunch: Sendable {
    let program: String
    let arguments: [String]
    /// Added to the process environment, with `TERM` set as for any terminal.
    let environment: [String: String]

    init(_ launch: MoshClientLaunch) {
        program = launch.program
        arguments = launch.arguments
        environment = Dictionary(launch.environment.map { ($0.name, $0.value) }, uniquingKeysWith: { _, last in last })
    }

    init(program: String, arguments: [String], environment: [String: String]) {
        self.program = program
        self.arguments = arguments
        self.environment = environment
    }

    /// The process environment: the app's own, `TERM`, then what the core asks for.
    func processEnvironment(base: [String: String], term: String) -> [String: String] {
        var environment = base
        environment["TERM"] = term
        environment["COLORTERM"] = "truecolor"
        environment["TERM_PROGRAM"] = "NetKitty"
        environment.removeValue(forKey: "TERM_SESSION_ID")
        for (name, value) in self.environment { environment[name] = value }
        return environment
    }
}

extension MoshLaunch: CustomStringConvertible, CustomDebugStringConvertible {
    /// The key stays out of any print or log.
    var description: String {
        "MoshLaunch(\(program), \(arguments.count) arguments, environment: \(environment.keys.sorted().joined(separator: ", ")))"
    }

    var debugDescription: String { description }
}
