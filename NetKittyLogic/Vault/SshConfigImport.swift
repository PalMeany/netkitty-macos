import Foundation

/// An `~/.ssh/config` read for import: each host it suggests, whether the vault already has
/// it, and which the user has ticked. Hosts others jump through come along when needed.
struct SshConfigReview {
    struct Row: Identifiable, Equatable {
        let suggestion: SshConfigHostSuggestion
        /// A saved host with the same address, port and user.
        let existingHostId: String?
        var id: String { suggestion.alias }
        var exists: Bool { existingHostId != nil }
    }

    let rows: [Row]
    let skipped: [ImportSkip]
    var chosen: Set<String>

    /// `existing` is every saved host with the user it signs in as.
    init(_ parse: SshConfigParse, existing: [SshConfigImportPlan.SavedHost], localUser: String) {
        var seen = Set<String>()
        rows = parse.hosts.compactMap { suggestion in
            guard seen.insert(suggestion.alias).inserted else { return nil }
            let match = SshConfigImportPlan.match(
                address: suggestion.address, port: suggestion.port,
                user: SshConfigImportPlan.user(suggestion, localUser: localUser), in: existing)
            return Row(suggestion: suggestion, existingHostId: match)
        }
        skipped = parse.skipped
        chosen = Set(rows.filter { !$0.exists }.map(\.id))
    }

    var allChosen: Bool {
        let choosable = rows.filter { !$0.exists }
        return !choosable.isEmpty && choosable.allSatisfy { chosen.contains($0.id) }
    }

    mutating func toggle(_ alias: String) {
        if chosen.remove(alias) == nil { chosen.insert(alias) }
    }

    mutating func chooseAll(_ on: Bool) {
        chosen = on ? Set(rows.filter { !$0.exists }.map(\.id)) : []
    }

    /// Hosts not ticked that a ticked one jumps through, and so come along.
    var neededAsJumps: Set<String> {
        SshConfigImportPlan.closure(of: chosen, in: rows.map(\.suggestion)).subtracting(chosen)
    }

    var plan: SshConfigImportPlan {
        SshConfigImportPlan(rows: rows, chosen: chosen)
    }

    var headline: String {
        let new = rows.filter { !$0.exists }.count
        var text = rows.isEmpty ? "No hosts to import in this file." : "\(counted(rows.count, "host"))"
        if !rows.isEmpty {
            text += new == rows.count ? "." : ", \(rows.count - new) already in your vault."
        }
        if !skipped.isEmpty { text += " \(counted(skipped.count, "block")) left out." }
        return text
    }
}

/// The hosts to import, jump hosts before the hosts that use them.
struct SshConfigImportPlan {
    /// A saved host as the plan compares it: where it goes and who signs in.
    struct SavedHost: Equatable {
        let id: String
        let address: String
        let port: UInt16
        let user: String?
    }

    let steps: [SshConfigReview.Row]

    init(rows: [SshConfigReview.Row], chosen: Set<String>) {
        let suggestions = rows.map(\.suggestion)
        let wanted = Self.closure(of: chosen, in: suggestions)
        let byAlias = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var ordered: [SshConfigReview.Row] = []
        var visiting = Set<String>()
        var done = Set<String>()
        func visit(_ alias: String) {
            guard !done.contains(alias), !visiting.contains(alias), let row = byAlias[alias] else { return }
            visiting.insert(alias)
            for jump in row.suggestion.jumpHosts {
                if let other = jump.alias, other != alias { visit(other) }
            }
            visiting.remove(alias)
            done.insert(alias)
            ordered.append(row)
        }
        for row in rows where wanted.contains(row.id) { visit(row.id) }
        steps = ordered
    }

    /// Who signs in: the config's `User`, or with a key and no user, the local user name, as
    /// OpenSSH does. With neither, NetKitty asks when connecting.
    static func user(_ suggestion: SshConfigHostSuggestion, localUser: String) -> String? {
        suggestion.user ?? (suggestion.identityFiles.isEmpty ? nil : localUser)
    }

    /// The aliases chosen, and every alias they jump through, on and on.
    static func closure(of chosen: Set<String>, in suggestions: [SshConfigHostSuggestion]) -> Set<String> {
        let byAlias = Dictionary(suggestions.map { ($0.alias, $0) }, uniquingKeysWith: { first, _ in first })
        var result = Set<String>()
        var frontier = Array(chosen)
        while let alias = frontier.popLast() {
            guard let suggestion = byAlias[alias], result.insert(alias).inserted else { continue }
            frontier.append(contentsOf: suggestion.jumpHosts.compactMap(\.alias))
        }
        return result
    }

    /// The saved host at this address, port and user. Names compare without case.
    static func match(address: String, port: UInt16, user: String?, in saved: [SavedHost]) -> String? {
        saved.first {
            $0.address.caseInsensitiveCompare(address) == .orderedSame && $0.port == port && $0.user == user
        }?.id
    }
}

/// How a suggestion reads on a review row.
enum SshConfigText {
    /// "deploy@10.0.0.5:2222", the port left out when it is 22.
    static func target(user: String?, address: String, port: UInt16) -> String {
        let place = port == 22 ? address : (address.contains(":") ? "[\(address)]:\(port)" : "\(address):\(port)")
        return user.map { "\($0)@\(place)" } ?? place
    }

    static func target(_ suggestion: SshConfigHostSuggestion) -> String {
        target(user: suggestion.user, address: suggestion.address, port: suggestion.port)
    }

    /// "via bastion, 10.0.0.1".
    static func jumps(_ jumps: [SshConfigJump]) -> String? {
        guard !jumps.isEmpty else { return nil }
        return "via " + jumps.map { $0.alias ?? target(user: $0.user, address: $0.host, port: $0.port) }
            .joined(separator: ", ")
    }

    /// "Local 8080 → db:5432", "Remote 9000 → localhost:3000", "SOCKS 1080".
    static func forward(_ forward: SshConfigForward) -> String {
        let bind = isLoopback(forward.bindAddress) ? "\(forward.bindPort)" : "\(forward.bindAddress):\(forward.bindPort)"
        switch forward.kind {
        case "dynamic": return "SOCKS \(bind)"
        default:
            let kind = forward.kind == "remote" ? "Remote" : "Local"
            let dest = "\(forward.destAddress ?? "localhost"):\(forward.destPort.map(String.init) ?? "?")"
            return "\(kind) \(bind) → \(dest)"
        }
    }

    /// The key files by name: "id_ed25519, work.pem".
    static func keys(_ files: [String]) -> String? {
        guard !files.isEmpty else { return nil }
        return files.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", ")
    }

    static func isLoopback(_ address: String) -> Bool {
        ["", "localhost", "127.0.0.1", "::1"].contains(address)
    }
}

/// What importing an SSH config did.
struct SshConfigImportReport: Equatable {
    var hostsCreated: [String] = []
    var hostsExisting: [String] = []
    var jumpHostsCreated: [String] = []
    var keysImported: [String] = []
    var keysReused: [String] = []
    var certificates: [String] = []
    var identitiesCreated: [String] = []
    var forwards: [String] = []
    /// Things that did not work, each in a sentence.
    var problems: [String] = []

    var headline: String {
        if hostsCreated.isEmpty && jumpHostsCreated.isEmpty {
            return hostsExisting.isEmpty ? "Nothing was imported." : "Every host was already in your vault."
        }
        return "Imported \(counted(hostsCreated.count + jumpHostsCreated.count, "host"))."
    }

    var details: [String] {
        var lines: [String] = []
        if !jumpHostsCreated.isEmpty {
            lines.append("Added \(counted(jumpHostsCreated.count, "jump host")): \(jumpHostsCreated.joined(separator: ", ")).")
        }
        if !hostsExisting.isEmpty {
            lines.append("Already in your vault, left as they are: \(hostsExisting.joined(separator: ", ")).")
        }
        if !keysImported.isEmpty {
            lines.append("Imported \(counted(keysImported.count, "key")): \(keysImported.joined(separator: ", ")).")
        }
        if !keysReused.isEmpty {
            lines.append("Already in your Keychain: \(keysReused.joined(separator: ", ")).")
        }
        if !certificates.isEmpty {
            lines.append("Attached \(counted(certificates.count, "certificate")).")
        }
        if !identitiesCreated.isEmpty {
            lines.append("Added \(counted(identitiesCreated.count, "identity", "identities")).")
        }
        if !forwards.isEmpty {
            lines.append("Added \(counted(forwards.count, "port forwarding rule")).")
        }
        return lines
    }
}

/// Carries out a plan: keys from the files the config names, identities, jump hosts first,
/// then hosts and their forwards. Files are read only through `readFile`, and only those
/// the config names, during this import the user started.
@MainActor
struct SshConfigImporter {
    let vault: VaultModel
    let home: URL
    /// The user name OpenSSH signs in with when the config names none.
    let localUser: String
    let readFile: (URL) async throws -> String

    private static let notes = "From SSH config"

    func run(_ plan: SshConfigImportPlan) async -> SshConfigImportReport {
        var report = SshConfigImportReport()
        var idByAlias: [String: String] = [:]
        var keyByPath: [String: String?] = [:]
        var saved = savedHosts()

        for step in plan.steps {
            let suggestion = step.suggestion
            let alias = UntrustedText.singleLine(suggestion.alias, limit: 200)
            let user = SshConfigImportPlan.user(suggestion, localUser: localUser)
            if let existing = SshConfigImportPlan.match(
                address: suggestion.address, port: suggestion.port, user: user, in: saved)
            {
                idByAlias[suggestion.alias] = existing
                report.hostsExisting.append(alias)
                continue
            }
            // The first key that imports signs in; the others are kept in the Keychain.
            var keyId: String?
            for file in suggestion.identityFiles {
                let path = ChosenFile.expand(file, home: home).path
                let id: String?
                if let known = keyByPath[path] {
                    id = known
                } else {
                    id = await importKey(at: URL(fileURLWithPath: path), report: &report)
                    keyByPath[path] = id
                }
                if keyId == nil { keyId = id }
            }
            let identityId = identity(user: user, keyId: keyId, report: &report)

            var jumpIds: [String] = []
            var jumpsOK = true
            for jump in suggestion.jumpHosts {
                if let other = jump.alias, let id = idByAlias[other] {
                    jumpIds.append(id)
                } else if jump.alias != nil {
                    jumpsOK = false
                } else if let id = jumpHost(jump, saved: &saved, report: &report) {
                    jumpIds.append(id)
                } else {
                    jumpsOK = false
                }
            }
            if !jumpsOK {
                report.problems.append("\(alias) was left out, because one of its jump hosts could not be added.")
                continue
            }

            var host = HostRecord.draft()
            host.label = alias
            host.address = suggestion.address
            host.port = suggestion.port
            host.identityId = identityId
            host.jumpHostIds = jumpIds
            host.agentForwarding = suggestion.agentForwarding
            host.env = suggestion.env
            if !suggestion.notes.isEmpty {
                host.notes = ([Self.notes + ", left out:"] + suggestion.notes.map { "- " + $0 })
                    .joined(separator: "\n")
            }
            let hostId: String
            do {
                hostId = try vault.save(host)
            } catch {
                report.problems.append("\(alias) could not be saved: \(error.displayMessage)")
                continue
            }
            idByAlias[suggestion.alias] = hostId
            saved.append(.init(id: hostId, address: host.address, port: host.port, user: identityId == nil ? nil : user))
            report.hostsCreated.append(alias)

            for forward in suggestion.forwards {
                var rule = PortForwardRecord.draft(hostId: hostId)
                rule.label = "\(alias) \(SshConfigText.forward(forward))"
                rule.kind = forward.kind
                rule.bindAddress = forward.bindAddress.isEmpty ? "127.0.0.1" : forward.bindAddress
                rule.bindPort = forward.bindPort
                rule.destAddress = forward.destAddress
                rule.destPort = forward.destPort
                do {
                    try vault.save(rule)
                    report.forwards.append(rule.label)
                } catch {
                    report.problems.append("\(rule.label) could not be saved: \(error.displayMessage)")
                }
            }
        }
        return report
    }

    /// Every saved host with the user it signs in as, for matching.
    func savedHosts() -> [SshConfigImportPlan.SavedHost] {
        vault.hosts.map {
            .init(id: $0.itemId, address: $0.address, port: $0.port, user: vault.resolvedIdentity(for: $0)?.username)
        }
    }

    /// Imports a key file, or finds it already in the Keychain, and its `-cert.pub`.
    private func importKey(at url: URL, report: inout SshConfigImportReport) async -> String? {
        let name = url.lastPathComponent
        let text: String
        do {
            text = try await readFile(url)
        } catch {
            report.problems.append("Key \(name): \(error.displayMessage)")
            return nil
        }
        var keyId: String?
        if let facts = try? inspectSshKey(privateOpenssh: text, passphrase: nil),
            let existing = vault.sshKeys.first(where: { $0.fingerprintSha256 == facts.fingerprintSha256 })
        {
            keyId = existing.id
            report.keysReused.append(existing.label)
        } else {
            do {
                keyId = try vault.importKey(label: name, privateOpenssh: text, passphrase: nil)
                report.keysImported.append(name)
            } catch {
                report.problems.append(
                    "Key \(name) could not be imported. If it has a passphrase, import it in Keychain "
                        + "and pick it for the host.")
                return nil
            }
        }
        guard let keyId else { return nil }
        let certificateURL = URL(fileURLWithPath: url.path + "-cert.pub")
        if vault.sshKey(keyId)?.certificateOpenssh == nil,
            let certificate = try? await readFile(certificateURL)
        {
            do {
                try vault.setCertificate(keyId: keyId, certificateOpenssh: certificate)
                report.certificates.append(certificateURL.lastPathComponent)
            } catch {
                report.problems.append("\(certificateURL.lastPathComponent): \(error.displayMessage)")
            }
        }
        return keyId
    }

    /// An identity with this user and key: a saved one if there is one, else a new one.
    private func identity(user: String?, keyId: String?, report: inout SshConfigImportReport) -> String? {
        guard let user, !user.isEmpty else { return nil }
        if let existing = vault.identities.first(where: {
            $0.username == user && $0.sshKeyId == keyId && $0.password == nil
        }) {
            return existing.id
        }
        var record = IdentityRecord.draft()
        record.username = user
        record.sshKeyId = keyId
        record.label = vault.sshKey(keyId).map { "\(user) · \($0.label)" } ?? user
        do {
            let id = try vault.save(record)
            report.identitiesCreated.append(record.label)
            return id
        } catch {
            report.problems.append("Identity \(record.label) could not be saved: \(error.displayMessage)")
            return nil
        }
    }

    /// A jump host the config names by address rather than by alias: a saved one at that
    /// address, or a new host.
    private func jumpHost(
        _ jump: SshConfigJump, saved: inout [SshConfigImportPlan.SavedHost], report: inout SshConfigImportReport
    ) -> String? {
        if let id = SshConfigImportPlan.match(address: jump.host, port: jump.port, user: jump.user, in: saved) {
            return id
        }
        var host = HostRecord.draft()
        host.label = UntrustedText.singleLine(jump.host, limit: 200)
        host.address = jump.host
        host.port = jump.port
        host.identityId = identity(user: jump.user, keyId: nil, report: &report)
        host.notes = Self.notes + ", as a jump host."
        do {
            let id = try vault.save(host)
            saved.append(.init(id: id, address: jump.host, port: jump.port, user: jump.user))
            report.jumpHostsCreated.append(SshConfigText.target(user: jump.user, address: jump.host, port: jump.port))
            return id
        } catch {
            report.problems.append("Jump host \(jump.host) could not be saved: \(error.displayMessage)")
            return nil
        }
    }
}
