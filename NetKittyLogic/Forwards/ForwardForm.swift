import Foundation

/// The port forward editor's rules, apart from the view: what each kind needs, and how a
/// rule reads in a list.
enum ForwardForm {
    enum Kind: String, CaseIterable {
        case local, remote, dynamic

        var title: String {
            switch self {
            case .local: "Local"
            case .remote: "Remote"
            case .dynamic: "Dynamic"
            }
        }

        /// The letter on the card, as Termius marks rules.
        var letter: String { String(title.prefix(1)) }
    }

    static func kind(of record: PortForwardRecord) -> Kind { Kind(rawValue: record.kind) ?? .local }

    static func isLoopback(_ address: String) -> Bool {
        ["127.0.0.1", "::1", "localhost"].contains(address.trimmingCharacters(in: .whitespaces).lowercased())
    }

    /// Why the rule can't be saved yet, or nil when it can: the first field's problem.
    static func problem(
        kind: Kind, label: String, hostId: String, bindAddress: String, bindPort: String,
        destAddress: String, destPort: String
    ) -> String? {
        let found = problems(
            kind: kind, label: label, hostId: hostId, bindAddress: bindAddress, bindPort: bindPort,
            destAddress: destAddress, destPort: destPort)
        return Field.allCases.lazy.compactMap { found[$0] }.first
    }

    /// Rules whose label, host or route hold every word of the query, by label A–z or Z–a.
    static func filter(
        _ records: [PortForwardRecord], query: String, sort: HostSort = .nameAscending,
        hostLabel: (String) -> String
    ) -> [PortForwardRecord] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        let matching = records.filter { record in
            let haystack = "\(record.label) \(hostLabel(record.hostId)) \(route(record))".lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
        return VaultListing.sorted(matching, by: sort, name: \.label, tiebreak: \.itemId)
    }

    /// "127.0.0.1:8080 → db:5432", for a card.
    static func route(_ record: PortForwardRecord) -> String {
        let bind = "\(record.bindAddress):\(record.bindPort)"
        switch kind(of: record) {
        case .dynamic:
            return "SOCKS on \(bind)"
        case .local, .remote:
            let destination = "\(record.destAddress ?? ""):\(record.destPort.map(String.init) ?? "")"
            return "\(bind) → \(destination)"
        }
    }
}

/// Known host cards and search.
enum KnownHostListing {
    static func title(_ known: KnownHostRecord) -> String {
        known.port == 22 ? known.host : "\(known.host):\(known.port)"
    }

    /// "ED25519 · SHA256:abcd…", short enough for a card.
    static func subtitle(_ known: KnownHostRecord) -> String {
        let type = known.algorithm.replacingOccurrences(of: "ssh-", with: "").uppercased()
        let print = known.fingerprintSha256
        let short = print.count > 20 ? String(print.prefix(19)) + "…" : print
        return "\(type) · \(short)"
    }

    /// Known hosts holding every word of the query, by name A–z or Z–a.
    static func filter(
        _ known: [KnownHostRecord], query: String, sort: HostSort = .nameAscending
    ) -> [KnownHostRecord] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        let matching = known.filter { record in
            let haystack = "\(record.host) \(record.port) \(record.algorithm) \(record.fingerprintSha256)".lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
        return VaultListing.sorted(matching, by: sort, name: title, tiebreak: \.itemId)
    }

    static func firstSeen(_ known: KnownHostRecord) -> String {
        guard let date = try? Date(known.firstSeenAt, strategy: .iso8601) else { return known.firstSeenAt }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}
