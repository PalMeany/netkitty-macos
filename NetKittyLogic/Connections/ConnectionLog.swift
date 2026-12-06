import Foundation

/// What happened while connecting, step by step, for the connection screen. It holds no
/// secrets: only stages, the target and messages that are already shown to the user.
struct ConnectionLog: Equatable {
    /// How far an attempt got. The connection screen draws it as a line of steps.
    enum Stage: Int, Comparable, CaseIterable {
        case connecting
        case verifying
        case authenticating
        case opening
        case done

        static func < (lhs: Stage, rhs: Stage) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    enum Kind: Equatable {
        case info
        case waiting
        case success
        /// Something asked for did not happen, and the connection went on without it.
        case warning
        case failure
    }

    struct Entry: Equatable, Identifiable {
        let id: Int
        let date: Date
        let kind: Kind
        let text: String
    }

    private(set) var entries: [Entry] = []
    private(set) var stage: Stage = .connecting
    private(set) var failed = false

    /// The newest entries win when an attempt goes on for a long time.
    static let limit = 200

    init() {}

    /// A fresh attempt. The log of the last one is dropped.
    mutating func begin(target: String?, now: Date = Date()) {
        entries = []
        stage = .connecting
        failed = false
        let suffix = target.map { " to \($0)" } ?? ""
        add(.info, "Starting a new connection\(suffix)", now: now)
    }

    /// `hop` names who asks when the route has jump hosts, such as "Jump host 1 · bastion".
    mutating func newHostKey(fingerprint: String, hop: String? = nil, now: Date = Date()) {
        advance(to: .verifying)
        let who = hop.map { "\($0) is not known yet" } ?? "The host is not known yet"
        add(.waiting, "\(who). Its key is \(fingerprint)", now: now)
    }

    mutating func hostKeyAnswered(trusted: Bool, now: Date = Date()) {
        add(trusted ? .success : .failure, trusted ? "The key is trusted" : "The key was not trusted", now: now)
    }

    mutating func authPrompt(asking what: String, hop: String? = nil, now: Date = Date()) {
        advance(to: .authenticating)
        add(.waiting, "\(hop ?? "The server") asks for \(what)", now: now)
    }

    /// What the core noted about the connection: each hop, the proxy, and anything the
    /// server refused, such as an environment variable or agent forwarding. Its text can
    /// name what the server sent, so it is kept to one plain line.
    mutating func core(_ entry: ConnectionLogEntry, now: Date = Date()) {
        let text = UntrustedText.singleLine(entry.message, limit: 300)
        guard !text.isEmpty else { return }
        add(entry.level == .warning ? .warning : .info, text, now: now)
    }

    var warnings: [String] { entries.filter { $0.kind == .warning }.map(\.text) }

    mutating func connected(now: Date = Date()) {
        advance(to: .opening)
        add(.success, "Connected and signed in", now: now)
    }

    mutating func opening(_ what: String, now: Date = Date()) {
        advance(to: .opening)
        add(.info, "Opening \(what)", now: now)
    }

    mutating func opened(_ what: String, now: Date = Date()) {
        advance(to: .done)
        add(.success, "\(what) is ready", now: now)
    }

    mutating func cancelled(now: Date = Date()) {
        add(.info, "Cancelled", now: now)
    }

    mutating func fail(_ message: String, now: Date = Date()) {
        failed = true
        add(.failure, message, now: now)
    }

    /// The log as text, one line per step with its time, for Copy logs. It holds what the
    /// screen shows and nothing more.
    func plainText(timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        formatter.timeZone = timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return entries.map { entry in
            let mark = switch entry.kind {
            case .info: " "
            case .waiting: "…"
            case .success: "✓"
            case .warning: "!"
            case .failure: "✗"
            }
            return "\(formatter.string(from: entry.date)) \(mark) \(entry.text)"
        }.joined(separator: "\n")
    }

    private mutating func advance(to next: Stage) {
        if next > stage { stage = next }
    }

    private mutating func add(_ kind: Kind, _ text: String, now: Date) {
        let id = (entries.last?.id ?? -1) + 1
        entries.append(Entry(id: id, date: now, kind: kind, text: text))
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
    }
}
