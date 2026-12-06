import Foundation
import Observation

/// What the Add Account form holds. Secrets live here only until the account is saved.
struct CloudAccountForm: Equatable {
    var provider: CloudProvider = .aws
    var name = ""
    var accessKeyId = ""
    var secretAccessKey = ""
    var regions = "us-east-1"
    var token = ""
    var tenantId = ""
    var clientId = ""
    var clientSecret = ""
    var subscriptionId = ""

    private func clean(_ value: String) -> String { value.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The first thing missing or wrong, or nil when the account can be saved.
    var problem: String? {
        switch provider {
        case .aws:
            if clean(accessKeyId).isEmpty || clean(secretAccessKey).isEmpty { return "Enter the access key ID and secret." }
            let list = CloudField.regions(regions)
            if list.isEmpty { return "Add at least one region, such as us-east-1." }
            if let bad = list.first(where: { !CloudField.isRegion($0) }) { return "\(bad) is not a region name." }
        case .digitalOcean:
            if clean(token).isEmpty { return "Enter a personal access token." }
        case .azure:
            if clean(tenantId).isEmpty || clean(clientId).isEmpty || clean(clientSecret).isEmpty
                || clean(subscriptionId).isEmpty
            {
                return "Enter the tenant, client ID, client secret and subscription."
            }
            if !CloudField.isAzureId(clean(tenantId)) { return "The tenant ID is not valid." }
            if !CloudField.isAzureId(clean(subscriptionId)) { return "The subscription ID is not valid." }
        }
        return nil
    }

    func make() -> (CloudAccount, CloudCredentials)? {
        guard problem == nil else { return nil }
        let label = clean(name).isEmpty ? provider.title : clean(name)
        switch provider {
        case .aws:
            return (
                CloudAccount(provider: .aws, name: label, regions: CloudField.regions(regions)),
                .aws(accessKeyId: clean(accessKeyId), secretAccessKey: clean(secretAccessKey))
            )
        case .digitalOcean:
            return (CloudAccount(provider: .digitalOcean, name: label), .digitalOcean(token: clean(token)))
        case .azure:
            return (
                CloudAccount(provider: .azure, name: label, subscriptionId: clean(subscriptionId)),
                .azure(tenantId: clean(tenantId), clientId: clean(clientId), clientSecret: clean(clientSecret))
            )
        }
    }
}

/// The Cloud Import sheet: accounts on the left, the chosen account's machines on the right.
@MainActor
@Observable
final class CloudImportModel {
    @ObservationIgnored let store: CloudAccountStore
    @ObservationIgnored let client: HTTPClient
    private(set) var accounts: [CloudAccount]
    var selectedId: String? {
        didSet {
            if selectedId != oldValue { clearList() }
        }
    }
    private(set) var instances: [CloudInstance] = []
    /// Instance IDs ticked for import.
    var chosen: Set<String> = []
    /// Instance IDs already imported from the selected account.
    private(set) var importedIds: Set<String> = []
    private(set) var isLoading = false
    var error: String?
    /// The last import or refresh, in a sentence.
    private(set) var status: String?
    private var loadGeneration = 0

    init(store: CloudAccountStore, client: HTTPClient) {
        self.store = store
        self.client = client
        accounts = store.accounts
        selectedId = store.accounts.first?.id
    }

    var selected: CloudAccount? { accounts.first { $0.id == selectedId } }

    func canChoose(_ instance: CloudInstance) -> Bool {
        guard let account = selected else { return false }
        return !importedIds.contains(instance.id) && instance.address(preferPrivate: account.usePrivateAddress) != nil
    }

    var chosenCount: Int { instances.filter { chosen.contains($0.id) && canChoose($0) }.count }

    // MARK: Accounts

    @discardableResult
    func add(_ form: CloudAccountForm) -> Bool {
        guard let (account, credentials) = form.make() else {
            error = form.problem
            return false
        }
        do {
            try store.add(account, credentials: credentials)
            accounts = store.accounts
            selectedId = account.id
            error = nil
            return true
        } catch {
            self.error = "The credentials could not be saved in the Keychain: \(error.displayMessage)"
            return false
        }
    }

    /// Forgets the account and deletes its credentials from the Keychain. Imported hosts stay.
    func remove(_ id: String) {
        do {
            try store.remove(id)
            accounts = store.accounts
            if selectedId == id { selectedId = accounts.first?.id }
            error = nil
        } catch {
            self.error = "The credentials could not be removed from the Keychain: \(error.displayMessage)"
        }
    }

    func setUsePrivateAddress(_ value: Bool, vault: VaultModel) {
        guard var account = selected else { return }
        account.usePrivateAddress = value
        store.update(account)
        accounts = store.accounts
        // Imported hosts follow the choice.
        if !instances.isEmpty { refreshImported(account, vault: vault) }
    }

    // MARK: Listing

    /// Lists the selected account's machines, and brings imported hosts' addresses up to date.
    func load(vault: VaultModel) async {
        guard let account = selected else { return }
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        error = nil
        status = nil
        defer { if generation == loadGeneration { isLoading = false } }
        do {
            let inventory = try store.inventory(for: account, client: client)
            let listed = try await inventory.listInstances()
            guard generation == loadGeneration else { return }
            instances = listed.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
            refreshImported(account, vault: vault)
            chosen = Set(instances.filter(canChoose).map(\.id))
        } catch {
            guard generation == loadGeneration else { return }
            instances = []
            self.error = error.displayMessage
        }
    }

    private func refreshImported(_ account: CloudAccount, vault: VaultModel) {
        do {
            let result = try CloudHostSync.refresh(account, listed: instances, in: vault)
            status = result.summary
        } catch {
            self.error = error.displayMessage
        }
        importedIds = Set(CloudHostSync.imported(from: account, in: vault).keys)
    }

    func importChosen(into vault: VaultModel) {
        guard let account = selected else { return }
        let picked = instances.filter { chosen.contains($0.id) && canChoose($0) }
        do {
            let result = try CloudHostSync.importInstances(picked, account: account, into: vault)
            status = result.summary
            error = result.failures.first
            importedIds = Set(CloudHostSync.imported(from: account, in: vault).keys)
            chosen.subtract(importedIds)
        } catch {
            self.error = error.displayMessage
        }
    }

    #if DEBUG
        /// A listed account with no network, for the render script.
        func showForRendering(_ listed: [CloudInstance], imported: Set<String>, status: String?) {
            instances = listed
            importedIds = imported
            chosen = Set(listed.filter(canChoose).map(\.id))
            self.status = status
        }
    #endif

    private func clearList() {
        loadGeneration += 1
        isLoading = false
        instances = []
        chosen = []
        importedIds = []
        status = nil
        error = nil
    }
}
