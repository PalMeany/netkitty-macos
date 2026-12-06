import Foundation
import Observation

/// A saved item. The records' own `id` is optional, because a new record has none yet.
protocol VaultItem {
    var id: String? { get }
}

extension VaultItem {
    var itemId: String { id ?? "" }
}

extension GroupRecord: VaultItem {}
extension HostRecord: VaultItem {}
extension IdentityRecord: VaultItem {}
extension SshKeyRecord: VaultItem {}
extension KnownHostRecord: VaultItem {}
extension PortForwardRecord: VaultItem {}
extension SnippetRecord: VaultItem {}

/// A table row for a saved item, whose selection is a set of plain item IDs.
struct ItemRow<Value: VaultItem>: Identifiable {
    let value: Value
    var id: String { value.itemId }

    init(_ value: Value) {
        self.value = value
    }
}

extension HostRecord {
    static func draft(groupId: String? = nil) -> HostRecord {
        HostRecord(
            id: nil, label: "", address: "", port: 22, groupId: groupId, identityId: nil, tags: [],
            notes: nil, keepaliveSecs: nil, jumpHostIds: [], agentForwarding: false,
            startupSnippetId: nil, readOnly: false, extraJson: ""
        )
    }
}

extension IdentityRecord {
    static func draft() -> IdentityRecord {
        IdentityRecord(
            id: nil, label: "", username: "", password: nil, sshKeyId: nil, readOnly: false,
            extraJson: ""
        )
    }
}

extension GroupRecord {
    static func draft(parentId: String? = nil) -> GroupRecord {
        GroupRecord(
            id: nil, name: "", parentId: parentId, defaultIdentityId: nil, readOnly: false,
            extraJson: ""
        )
    }
}

extension SnippetRecord {
    static func draft() -> SnippetRecord {
        SnippetRecord(id: nil, label: "", script: "", tags: [], readOnly: false, extraJson: "")
    }
}

extension PortForwardRecord {
    static func draft(hostId: String) -> PortForwardRecord {
        PortForwardRecord(
            id: nil, label: "", hostId: hostId, kind: "local", bindAddress: "127.0.0.1",
            bindPort: 0, destAddress: nil, destPort: nil, readOnly: false, extraJson: ""
        )
    }
}

/// The unlocked vault, as the UI sees it. Editors work on these records directly, so
/// `extraJson` and the M2 fields go back to the core unchanged. It holds nothing while
/// locked.
@MainActor
@Observable
final class VaultModel {
    private(set) var groups: [GroupRecord] = []
    private(set) var hosts: [HostRecord] = []
    private(set) var identities: [IdentityRecord] = []
    private(set) var sshKeys: [SshKeyRecord] = []
    private(set) var knownHosts: [KnownHostRecord] = []
    private(set) var forwards: [PortForwardRecord] = []
    private(set) var snippets: [SnippetRecord] = []
    /// Saved serial connections, which the Hosts section shows as their own cards.
    private(set) var serialHosts: [SerialHostRecord] = []
    private(set) var conflicts: [ConflictEntry] = []

    @ObservationIgnored var core: NetKittyCore?
    /// Called after every edit made on this device, for sync to pick up.
    @ObservationIgnored var onLocalChange: (() -> Void)?

    func reload() throws {
        guard let core else { return }
        groups = try core.listGroups().sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        hosts = try core.listHosts().sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        identities = try core.listIdentities().sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        sshKeys = try core.listSshKeys().sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        knownHosts = try core.listKnownHosts().sorted { $0.host < $1.host }
        forwards = try core.listPortForwards().sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        snippets = try core.listSnippets().sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        serialHosts = try core.listSerialHosts().sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        conflicts = try core.listConflicts().sorted { $0.recordedAtMs > $1.recordedAtMs }
    }

    func clear() {
        groups = []
        hosts = []
        identities = []
        sshKeys = []
        knownHosts = []
        forwards = []
        snippets = []
        serialHosts = []
        conflicts = []
    }

    private func requireCore() throws -> NetKittyCore {
        guard let core else { throw CoreError.NotInitialized }
        return core
    }

    /// Reloads what an edit changed, and tells sync about it.
    private func changed() throws {
        try reload()
        onLocalChange?()
    }

    // MARK: Saving

    @discardableResult
    func save(_ record: HostRecord) throws -> String {
        let id = try requireCore().saveHost(record: record)
        try changed()
        return id
    }

    @discardableResult
    func save(_ record: GroupRecord) throws -> String {
        let id = try requireCore().saveGroup(record: record)
        try changed()
        return id
    }

    @discardableResult
    func save(_ record: IdentityRecord) throws -> String {
        let id = try requireCore().saveIdentity(record: record)
        try changed()
        return id
    }

    @discardableResult
    func save(_ record: SshKeyRecord) throws -> String {
        let id = try requireCore().saveSshKey(record: record)
        try changed()
        return id
    }

    @discardableResult
    func save(_ record: PortForwardRecord) throws -> String {
        let id = try requireCore().savePortForward(record: record)
        try changed()
        return id
    }

    @discardableResult
    func save(_ record: SnippetRecord) throws -> String {
        let id = try requireCore().saveSnippet(record: record)
        try changed()
        return id
    }

    @discardableResult
    func save(_ record: SerialHostRecord) throws -> String {
        let id = try requireCore().saveSerialHost(record: record)
        try changed()
        return id
    }

    func delete(_ id: String) throws {
        try requireCore().deleteItem(id: id)
        try changed()
    }

    /// Many saves at once, as an import makes them: one reload and one sync nudge at the
    /// end, even when a save in the middle fails.
    func batch<T>(_ body: (NetKittyCore) throws -> T) throws -> T {
        let core = try requireCore()
        let result: T
        do {
            result = try body(core)
        } catch {
            try? changed()
            throw error
        }
        try changed()
        return result
    }

    @discardableResult
    func generateKey(label: String) throws -> String {
        let id = try requireCore().generateSshKey(label: label)
        try changed()
        return id
    }

    /// Makes a key of any type. RSA 4096 can take seconds, which run on a core thread.
    @discardableResult
    func generateKey(label: String, type: SshKeyType) async throws -> String {
        let id = try await requireCore().generateSshKeyOfType(label: label, keyType: type)
        try changed()
        return id
    }

    /// Attaches an OpenSSH user certificate to a saved key, or removes it with `nil`. The
    /// core checks that the certificate is for that key.
    @discardableResult
    func setCertificate(keyId: String, certificateOpenssh: String?) throws -> SshCertificateFacts {
        let facts = try requireCore().setSshCertificate(keyId: keyId, certificateOpenssh: certificateOpenssh)
        try changed()
        return facts
    }

    /// Reads a `known_hosts` file's text, with every saved host as a candidate for its
    /// hashed names. Saves nothing.
    func parseKnownHosts(contents: String) throws -> KnownHostsParse {
        try requireCore().parseKnownHostsForVault(contents: contents)
    }

    /// Trusts the chosen `known_hosts` entries. A host that already trusts another key of
    /// the same type is a conflict, and keeps its key.
    func importKnownHosts(_ entries: [KnownHostsFileEntry]) throws -> KnownHostsImport {
        let result = try requireCore().importKnownHosts(entries: entries)
        try changed()
        return result
    }

    @discardableResult
    func importKey(label: String, privateOpenssh: String, passphrase: String?) throws -> String {
        let id = try requireCore().importSshKey(
            label: label, privateOpenssh: privateOpenssh, passphrase: passphrase
        )
        try changed()
        return id
    }

    func replaceKnownHost(_ presented: PresentedHostKey) throws {
        try requireCore().replaceKnownHost(presented: presented)
        try changed()
    }

    func restoreConflict(_ conflictId: Int64) throws {
        try requireCore().restoreConflict(conflictId: conflictId)
        try changed()
    }

    func dismissConflict(_ conflictId: Int64) throws {
        try requireCore().dismissConflict(conflictId: conflictId)
        try changed()
    }

    // MARK: Reading

    func host(_ id: String) -> HostRecord? { hosts.first { $0.id == id } }
    func group(_ id: String?) -> GroupRecord? { groups.first { $0.id == id } }
    func sshKey(_ id: String?) -> SshKeyRecord? { sshKeys.first { $0.id == id } }

    /// A reference may dangle, because items sync independently. That counts as unset.
    func identity(_ id: String?) -> IdentityRecord? { identities.first { $0.id == id } }

    func snippet(_ id: String?) -> SnippetRecord? { snippets.first { $0.id == id } }
    func serialHost(_ id: String?) -> SerialHostRecord? { serialHosts.first { $0.id == id } }

    /// What a new shell on this host types first: its startup snippet, run. A snippet that
    /// has gone, or holds only spaces, types nothing.
    func startupInput(forHost hostId: String) -> [UInt8]? {
        guard let script = snippet(host(hostId)?.startupSnippetId)?.script,
            !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return SnippetText.bytes(for: script, run: true)
    }

    /// The host's identity, or the nearest group default up the tree.
    func resolvedIdentity(for host: HostRecord) -> IdentityRecord? {
        if let own = identity(host.identityId) { return own }
        var groupId = host.groupId
        var seen = Set<String>()
        while let id = groupId, seen.insert(id).inserted, let group = group(id) {
            if let inherited = identity(group.defaultIdentityId) { return inherited }
            groupId = group.parentId
        }
        return nil
    }

    func childGroups(of parentId: String?) -> [GroupRecord] {
        groups.filter { group in
            let parent = self.group(group.parentId)?.id
            return parent == parentId
        }
    }

    /// Hosts in a group, or in its subgroups. `nil` is every host.
    func hosts(inGroup groupId: String?, matching search: String) -> [HostRecord] {
        var pool = hosts
        if let groupId {
            let ids = descendants(of: groupId)
            pool = pool.filter { host in host.groupId.map(ids.contains) ?? false }
        }
        let terms = search.split(separator: " ").map(String.init)
        guard !terms.isEmpty else { return pool }
        return pool.filter { host in
            let username = resolvedIdentity(for: host)?.username ?? ""
            let text = ([host.label, host.address, username] + host.tags).joined(separator: " ")
            return terms.allSatisfy { text.localizedCaseInsensitiveContains($0) }
        }
    }

    private func descendants(of groupId: String) -> Set<String> {
        var found: Set<String> = [groupId]
        var frontier = [groupId]
        while let next = frontier.popLast() {
            for child in groups where child.parentId == next {
                if let id = child.id, found.insert(id).inserted {
                    frontier.append(id)
                }
            }
        }
        return found
    }
}

/// Which side a conflict kept, in the words the conflict list uses. `restore` puts the kept
/// version back over the current one, and `keep` forgets the kept one.
extension ConflictDirection {
    var summary: String {
        switch self {
        case .localLost:
            "Your edit on this Mac lost to one from another device. That edit is current, and "
                + "yours is kept here."
        case .remoteLost:
            "An edit from another device lost to yours. Your edit is current, and the other one "
                + "is kept here."
        }
    }

    var restoreTitle: String {
        switch self {
        case .localLost: "Restore My Edit"
        case .remoteLost: "Use the Other Edit"
        }
    }

    var restoreHelp: String {
        switch self {
        case .localLost: "Replace the current version with your edit from this Mac."
        case .remoteLost: "Replace your edit with the one from the other device."
        }
    }

    var keepTitle: String {
        switch self {
        case .localLost: "Keep the Other Edit"
        case .remoteLost: "Keep My Edit"
        }
    }

    var keepHelp: String {
        switch self {
        case .localLost: "Forget your edit from this Mac."
        case .remoteLost: "Forget the edit from the other device."
        }
    }
}
