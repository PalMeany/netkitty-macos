import Foundation

/// Finds or makes the groups and identities imported hosts go in, inside one
/// `VaultModel.batch`. Shared by file and cloud imports.
@MainActor
struct VaultImportWriter {
    let core: NetKittyCore
    private var groups: [GroupRecord]
    private var identities: [IdentityRecord]
    private(set) var createdGroups = 0
    private(set) var createdIdentities = 0

    init(core: NetKittyCore, groups: [GroupRecord], identities: [IdentityRecord]) {
        self.core = core
        self.groups = groups
        self.identities = identities
    }

    /// The group at this path below `parent`, made where missing. A group of the same name
    /// (ignoring case) is used rather than a second one.
    mutating func groupId(for path: [String], under parent: String?) throws -> String? {
        var current = parent
        for name in path {
            if let found = groups.first(where: {
                $0.parentId == current && $0.name.caseInsensitiveCompare(name) == .orderedSame
            }) {
                current = found.id
                continue
            }
            var record = GroupRecord.draft(parentId: current)
            record.name = name
            record.id = try core.saveGroup(record: record)
            groups.append(record)
            createdGroups += 1
            current = record.id
        }
        return current
    }

    /// An identity with only this username. One that already has just that username is
    /// used; one with a password or a key is left alone, since the import knows neither.
    mutating func identityId(for username: String?) throws -> String? {
        guard let username = ImportText.trimmed(username) else { return nil }
        if let found = identities.first(where: {
            $0.username == username && $0.password == nil && $0.sshKeyId == nil
        }) {
            return found.id
        }
        var record = IdentityRecord.draft()
        record.label = username
        record.username = username
        record.id = try core.saveIdentity(record: record)
        identities.append(record)
        createdIdentities += 1
        return record.id
    }
}

/// What makes two hosts the same: address, port and username.
struct HostImportKey: Hashable, Sendable {
    let address: String
    let port: UInt16
    let username: String

    init(address: String, port: UInt16, username: String?) {
        self.address = address.trimmingCharacters(in: .whitespaces).lowercased()
        self.port = port
        self.username = username ?? ""
    }

    @MainActor
    static func existing(in vault: VaultModel) -> Set<HostImportKey> {
        Set(vault.hosts.map {
            HostImportKey(address: $0.address, port: $0.port, username: vault.resolvedIdentity(for: $0)?.username)
        })
    }
}
