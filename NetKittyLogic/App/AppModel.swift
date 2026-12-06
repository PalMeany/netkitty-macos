import Foundation
import Observation

/// The recovery code and optional secret key, shown once.
struct IssuedSecrets {
    var recoveryCode: String?
    var secretKey: String?
}

/// The root of the app's state.
@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable {
        case launching
        /// The core could not start. Nothing else can work, so say why.
        case unavailable(String)
        /// No vault on this Mac yet.
        case welcome
        case locked
        case unlocked
    }

    private(set) var phase: Phase = .launching
    private(set) var status: CoreStatus?
    private(set) var core: NetKittyCore?
    /// Why unlocking failed, shown on the lock screen.
    var unlockError: String?
    /// A sign-in or credential flow on screen. See `CredentialFlow` for why it lives here.
    var credentialFlow: CredentialFlow?
    /// True while the vault's key is missing from the Keychain.
    private(set) var keyIsMissing = false
    let environment: AppEnvironment
    let vault: VaultModel
    let sync: SyncCenter
    let pool: ConnectionPool
    let forwards: ForwardsModel
    /// The Logs section: connections made from this Mac. Never synced.
    let history: ConnectionHistory
    /// Hosts' own shell history, read on request for the side panel. Memory only.
    let hostHistory = HostHistoryCache()
    let terminalSettings: TerminalSettings
    /// Settings → Terminal → Session logs. This Mac only.
    let sessionLogs: SessionLogSettings
    /// Settings → Terminal → Autocomplete.
    let autocomplete: AutocompleteSettings
    /// Settings → AI: the user's own endpoint and key. Nothing is sent until asked.
    let ai: AIAssistant
    let appearance: AppearanceSetting
    let autoLock: AutoLock
    /// "Touch your security key" and its PIN, for every FIDO2 sign-in and key made.
    let securityKeys = SecurityKeyPrompts()
    /// Teams, team sync and shared hosts. Empty for a local vault.
    let teams: TeamsModel
    /// Shared terminals, as owner or viewer.
    let multiplayer: MultiplayerCenter
    private(set) var unlockInProgress = false
    private var syncBridge: SyncBridge?

    /// What the bottom of Settings says about where secrets are kept.
    private(set) var keychainMode: KeychainSecretStore.Mode?

    /// Sessions have to end when their vault leaves this Mac. The windows live in the app.
    @ObservationIgnored var onVaultRemoved: (() -> Void)?
    #if DEBUG
        /// Sent to the first shell, for a scripted run. See `DebugSeed`.
        private(set) var firstCommand: String?
        /// Put in the hosts omnibox once, for a scripted run. See `DebugSeed`.
        var seedOmnibox: String?
    #endif

    init(environment: AppEnvironment) {
        self.environment = environment
        vault = VaultModel()
        sync = SyncCenter(defaults: environment.defaults)
        pool = ConnectionPool()
        forwards = ForwardsModel()
        history = ConnectionHistory(fileURL: environment.connectionHistoryURL)
        terminalSettings = TerminalSettings(defaults: environment.defaults)
        sessionLogs = SessionLogSettings(defaults: environment.defaults, dataDirectory: environment.dataDirectory)
        autocomplete = AutocompleteSettings(defaults: environment.defaults)
        ai = AIAssistant(defaults: environment.defaults, secrets: environment.secretStore)
        appearance = AppearanceSetting(defaults: environment.defaults)
        autoLock = AutoLock(defaults: environment.defaults)
        teams = TeamsModel()
        multiplayer = MultiplayerCenter()
        vault.preferences = environment.defaults
        forwards.pool = pool
        pool.vault = vault
        pool.history = history
        autoLock.onLock = { [weak self] in self?.lock() }
        autoLock.holdsIdleLock = { [weak self] in
            self?.credentialFlow?.wouldLoseWorkOnLock == true
        }
        vault.onLocalChange = { [weak self] in self?.localChangeMade() }
        teams.isSignedIn = { [weak self] in self?.status?.signedIn == true }
        teams.onVaultsChanged = { [weak self] in self?.reloadAfterSync() }
        sync.onStaleKey = { [weak self] in self?.staleKeySync() }
    }

    /// Opens the database. Touches no secret, so a locked vault stays locked.
    func start() {
        do {
            try environment.prepareDataDirectory()
            let core = try NetKittyCore(
                dbPath: environment.databasePath,
                deviceName: AppEnvironment.deviceName,
                platform: .macos,
                secretStore: environment.secretStore,
                serverUrl: nil,
                allowInsecure: environment.defaults.bool(forKey: DefaultsKey.allowInsecureServer)
            )
            adopt(core)
            #if DEBUG
                applySeed()
            #endif
        } catch {
            phase = .unavailable(error.displayMessage)
        }
    }

    #if DEBUG
        private func applySeed() {
            guard let path = environment.seedPath else { return }
            Task {
                do {
                    let seed = try DebugSeed.load(path: path)
                    try await seed.apply(to: self)
                    firstCommand = seed.firstCommand
                    seedOmnibox = seed.omnibox
                } catch {
                    phase = .unavailable("The test seed failed: \(error.displayMessage)")
                }
            }
        }
    #endif

    /// Takes over an existing core. Tests come in here.
    func adopt(_ core: NetKittyCore) {
        self.core = core
        vault.core = core
        pool.core = core
        core.setSecurityKeyPrompter(prompter: securityKeys.bridge)
        securityKeys.onCancelTouch = { [weak self] in self?.pool.cancelConnecting() }
        teams.backend = core
        multiplayer.backend = core
        syncBridge = SyncBridge(center: sync) { [weak self] in self?.reloadAfterSync() }
        if let store = environment.secretStore as? KeychainSecretStore {
            keychainMode = try? store.mode()
        }
        refresh()
    }

    /// Reads the core's status and moves to the phase it implies.
    func refresh() {
        guard let core else { return }
        do {
            let status = try core.status()
            self.status = status
            // Unlocked comes first: right after signing in on a new device there is no
            // vault yet, until the first sync brings or creates it. Locked before that, the
            // account is still here, so unlocking is the way on and not signing in again.
            if status.unlocked {
                phase = .unlocked
            } else if status.hasVault || status.signedIn {
                phase = .locked
            } else {
                phase = .welcome
            }
        } catch {
            phase = .unavailable(error.displayMessage)
        }
    }

    var isLocked: Bool { phase != .unlocked }

    /// Signed in on a new device, before the first sync. Items go into a vault, so nothing
    /// can be saved yet, and a sync that doesn't finish leaves this state in place.
    var awaitingFirstVault: Bool { phase == .unlocked && status?.hasVault == false }

    // MARK: Vault

    func createLocalVault() async throws {
        guard let core else { return }
        try await core.createLocalVault()
        await didUnlock()
    }

    func unlock() async {
        guard let core, !unlockInProgress else { return }
        unlockInProgress = true
        defer { unlockInProgress = false }
        unlockError = nil
        keyIsMissing = false
        do {
            try await core.unlock()
            await didUnlock()
        } catch CoreError.NotInitialized {
            keyIsMissing = true
            unlockError = "The key for this vault is not in the Keychain on this Mac."
        } catch CoreError.SecretStore(KeychainSecretStore.cancelledReason) {
            // Dismissing Touch ID is an answer, and the Unlock button is still there.
        } catch {
            unlockError = error.displayMessage
        }
    }

    /// Everything that follows a successful unlock. Sync is not automatic in the core.
    func didUnlock() async {
        refresh()
        // This can fail on a new device, which has no vault until the sync below.
        try? vault.reload()
        autoLock.markActive()
        await syncAfterAuthentication()
        refresh()
    }

    /// Syncs once and goes live, if this device has an account.
    func syncAfterAuthentication() async {
        guard status?.signedIn == true else {
            sync.reset()
            await teams.didUnlock()
            return
        }
        await syncNow()
        startLive()
        await teams.didUnlock()
    }

    /// A team key rotated under a sync. Team sync takes the new key, and then items sync
    /// again; at most once a minute, so a server that keeps saying it can't spin this.
    @ObservationIgnored private var lastStaleKeySync: Date?

    private func staleKeySync() {
        let now = Date()
        if let last = lastStaleKeySync, now.timeIntervalSince(last) < 60 { return }
        lastStaleKeySync = now
        Task {
            await teams.sync()
            await syncNow()
        }
    }

    func syncNow() async {
        guard let core else { return }
        sync.begin()
        do {
            let summary = try await core.syncNow()
            sync.record(summary)
            reloadAfterSync()
        } catch {
            if error.isRateLimited {
                sync.postpone()
            } else {
                sync.fail(code: SyncFailure.code(of: error), message: error.displayMessage)
            }
        }
    }

    /// An edit on this device. Live sync sends it, so all that changes here is the count.
    private func localChangeMade() {
        if let status = try? core?.status() {
            self.status = status
        }
    }

    private func startLive() {
        guard let core, let syncBridge else { return }
        core.startLive(delegate: syncBridge)
    }

    private func reloadAfterSync() {
        try? vault.reload()
        if let status = try? core?.status() {
            self.status = status
        }
    }

    /// Drops decrypted data from memory. Open sessions stay connected, behind a cover.
    func lock() {
        guard let core, phase == .unlocked else { return }
        core.lock()
        // Commands can hold secrets, so what was read from servers goes with the lock.
        hostHistory.clear()
        // The core has just emptied any pending change, so its flow has to move on.
        credentialFlow?.vaultLocked()
        // Nobody watches over a locked Mac, so shared sessions end with the lock.
        multiplayer.stopAll(reason: "NetKitty was locked.")
        teams.reset()
        vault.clear()
        sync.reset()
        refresh()
    }

    // MARK: Account

    /// Opens a flow, unless the one on screen holds a change. Its pending object may be all
    /// that can still settle it, and replacing the flow would drop that with nobody deciding.
    func present(_ flow: CredentialFlow) {
        guard credentialFlow?.holdsPendingChange != true else { return }
        credentialFlow = flow
    }

    func signIn(email: String, password: String, secretKey: String?) async throws {
        guard let core else { return }
        try await core.login(
            email: AccountEmail.cleaned(email), password: password, secretKey: secretKey
        )
        await didUnlock()
    }

    func signOut() async throws {
        guard let core else { return }
        defer {
            refresh()
            sync.reset()
            multiplayer.stopAll(reason: "You signed out.")
            teams.reset()
        }
        try await core.logout()
    }

    /// Erases this device's vault, keys and session. Unsynced changes are gone for good.
    func removeVaultFromDevice() async throws {
        guard let core else { return }
        try await core.removeVaultFromDevice()
        forwards.stopAll()
        multiplayer.stopAll(reason: "The vault was removed from this Mac.")
        teams.reset()
        onVaultRemoved?()
        // The log names this vault's hosts, so it goes with them.
        history.clear()
        hostHistory.clear()
        vault.clear()
        sync.reset()
        keyIsMissing = false
        unlockError = nil
        refresh()
    }

    func deleteAccount(password: String) async throws {
        guard let core else { return }
        try await core.deleteAccount(password: password)
        multiplayer.stopAll(reason: "The account was deleted.")
        teams.reset()
        sync.reset()
        refresh()
    }

    /// Leaves the account behind and keeps every item. Registering works after this, with
    /// any address. Signing in to an existing account does not: vaults don't merge.
    func detachFromServer() async throws {
        guard let core else { return }
        try await core.detachFromServer()
        multiplayer.stopAll(reason: "This Mac left the account.")
        teams.reset()
        sync.reset()
        try? vault.reload()
        refresh()
    }

    /// Only for the user's own answer to `CoreError.KdfChanged`: never call this on anything
    /// a server said.
    func acceptKdfChange() throws {
        try core?.acceptKdfChange()
    }

    /// Only for the user's own choice, on a device still holding a key the account dropped.
    func clearSecretKey() throws {
        try core?.clearSecretKey()
        refresh()
    }

    func setServer(url: String, allowInsecure: Bool) async throws -> ServerInfo {
        guard let core else { throw CoreError.NotInitialized }
        let info = try await core.setServerUrl(url: url, allowInsecure: allowInsecure)
        environment.defaults.set(allowInsecure, forKey: DefaultsKey.allowInsecureServer)
        refresh()
        return info
    }
}
