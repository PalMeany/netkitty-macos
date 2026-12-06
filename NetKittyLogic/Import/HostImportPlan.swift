import Foundation

/// One row of the review: a host from the file, whether it is ticked, and why not.
struct HostImportCandidate: Identifiable, Equatable, Sendable {
    let id: Int
    let host: ImportedHost
    /// Already in the vault, or earlier in the same file.
    let isDuplicate: Bool
    var isIncluded: Bool

    /// Serial lines have no address to connect to, so they cannot be ticked.
    var canInclude: Bool { host.port != 0 }

    var groupText: String { host.groupPath.joined(separator: " / ") }

    /// Why the row is not ticked, or what does not come across.
    var note: String? {
        if isDuplicate { return "Already in your vault." }
        switch host.protocolKind {
        case .ssh: break
        case .serial: return "Serial line. NetKitty connects over SSH only."
        default: return "\(host.protocolKind.title). NetKitty connects over SSH only."
        }
        if let keyFile = host.keyFile {
            let name = keyFile.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last.map(String.init) ?? keyFile
            return "Uses the key file \(name). Add the key in Keychain."
        }
        return host.remarks.first
    }
}

/// The review of a file's hosts and what importing them makes.
struct HostImportPlan: Equatable, Sendable {
    let source: HostImportSource
    var candidates: [HostImportCandidate]
    let skipped: Int

    /// SSH hosts not in the vault yet start ticked. A duplicate or another protocol starts
    /// unticked, and can be ticked by hand.
    static func build(
        _ parse: HostImportParse, source: HostImportSource, existing: Set<HostImportKey>
    ) -> HostImportPlan {
        var seen = existing
        let candidates = parse.hosts.enumerated().map { index, host in
            let key = HostImportKey(address: host.address, port: host.port, username: host.username)
            let duplicate = !seen.insert(key).inserted
            return HostImportCandidate(
                id: index, host: host, isDuplicate: duplicate,
                isIncluded: !duplicate && host.protocolKind.isSSH && host.port != 0
            )
        }
        return HostImportPlan(source: source, candidates: candidates, skipped: parse.skipped)
    }

    var selected: [HostImportCandidate] { candidates.filter { $0.isIncluded && $0.canInclude } }
    var duplicateCount: Int { candidates.filter(\.isDuplicate).count }

    mutating func setIncluded(_ id: Int, _ included: Bool) {
        guard let index = candidates.firstIndex(where: { $0.id == id }),
            candidates[index].canInclude
        else { return }
        candidates[index].isIncluded = included
    }

    /// Ticks or unticks every row that can be.
    mutating func setAll(_ included: Bool) {
        for index in candidates.indices where candidates[index].canInclude {
            candidates[index].isIncluded = included
        }
    }

    /// The line above the list: how many there are and what is left out.
    var summary: String {
        var parts = [candidates.count == 1 ? "1 host found" : "\(candidates.count) hosts found"]
        if duplicateCount > 0 { parts.append("\(duplicateCount) already in your vault") }
        if skipped > 0 { parts.append(skipped == 1 ? "1 entry with no address" : "\(skipped) entries with no address") }
        return parts.joined(separator: ", ") + "."
    }

    /// The record a candidate becomes, before its group and identity are filled in.
    static func record(for host: ImportedHost, source: HostImportSource) -> HostRecord {
        var record = HostRecord.draft()
        record.label = ImportText.trimmed(host.label) ?? host.address
        record.address = host.address
        record.port = host.port
        var tags = host.tags
        if !host.protocolKind.isSSH { tags.append(host.protocolKind.rawValue) }
        var seen = Set<String>()
        record.tags = tags.filter { seen.insert($0.lowercased()).inserted }
        record.agentForwarding = host.agentForwarding
        record.proxy = host.proxy
        var notes = ["Imported from \(source.title)."]
        if let keyFile = host.keyFile {
            notes.append("Key file on the old machine: \(keyFile). Add the key in Keychain and pick it for this host.")
        }
        notes.append(contentsOf: host.remarks)
        record.notes = notes.joined(separator: "\n")
        record.extraJson = ExtraFields.setting(HostRecord.importSourceKey, to: source.tag, in: record.extraJson)
        return record
    }

    /// Saves the ticked hosts, in groups named after the file's folders under `parentGroupId`.
    /// Only usernames come across; passwords are never in these files as NetKitty reads them.
    @MainActor
    func apply(to vault: VaultModel, under parentGroupId: String? = nil) throws -> HostImportResult {
        let snapshot = (groups: vault.groups, identities: vault.identities)
        return try vault.batch { core in
            var writer = VaultImportWriter(core: core, groups: snapshot.groups, identities: snapshot.identities)
            var result = HostImportResult()
            for candidate in selected {
                do {
                    var record = Self.record(for: candidate.host, source: source)
                    record.groupId = try writer.groupId(for: candidate.host.groupPath, under: parentGroupId)
                    record.identityId = try writer.identityId(for: candidate.host.username)
                    _ = try core.saveHost(record: record)
                    result.hosts += 1
                } catch {
                    result.failures.append("\(candidate.host.label): \(error.displayMessage)")
                }
            }
            result.groups = writer.createdGroups
            result.identities = writer.createdIdentities
            return result
        }
    }
}

struct HostImportResult: Equatable, Sendable {
    var hosts = 0
    var groups = 0
    var identities = 0
    /// One line per host the vault refused.
    var failures: [String] = []

    var summary: String {
        var parts = [hosts == 1 ? "Imported 1 host" : "Imported \(hosts) hosts"]
        if groups > 0 { parts.append(groups == 1 ? "1 group" : "\(groups) groups") }
        if identities > 0 { parts.append(identities == 1 ? "1 identity" : "\(identities) identities") }
        var text = parts.count == 1 ? parts[0] : parts.dropLast().joined(separator: ", ") + " and " + parts.last!
        text += "."
        if !failures.isEmpty {
            text += failures.count == 1 ? " 1 host could not be saved." : " \(failures.count) hosts could not be saved."
        }
        return text
    }
}

extension HostRecord {
    static let importSourceKey = "netkittyImportedFrom"
}
