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
        func ordered<T>(_ items: [T], by name: (T) -> String) -> [T] {
            items.sorted {
                let result = name($0).localizedStandardCompare(name($1))
                return sort == .nameAscending
                    ? result == .orderedAscending : result == .orderedDescending
            }
        }
        return HostListing(
            groups: ordered(groups, by: \.name), hosts: ordered(hosts, by: \.label)
        )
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
        Set(hosts.flatMap(\.tags)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// The card's second line: protocol and user, as Termius shows it.
    func subtitle(for host: HostRecord) -> String {
        let user = resolvedIdentity(for: host)?.username
        return ["ssh", user].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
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

    /// `ssh user@host`, `user@host:port`, `host.example.com`, with `-p`, `-l` and `-i`.
    /// A bare name such as `nas` counts only after `ssh`, or when `allowsBareName` says the
    /// caller found no saved host by that name. Any other option makes it not a target,
    /// so nothing typed here can run a command on this Mac.
    static func parse(_ text: String, allowsBareName: Bool = false) -> QuickConnectTarget? {
        var words = text.split(separator: " ").map(String.init)
        var bareNames = allowsBareName
        if words.first == "ssh" {
            words.removeFirst()
            bareNames = true
        }
        var port: UInt16?
        var keyPath: String?
        var destination: String?
        var index = 0
        while index < words.count {
            let word = words[index]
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
        guard var rest = destination, !rest.isEmpty else { return nil }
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
        return QuickConnectTarget(username: username, host: rest, port: port ?? 22, keyPath: keyPath)
    }
}
extension QuickConnectTarget {
    /// What the omnibox and the tab show: `user@host`, and the port when it is not 22.
    var label: String {
        let user = username.map { "\($0)@" } ?? ""
        let host = self.host.contains(":") ? "[\(self.host)]" : self.host
        return "\(user)\(host)\(port == 22 ? "" : ":\(port)")"
    }

    /// The core's details for connecting without a saved host. With no user typed, the
    /// Mac's user name is used, as `ssh` does.
    func direct(defaultUser: String, privateKey: String?) -> DirectConnection {
        DirectConnection(
            host: host, port: port, username: username ?? defaultUser, password: nil,
            privateOpenssh: privateKey, passphrase: nil, keepaliveSecs: nil)
    }
}

