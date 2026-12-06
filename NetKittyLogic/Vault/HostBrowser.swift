import Foundation

/// How the Hosts screen orders cards. Records carry no creation time, so Termius's
/// "newest" and "oldest" orders are left out until they do.
enum HostSort: String, CaseIterable, Sendable {
    case nameAscending
    case nameDescending

    var title: String {
        switch self {
        case .nameAscending: "A–z"
        case .nameDescending: "Z–a"
        }
    }
}

/// What the Hosts screen shows, as Termius lays it out: the groups inside the open group,
/// then the hosts directly in it. A search or a tag filter looks through the whole subtree
/// and shows hosts only.
struct HostListing: Equatable {
    var groups: [GroupRecord]
    var hosts: [HostRecord]
    /// Saved serial connections, as cards of their own after the hosts.
    var serials: [SerialHostRecord] = []
}

@MainActor
extension VaultModel {
    func listing(
        in groupId: String?, search: String, tags: Set<String> = [], sort: HostSort = .nameAscending
    ) -> HostListing {
        let filtering = !search.trimmingCharacters(in: .whitespaces).isEmpty || !tags.isEmpty
        var hosts: [HostRecord]
        var groups: [GroupRecord] = []
        if filtering {
            hosts = self.hosts(inGroup: groupId, matching: search)
            if !tags.isEmpty {
                hosts = hosts.filter { !tags.isDisjoint(with: $0.tags) }
            }
        } else {
            groups = childGroups(of: groupId)
            let parent = group(groupId)?.id
            hosts = self.hosts.filter { host in group(host.groupId)?.id == parent }
        }
        return HostListing(
            groups: VaultListing.sorted(groups, by: sort, name: \.name, tiebreak: \.itemId),
            hosts: VaultListing.sorted(hosts, by: sort, name: \.label, tiebreak: \.itemId),
            serials: VaultListing.sorted(
                serials(in: groupId, search: search, tags: tags, subtree: filtering), by: sort, name: \.label,
                tiebreak: \.itemId)
        )
    }

    /// Serial connections in the open group, or in its subtree while searching.
    private func serials(in groupId: String?, search: String, tags: Set<String>, subtree: Bool) -> [SerialHostRecord] {
        var found = serialHosts
        if subtree {
            if let groupId {
                found = found.filter { serial in
                    var current = group(serial.groupId)
                    var seen = Set<String>()
                    while let next = current, let id = next.id, seen.insert(id).inserted {
                        if id == groupId { return true }
                        current = group(next.parentId)
                    }
                    return false
                }
            }
        } else {
            let parent = group(groupId)?.id
            found = found.filter { group($0.groupId)?.id == parent }
        }
        if !tags.isEmpty { found = found.filter { !tags.isDisjoint(with: $0.tags) } }
        let terms = search.split(separator: " ").map(String.init)
        return found.filter { serial in
            let text = ([serial.label, serial.path, "serial"] + serial.tags).joined(separator: " ")
            return terms.allSatisfy { text.localizedCaseInsensitiveContains($0) }
        }
    }

    /// Hosts in a group and all its subgroups.
    func hostCount(inGroup groupId: String) -> Int {
        hosts(inGroup: groupId, matching: "").count
    }

    /// The groups from the top down to this one, for the breadcrumbs.
    func groupPath(to groupId: String?) -> [GroupRecord] {
        var path: [GroupRecord] = []
        var seen = Set<String>()
        var current = group(groupId)
        while let next = current, let id = next.id, seen.insert(id).inserted {
            path.insert(next, at: 0)
            current = group(next.parentId)
        }
        return path
    }

    var allTags: [String] {
        VaultListing.allTags(hosts, tags: \.tags)
    }

    /// The card's second line: protocol and user, as Termius shows it. Telnet signs in at
    /// the server's prompt, so it has no user here.
    func subtitle(for host: HostRecord) -> String {
        let user = host.hostProtocol.usesCredentials ? resolvedIdentity(for: host)?.username : nil
        return [host.hostProtocol.short, user].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// What someone typed into the omnibox when it is an address rather than a search:
/// `host`, `user@host`, `user@host:port`, or an `ssh` command line.
struct QuickConnectTarget: Equatable, Sendable {
    var username: String?
    var host: String
    var port: UInt16 = 22
    /// `-i`: a private key file to sign in with, as typed (it may start with `~`).
    var keyPath: String?
    /// `-J`: the jump hosts to go through, in order. Each must be a saved host; see
    /// `jumpHostIds(among:username:)`.
    var jumps: [Jump] = []
    /// `-A`: forward the local agent to the host.
    var agentForwarding = false
    /// `telnet host [port]` and `mosh [user@]host` connect with those instead of SSH.
    var kind: Kind = .ssh

    enum Kind: Equatable, Sendable {
        case ssh, telnet, mosh
    }

    /// One `-J` entry: `[user@]host[:port]`.
    struct Jump: Equatable, Sendable {
        var username: String?
        var host: String
        var port: UInt16 = 22
    }

    /// `ssh user@host`, `user@host:port`, `host.example.com`, with `-p`, `-l`, `-i`, `-A` and
    /// `-J`.
    /// A bare name such as `nas` counts only after `ssh`, or when `allowsBareName` says the
    /// caller found no saved host by that name. Any other option makes it not a target,
    /// so nothing typed here can run a command on this Mac.
    static func parse(_ text: String, allowsBareName: Bool = false) -> QuickConnectTarget? {
        var words = text.split(separator: " ").map(String.init)
        if words.first == "telnet" { return parseTelnet(Array(words.dropFirst())) }
        if words.first == "mosh" { return parseMosh(Array(words.dropFirst())) }
        var bareNames = allowsBareName
        if words.first == "ssh" {
            words.removeFirst()
            bareNames = true
        }
        var port: UInt16?
        var keyPath: String?
        var destination: String?
        var jumps: [Jump]?
        var agent = false
        var index = 0
        while index < words.count {
            let word = words[index]
            if word == "-A" {
                agent = true
                index += 1
                continue
            }
            if word == "-J", index + 1 < words.count, jumps == nil {
                guard let parsed = Self.parseJumps(words[index + 1]) else { return nil }
                jumps = parsed
                index += 2
                continue
            }
            if word == "-i", index + 1 < words.count, keyPath == nil {
                keyPath = words[index + 1]
                index += 2
                continue
            }
            if word == "-p", index + 1 < words.count {
                port = UInt16(words[index + 1])
                guard port != nil else { return nil }
                index += 2
                continue
            }
            if word == "-l", index + 1 < words.count, destination == nil {
                destination = "\(words[index + 1])@"
                index += 2
                continue
            }
            guard !word.hasPrefix("-") else { return nil }
            if let partial = destination, partial.hasSuffix("@") {
                destination = partial + word
            } else if destination == nil {
                destination = word
            } else {
                return nil
            }
            index += 1
        }
        guard let destination, var target = Self.address(destination, bareNames: bareNames) else { return nil }
        if let port {
            guard port > 0 else { return nil }
            target.port = port
        }
        target.keyPath = keyPath
        target.jumps = jumps ?? []
        target.agentForwarding = agent
        return target
    }

    /// `telnet host [port]`, as the command takes it. `host:port` works too. Telnet signs in
    /// at the server's prompt, so a user name is not taken.
    private static func parseTelnet(_ words: [String]) -> QuickConnectTarget? {
        guard (1...2).contains(words.count), !words[0].contains("@"),
            var target = address(words[0], bareNames: true)
        else { return nil }
        let word = words[0]
        let hasPort = word.hasPrefix("[") ? word.contains("]:") : word.filter { $0 == ":" }.count == 1
        let typedPort = hasPort ? target.port : nil
        if words.count == 2 {
            guard typedPort == nil, let port = UInt16(words[1]), port > 0 else { return nil }
            target.port = port
        } else {
            target.port = typedPort ?? HostRecord.defaultTelnetPort
        }
        target.kind = .telnet
        return target
    }

    /// `mosh [user@]host`. Mosh starts its server over SSH on port 22; options are not taken,
    /// so nothing typed here can run a command on this Mac.
    private static func parseMosh(_ words: [String]) -> QuickConnectTarget? {
        guard words.count == 1, !words[0].hasPrefix("-"), !words[0].contains(":") || words[0].hasPrefix("["),
            var target = address(words[0], bareNames: true), target.port == 22
        else { return nil }
        target.kind = .mosh
        return target
    }

    /// `a,b:2222,user@c`: each as a destination is written. Bare names count, as `ssh -J`
    /// names hosts its config knows.
    private static func parseJumps(_ text: String) -> [Jump]? {
        let parts = text.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty else { return nil }
        var jumps: [Jump] = []
        for part in parts {
            guard let target = address(part, bareNames: true) else { return nil }
            jumps.append(Jump(username: target.username, host: target.host, port: target.port))
        }
        return jumps
    }

    /// `[user@]host[:port]`, with IPv6 in brackets.
    private static func address(_ text: String, bareNames: Bool) -> QuickConnectTarget? {
        var rest = text
        var port: UInt16?
        guard !rest.isEmpty else { return nil }
        var username: String?
        if let at = rest.lastIndex(of: "@") {
            username = String(rest[..<at])
            rest = String(rest[rest.index(after: at)...])
            guard let name = username, !name.isEmpty else { return nil }
        }
        if rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
            let inner = String(rest[rest.index(after: rest.startIndex)..<close])
            let tail = rest[rest.index(after: close)...]
            if tail.hasPrefix(":") {
                guard let parsed = UInt16(tail.dropFirst()) else { return nil }
                port = port ?? parsed
            }
            rest = inner
        } else if rest.filter({ $0 == ":" }).count == 1, let colon = rest.firstIndex(of: ":") {
            guard let parsed = UInt16(rest[rest.index(after: colon)...]) else { return nil }
            port = port ?? parsed
            rest = String(rest[..<colon])
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_:%"))
        guard !rest.isEmpty, !rest.hasPrefix("-"), rest.unicodeScalars.allSatisfy(allowed.contains),
            rest.contains(".") || rest.contains(":") || rest == "localhost" || bareNames
        else { return nil }
        guard port.map({ $0 > 0 }) ?? true else { return nil }
        return QuickConnectTarget(username: username, host: rest, port: port ?? 22)
    }
}
extension QuickConnectTarget {
    /// What the omnibox and the tab show: `user@host`, and the port when it is not 22.
    var label: String {
        let user = username.map { "\($0)@" } ?? ""
        let host = self.host.contains(":") ? "[\(self.host)]" : self.host
        let defaultPort = kind == .telnet ? HostRecord.defaultTelnetPort : 22
        return "\(user)\(host)\(port == defaultPort ? "" : ":\(port)")"
    }

    /// The core's details for connecting without a saved host. With no user typed, the
    /// Mac's user name is used, as `ssh` does.
    /// The core's details for Telnet without a saved host.
    var telnet: TelnetConnection { TelnetConnection(host: host, port: port) }

    func direct(defaultUser: String, privateKey: String?, jumpHostIds: [String] = []) -> DirectConnection {
        DirectConnection(
            host: host, port: port, username: username ?? defaultUser, password: nil,
            privateOpenssh: privateKey, passphrase: nil, keepaliveSecs: nil,
            jumpHostIds: jumpHostIds, agentForwarding: agentForwarding)
    }

    /// The line to connect with again from the Logs: the label, with `-A` and `-J` when
    /// they were given. It never holds the key path: that stays on this Mac's command line.
    var command: String {
        switch kind {
        case .telnet:
            let host = self.host.contains(":") ? "[\(self.host)]" : self.host
            return port == HostRecord.defaultTelnetPort ? "telnet \(host)" : "telnet \(host) \(port)"
        case .mosh:
            return "mosh \(label)"
        case .ssh:
            break
        }
        var words: [String] = []
        if agentForwarding { words.append("-A") }
        if !jumps.isEmpty { words += ["-J", jumps.map(\.label).joined(separator: ",")] }
        guard !words.isEmpty else { return label }
        return "ssh " + (words + [label]).joined(separator: " ")
    }

    /// The saved hosts the `-J` entries name, in order. A jump host signs in with its own
    /// saved credentials, so each one must be a saved host: one with that address and
    /// port, and that user when one is given. A saved host's label also counts, as an
    /// alias in `~/.ssh/config` does. Fails with the entry no saved host matches.
    func jumpHostIds(
        among hosts: [HostRecord], username: (HostRecord) -> String?
    ) -> Result<[String], QuickConnectJumpProblem> {
        let ordered = hosts.filter { $0.id != nil }
            .sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        var ids: [String] = []
        for jump in jumps {
            func userMatches(_ host: HostRecord) -> Bool {
                jump.username.map { $0 == username(host) } ?? true
            }
            let byAddress = ordered.first { host in
                host.address.caseInsensitiveCompare(jump.host) == .orderedSame && host.port == jump.port
                    && userMatches(host)
            }
            let byLabel = ordered.first { host in
                host.label.caseInsensitiveCompare(jump.host) == .orderedSame
                    && (jump.port == 22 || host.port == jump.port) && userMatches(host)
            }
            guard let match = byAddress ?? byLabel else { return .failure(.notSaved(jump)) }
            ids.append(match.itemId)
        }
        return .success(ids)
    }
}

extension QuickConnectTarget.Jump {
    var label: String {
        QuickConnectTarget(username: username, host: host, port: port).label
    }
}

/// Why a quick connect's `-J` can't be used.
enum QuickConnectJumpProblem: Error, Equatable {
    case notSaved(QuickConnectTarget.Jump)

    var message: String {
        switch self {
        case .notSaved(let jump):
            "Jump hosts must be saved hosts, so that each signs in with its own credentials. "
                + "No saved host is \(jump.label). Save it as a host, then connect again."
        }
    }
}

