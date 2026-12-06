import Foundation

// The settings under a host's Show more that need more than a plain field: what Backspace
// sends, the proxy, and the environment variables. The inspector edits these drafts and
// writes them back to the host record when it saves.

/// What the Backspace key sends on a host. The core stores `del`, `ctrl_h`, or nothing for
/// the default; any other value came from a newer version and is kept as it is.
enum BackspaceMode: Hashable, Sendable {
    case del
    case controlH
    case other(String)

    init(stored: String?) {
        switch stored {
        case nil, "del": self = .del
        case "ctrl_h": self = .controlH
        case let value?: self = .other(value)
        }
    }

    /// What goes into `HostRecord.backspace`: nothing for the default.
    var stored: String? {
        switch self {
        case .del: nil
        case .controlH: "ctrl_h"
        case .other(let value): value
        }
    }

    /// Only Ctrl-H changes what the key sends. An unknown mode keeps the default here.
    var sendsControlH: Bool { self == .controlH }

    var title: String {
        switch self {
        case .del: "DEL (^?)"
        case .controlH: "Ctrl-H (^H)"
        case .other(let value): "\(value) (not known here)"
        }
    }
}

/// The host's proxy as the inspector edits it: the port and the optional parts as text.
struct ProxyForm: Equatable, Sendable {
    enum Kind: Hashable, Sendable {
        case none
        case socks5
        case http
        /// A type a newer version wrote. Kept, and not editable here.
        case other(String)

        var stored: String? {
            switch self {
            case .none: nil
            case .socks5: "socks5"
            case .http: "http"
            case .other(let value): value
            }
        }

        var title: String {
            switch self {
            case .none: "No proxy"
            case .socks5: "SOCKS5"
            case .http: "HTTP"
            case .other(let value): "\(value) (not known here)"
            }
        }

        var defaultPort: UInt16 {
            switch self {
            case .socks5: 1080
            case .http: 8080
            case .none, .other: 0
            }
        }
    }

    var kind: Kind = .none
    var host = ""
    var port = ""
    var username = ""
    var password = ""
    private var extraJson = ""
    /// The record a newer version wrote, kept whole while the user leaves it alone.
    private var original: HostProxyRecord?

    init() {}

    init(_ record: HostProxyRecord?) {
        guard let record else { return }
        switch record.kind {
        case "socks5": kind = .socks5
        case "http": kind = .http
        default: kind = .other(record.kind)
        }
        host = record.host
        port = String(record.port)
        username = record.username ?? ""
        password = record.password ?? ""
        extraJson = record.extraJson
        original = record
    }

    /// Choosing a type fills in its usual port while the port is empty or still the other
    /// type's default.
    mutating func choose(_ next: Kind) {
        let wasDefault = port.isEmpty || UInt16(port) == kind.defaultPort
        kind = next
        if next == .none {
            return
        }
        if wasDefault, next.defaultPort != 0 { port = String(next.defaultPort) }
    }

    var parsedPort: UInt16? { UInt16(port.trimmingCharacters(in: .whitespaces)).flatMap { $0 > 0 ? $0 : nil } }

    /// What is missing, for the line under the fields. Nil when there is no proxy.
    var problem: String? {
        switch kind {
        case .none, .other: return nil
        case .socks5, .http:
            if host.trimmingCharacters(in: .whitespaces).isEmpty { return "Enter the proxy’s address." }
            if parsedPort == nil { return "The proxy’s port is a number from 1 to 65535." }
            return nil
        }
    }

    /// Whether `record` says what the user means: no proxy, or a complete one.
    var isComplete: Bool { problem == nil }

    /// The record to save. Nil for no proxy, and for one that is not complete yet.
    var record: HostProxyRecord? {
        switch kind {
        case .none: return nil
        case .other: return original
        case .socks5, .http:
            guard isComplete, let parsedPort, let stored = kind.stored else { return nil }
            let user = username.trimmingCharacters(in: .whitespaces)
            return HostProxyRecord(
                kind: stored, host: host.trimmingCharacters(in: .whitespaces), port: parsedPort,
                username: user.isEmpty ? nil : user, password: password.isEmpty ? nil : password,
                extraJson: extraJson)
        }
    }

    /// What to save: the draft when it says something whole, and otherwise what was saved
    /// before, so that a half-typed proxy neither drops the saved one nor blocks saving.
    func resolved(saved: HostProxyRecord?) -> HostProxyRecord? {
        isComplete ? record : saved
    }
}

/// One row of the environment variables editor.
struct EnvVarRow: Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    var value: String
    var extraJson: String

    init(id: UUID = UUID(), name: String = "", value: String = "", extraJson: String = "") {
        self.id = id
        self.name = name
        self.value = value
        self.extraJson = extraJson
    }

    init(_ record: HostEnvVar) {
        self.init(name: record.name, value: record.value, extraJson: record.extraJson)
    }

    /// The core's rule: `[A-Za-z_][A-Za-z0-9_]*`. Anything else could be read by a shell
    /// as more than a name, and saving refuses it.
    static func isValidName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first else { return false }
        func letter(_ scalar: Unicode.Scalar) -> Bool {
            ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || scalar == "_"
        }
        return letter(first) && name.unicodeScalars.dropFirst().allSatisfy { letter($0) || ("0"..."9").contains($0) }
    }

    var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }

    /// Why this row is not saved, or nil. An empty row is simply not saved yet.
    var problem: String? {
        let name = trimmedName
        if name.isEmpty { return value.isEmpty ? nil : "Give this value a name." }
        if !Self.isValidName(name) {
            return "Use letters, digits and _ in a name, not starting with a digit."
        }
        return nil
    }

    /// The rows that can be saved, in order. Rows with a problem wait.
    static func records(_ rows: [EnvVarRow]) -> [HostEnvVar] {
        rows.compactMap { row in
            let name = row.trimmedName
            guard !name.isEmpty, row.problem == nil else { return nil }
            return HostEnvVar(name: name, value: row.value, extraJson: row.extraJson)
        }
    }
}

/// The jump hosts in front of a host, in the order they are dialled. It works the route out
/// as the core does, so that the inspector and the connection screen show what the
/// connection will do: the first jump host's own jump hosts go in front of it, and a loop,
/// a missing host or more than eight hops make the route invalid.
struct HostRoute: Equatable, Sendable {
    struct Hop: Equatable, Sendable {
        var hostId: String
        var label: String
        var address: String
        var port: UInt16
    }

    /// A place on the route: the proxy, a jump host by its index, or the destination.
    enum Point: Equatable, Sendable {
        case proxy
        case jump(Int)
        case destination
    }

    static let maxHops = 8

    var hops: [Hop] = []
    /// The proxy the first connection goes through: the host's own, or the first jump
    /// host's when it has none.
    var proxy: HostProxyRecord?
    /// Why the core would refuse this route, in a sentence.
    var problem: String?

    static let direct = HostRoute()

    var isDirect: Bool { hops.isEmpty && proxy == nil }

    /// - Parameters:
    ///   - jumpIds: the destination's jump hosts, as saved.
    ///   - destinationId: the destination's ID, so that a route back to it counts as a loop.
    ///   - proxy: the destination's own proxy.
    ///   - host: looks a saved host up.
    ///   - hasIdentity: whether a host has someone to sign in as.
    static func resolve(
        jumpIds: [String], destinationId: String?, proxy: HostProxyRecord?,
        host: (String) -> HostRecord?, hasIdentity: (HostRecord) -> Bool
    ) -> HostRoute {
        var route = HostRoute()
        var seen = destinationId.map { [$0] } ?? []
        var firstProxy: HostProxyRecord?
        var records: [HostRecord] = []

        func walk(_ ids: [String]) -> String? {
            for (position, id) in ids.enumerated() {
                guard let record = host(id) else {
                    return "Jump host \(position + 1) no longer exists."
                }
                if seen.contains(id) {
                    return "The route goes through “\(record.label)” twice, so it loops."
                }
                seen.append(id)
                if position == 0, !record.jumpHostIds.isEmpty, let problem = walk(record.jumpHostIds) {
                    return problem
                }
                records.append(record)
                if records.count > maxHops { return "A route can have at most \(maxHops) jump hosts." }
            }
            return nil
        }

        route.problem = walk(jumpIds)
        firstProxy = records.first?.proxy
        route.hops = records.prefix(maxHops).map {
            Hop(hostId: $0.itemId, label: $0.label, address: $0.address, port: $0.port)
        }
        if route.problem == nil, let lonely = records.first(where: { !hasIdentity($0) }) {
            route.problem = "Jump host “\(lonely.label)” has no username. Give it credentials first."
        }
        route.proxy = proxy ?? firstProxy
        return route
    }

    /// Who is asking, for a host key or sign-in question: `jumpIndex` nil is the
    /// destination, and 0 the first hop dialled.
    func name(forJumpIndex index: UInt32?, destination: String) -> String {
        guard let index else { return destination }
        let position = Int(index)
        let label = position < hops.count ? " · \(hops[position].label)" : ""
        return "Jump host \(position + 1)\(label)"
    }

    /// The point a failure belongs to.
    static func point(of error: Error) -> Point? {
        switch error {
        case CoreError.JumpHostFailed(let hop, _, _, _): .jump(Int(hop))
        case CoreError.ProxyFailed: .proxy
        case CoreError.HostKeyChanged(_, _, _, let presented):
            presented.jumpIndex.map { .jump(Int($0)) } ?? .destination
        default: nil
        }
    }

    /// The hosts that can be added as a jump host: any saved host other than this one and
    /// those already on the list, by name.
    static func candidates(for hostId: String?, chosen: [String], among hosts: [HostRecord]) -> [HostRecord] {
        hosts
            .filter { $0.id != nil && $0.id != hostId && !chosen.contains($0.itemId) }
            .sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
    }
}

@MainActor
extension VaultModel {
    /// The route to a host as the vault stands now.
    func route(jumpIds: [String], destinationId: String?, proxy: HostProxyRecord?) -> HostRoute {
        HostRoute.resolve(
            jumpIds: jumpIds, destinationId: destinationId, proxy: proxy, host: { self.host($0) },
            hasIdentity: { self.resolvedIdentity(for: $0) != nil })
    }
}

extension Array {
    /// Moves one element a step up or down, if it can.
    mutating func move(at index: Int, by step: Int) {
        let target = index + step
        guard indices.contains(index), indices.contains(target) else { return }
        swapAt(index, target)
    }
}
