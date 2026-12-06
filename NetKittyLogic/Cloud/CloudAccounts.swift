import Foundation
import Observation

/// Cloud accounts on this Mac: names and regions in the preferences, credentials in the
/// Keychain through the app's secret store. Removing an account deletes its credentials.
@MainActor
final class CloudAccountStore {
    static let preferencesKey = "cloudAccounts"

    private let defaults: PreferenceStore
    private let secrets: SecretStore
    private(set) var accounts: [CloudAccount] = []

    init(defaults: PreferenceStore, secrets: SecretStore) {
        self.defaults = defaults
        self.secrets = secrets
        if let data = defaults.object(forKey: Self.preferencesKey) as? Data,
            let saved = try? JSONDecoder().decode([CloudAccount].self, from: data)
        {
            accounts = saved
        }
    }

    /// Saves the credentials first, so an account is never listed without them.
    func add(_ account: CloudAccount, credentials: CloudCredentials) throws {
        guard credentials.provider == account.provider else { throw CloudError.missingCredentials }
        try secrets.set(key: account.secretKey, value: try JSONEncoder().encode(credentials))
        accounts.removeAll { $0.id == account.id }
        accounts.append(account)
        persist()
    }

    /// Name, regions and the address choice. Credentials stay as they are.
    func update(_ account: CloudAccount) {
        guard let index = accounts.firstIndex(where: { $0.id == account.id }) else { return }
        accounts[index] = account
        persist()
    }

    func remove(_ id: String) throws {
        guard let account = accounts.first(where: { $0.id == id }) else { return }
        try secrets.delete(key: account.secretKey)
        accounts.removeAll { $0.id == id }
        persist()
    }

    func credentials(for account: CloudAccount) throws -> CloudCredentials {
        guard let data = try secrets.get(key: account.secretKey),
            let credentials = try? JSONDecoder().decode(CloudCredentials.self, from: data)
        else { throw CloudError.missingCredentials }
        return credentials
    }

    func inventory(for account: CloudAccount, client: HTTPClient) throws -> CloudInventory {
        switch try credentials(for: account) {
        case .aws(let keyId, let secret):
            return AWSInventory(
                client: client, credentials: SigV4.Credentials(accessKeyId: keyId, secretAccessKey: secret),
                regions: account.regions)
        case .digitalOcean(let token):
            return DigitalOceanInventory(client: client, token: token)
        case .azure(let tenant, let clientId, let secret):
            return AzureInventory(
                client: client, tenantId: tenant, clientId: clientId, clientSecret: secret,
                subscriptionId: account.subscriptionId ?? "")
        }
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(accounts), forKey: Self.preferencesKey)
    }
}

extension HostRecord {
    static let cloudAccountKey = "netkittyCloudAccount"
    static let cloudInstanceKey = "netkittyCloudInstance"

    /// The cloud account and machine this host was imported from, for refreshing its address.
    var cloudSource: (account: String, instance: String)? {
        guard let account = ExtraFields.string(Self.cloudAccountKey, in: extraJson),
            let instance = ExtraFields.string(Self.cloudInstanceKey, in: extraJson)
        else { return nil }
        return (account, instance)
    }
}

/// Turns listed machines into hosts, and keeps imported hosts' addresses current.
enum CloudHostSync {
    /// Machines already imported from this account, by instance ID, with their host.
    @MainActor
    static func imported(from account: CloudAccount, in vault: VaultModel) -> [String: HostRecord] {
        var found: [String: HostRecord] = [:]
        for host in vault.hosts {
            if let source = host.cloudSource, source.account == account.id { found[source.instance] = host }
        }
        return found
    }

    /// The new host for a machine: named after it, in the account's group and the
    /// region's group under it, tagged with the cloud.
    static func record(for instance: CloudInstance, account: CloudAccount) -> HostRecord? {
        guard let address = instance.address(preferPrivate: account.usePrivateAddress) else { return nil }
        var record = HostRecord.draft()
        record.label = instance.label
        record.address = address
        record.tags = [account.provider.tag]
        var notes = ["Imported from \(account.provider.title) (\(account.name)), \(instance.id)."]
        if let key = instance.keyName { notes.append("Launched with the key pair \(key).") }
        record.notes = notes.joined(separator: "\n")
        var extra = ExtraFields.setting(HostRecord.cloudAccountKey, to: account.id, in: record.extraJson)
        extra = ExtraFields.setting(HostRecord.cloudInstanceKey, to: instance.id, in: extra)
        record.extraJson = extra
        return record
    }

    static func groupPath(for instance: CloudInstance, account: CloudAccount) -> [String] {
        instance.region.isEmpty ? [account.name] : [account.name, instance.region]
    }

    /// Saves the chosen machines as hosts. Ones imported before, or with no address, are
    /// left out.
    @MainActor
    static func importInstances(
        _ instances: [CloudInstance], account: CloudAccount, into vault: VaultModel
    ) throws -> HostImportResult {
        let already = imported(from: account, in: vault)
        let snapshot = (groups: vault.groups, identities: vault.identities)
        return try vault.batch { core in
            var writer = VaultImportWriter(core: core, groups: snapshot.groups, identities: snapshot.identities)
            var result = HostImportResult()
            for instance in instances where already[instance.id] == nil {
                guard var record = record(for: instance, account: account) else {
                    result.failures.append("\(instance.label): no address")
                    continue
                }
                do {
                    record.groupId = try writer.groupId(for: groupPath(for: instance, account: account), under: nil)
                    record.identityId = try writer.identityId(for: instance.username)
                    _ = try core.saveHost(record: record)
                    result.hosts += 1
                } catch {
                    result.failures.append("\(instance.label): \(error.displayMessage)")
                }
            }
            result.groups = writer.createdGroups
            result.identities = writer.createdIdentities
            return result
        }
    }

    /// Updates the addresses of hosts imported from this account to what the cloud lists
    /// now. A machine that is gone is counted, and its host is left alone.
    @MainActor
    static func refresh(
        _ account: CloudAccount, listed instances: [CloudInstance], in vault: VaultModel
    ) throws -> CloudRefreshResult {
        let byId = Dictionary(instances.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var changes: [HostRecord] = []
        var result = CloudRefreshResult()
        for (instanceId, host) in imported(from: account, in: vault) {
            guard let instance = byId[instanceId] else {
                result.missing += 1
                continue
            }
            guard let address = instance.address(preferPrivate: account.usePrivateAddress),
                address != host.address, !host.readOnly
            else { continue }
            var updated = host
            updated.address = address
            changes.append(updated)
        }
        guard !changes.isEmpty else { return result }
        try vault.batch { core in
            for host in changes {
                _ = try core.saveHost(record: host)
                result.updated += 1
            }
        }
        return result
    }
}

struct CloudRefreshResult: Equatable, Sendable {
    var updated = 0
    /// Imported hosts whose machine the cloud no longer lists.
    var missing = 0

    var summary: String? {
        var parts: [String] = []
        if updated > 0 { parts.append(updated == 1 ? "Updated 1 address." : "Updated \(updated) addresses.") }
        if missing > 0 {
            parts.append(missing == 1 ? "1 imported host is no longer listed." : "\(missing) imported hosts are no longer listed.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}
