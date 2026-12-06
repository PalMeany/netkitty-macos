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
    /// The items of the vault in view: all of them while this device has one vault, and
    /// the chosen vault's once a team vault is here. See `selectVault`.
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

    /// Every item on this device, whatever vault holds it. Lookups by ID read these, so that
    /// a reference and an open session still resolve when another vault is in view.
    private var everyGroup: [GroupRecord] = []
    private var everyHost: [HostRecord] = []
    private var everyIdentity: [IdentityRecord] = []
    private var everySshKey: [SshKeyRecord] = []
    private var everySnippet: [SnippetRecord] = []
    private var everyKnownHost: [KnownHostRecord] = []
    private var everyForward: [PortForwardRecord] = []

    /// Personal and team vaults on this device.
    private(set) var vaults: [VaultRecord] = []
    /// The vault in view, while there is more than one.
    private(set) var selectedVaultId: String?
    /// Which vault holds each item, filled only while there is more than one vault.
    private var itemVaults: [String: String] = [:]

    @ObservationIgnored var core: NetKittyCore? {
        didSet { directory = core }
    }
    /// The vault list. The core, unless a test puts a fake here.
    @ObservationIgnored var directory: VaultDirectory?
    /// Where the vault in view is kept between launches.
    @ObservationIgnored var preferences: PreferenceStore?
    /// Called after every edit made on this device, for sync to pick up.
    @ObservationIgnored var onLocalChange: (() -> Void)?

    func reload() throws {
        guard let core else { return }
        everyGroup = try core.listGroups().sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        everyHost = try core.listHosts().sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        everyIdentity = try core.listIdentities().sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        everySshKey = try core.listSshKeys().sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        everyKnownHost = try core.listKnownHosts().sorted { $0.host < $1.host }
        everyForward = try core.listPortForwards().sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        everySnippet = try core.listSnippets().sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        serialHosts = try core.listSerialHosts().sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        conflicts = try core.listConflicts().sorted { $0.recordedAtMs > $1.recordedAtMs }
        reloadVaults()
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
        everyGroup = []
        everyHost = []
        everyIdentity = []
        everySshKey = []
        everySnippet = []
        everyKnownHost = []
        everyForward = []
        vaults = []
        itemVaults = [:]
    }

    // MARK: Vaults

    /// Reads the vault list again, and which vault holds each item, then shows the vault
    /// in view. A device with no team vault reads no item's vault at all.
    func reloadVaults() {
        vaults = ((try? directory?.listVaults()) ?? []).sorted(by: VaultModel.order)
        if vaults.count > 1, let directory {
            var map: [String: String] = [:]
            let ids = everyGroup.map(\.itemId) + everyHost.map(\.itemId) + everyIdentity.map(\.itemId)
                + everySshKey.map(\.itemId) + everySnippet.map(\.itemId) + everyKnownHost.map(\.itemId)
                + everyForward.map(\.itemId)
            for id in ids where !id.isEmpty {
                if let vault = try? directory.itemVault(itemId: id) { map[id] = vault }
            }
            itemVaults = map
        } else {
            itemVaults = [:]
        }
        let wanted = selectedVaultId ?? preferences?.string(forKey: DefaultsKey.selectedVault)
        selectedVaultId = vaults.count > 1 ? (vaults.first { $0.id == wanted } ?? personalVault)?.id : nil
        // Where new items go follows the vault in view, unless that one is read-only.
        if let selected = selectedVault, selected.writable, !selected.isDefault {
            try? directory?.setDefaultVault(vaultId: selected.role == "owner" ? nil : selected.id)
            vaults = ((try? directory?.listVaults()) ?? vaults).sorted(by: VaultModel.order)
        }
        applyScope()
    }

    /// Personal first, then teams by name.
    private static func order(_ a: VaultRecord, _ b: VaultRecord) -> Bool {
        if (a.role == "owner") != (b.role == "owner") { return a.role == "owner" }
        return (a.name ?? "").localizedStandardCompare(b.name ?? "") == .orderedAscending
    }

    var personalVault: VaultRecord? { vaults.first { $0.role == "owner" } }
    var selectedVault: VaultRecord? { vaults.first { $0.id == selectedVaultId } }

    /// More than the personal vault is here, so the Vaults tab offers a choice.
    var hasTeamVaults: Bool { vaults.count > 1 }

    /// The vault in view may only be read: a team vault with the read-only role.
    var isViewReadOnly: Bool { selectedVault?.writable == false }

    /// A vault's name in the switcher. A team vault whose key has not come yet has none.
    func title(of vault: VaultRecord) -> String {
        if vault.role == "owner" { return "Personal" }
        let name = vault.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "Team vault" : name
    }

    /// The vault holding an item, while there is more than one.
    func vaultId(of itemId: String) -> String? { itemVaults[itemId] }

    /// The vault holding an item may only be read.
    func isInReadOnlyVault(_ itemId: String) -> Bool {
        guard let id = itemVaults[itemId] else { return false }
        return vaults.first { $0.id == id }?.writable == false
    }

    /// Shows one vault's items. New items go there too, unless it is read-only, in which
    /// case they go to the personal vault.
    func selectVault(_ id: String) throws {
        guard let vault = vaults.first(where: { $0.id == id }) else { return }
        try directory?.setDefaultVault(vaultId: vault.writable && vault.role != "owner" ? vault.id : nil)
        selectedVaultId = vault.id
        preferences?.set(vault.id, forKey: DefaultsKey.selectedVault)
        vaults = ((try? directory?.listVaults()) ?? vaults).sorted(by: VaultModel.order)
        applyScope()
    }

    private func applyScope() {
        guard let scope = selectedVaultId, vaults.count > 1 else {
            groups = everyGroup
            hosts = everyHost
            identities = everyIdentity
            sshKeys = everySshKey
            knownHosts = everyKnownHost
            forwards = everyForward
            snippets = everySnippet
            return
        }
        // An item whose vault is unknown is shown with the personal vault's.
        let fallback = personalVault?.id
        func inScope<T: VaultItem>(_ items: [T]) -> [T] {
            items.filter { (itemVaults[$0.itemId] ?? fallback) == scope }
        }
        groups = inScope(everyGroup)
        hosts = inScope(everyHost)
        identities = inScope(everyIdentity)
        sshKeys = inScope(everySshKey)
        knownHosts = inScope(everyKnownHost)
        forwards = inScope(everyForward)
        snippets = inScope(everySnippet)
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

    func host(_ id: String) -> HostRecord? { everyHost.first { $0.id == id } }
    func group(_ id: String?) -> GroupRecord? { everyGroup.first { $0.id == id } }
    func sshKey(_ id: String?) -> SshKeyRecord? { everySshKey.first { $0.id == id } }

    /// A reference may dangle, because items sync independently. That counts as unset.
    func identity(_ id: String?) -> IdentityRecord? { everyIdentity.first { $0.id == id } }

    func snippet(_ id: String?) -> SnippetRecord? { everySnippet.first { $0.id == id } }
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
            for child in everyGroup where child.parentId == next {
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
