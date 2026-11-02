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
    let terminalSettings: TerminalSettings
    let autoLock: AutoLock
    private(set) var unlockInProgress = false
    private var syncBridge: SyncBridge?

    /// What the bottom of Settings says about where secrets are kept.
    private(set) var keychainMode: KeychainSecretStore.Mode?

    /// How long edits settle before they go to the server. Live sync only brings changes in,
    /// so nothing else would send them until the next unlock.
    @ObservationIgnored var pushDelay: Duration = .seconds(2)
    @ObservationIgnored private var pushTask: Task<Void, Never>?
    /// Sessions have to end when their vault leaves this Mac. The windows live in the app.
    @ObservationIgnored var onVaultRemoved: (() -> Void)?
    #if DEBUG
        /// Sent to the first shell, for a scripted run. See `DebugSeed`.
        private(set) var firstCommand: String?
    #endif

    init(environment: AppEnvironment) {
        self.environment = environment
        vault = VaultModel()
        sync = SyncCenter(defaults: environment.defaults)
        pool = ConnectionPool()
        forwards = ForwardsModel()
        terminalSettings = TerminalSettings(defaults: environment.defaults)
        autoLock = AutoLock(defaults: environment.defaults)
        forwards.pool = pool
        pool.vault = vault
        autoLock.onLock = { [weak self] in self?.lock() }
        vault.onLocalChange = { [weak self] in self?.localChangeMade() }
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
            // vault yet, until the first sync pulls it.
            if status.unlocked {
                phase = .unlocked
            } else if status.hasVault {
                phase = .locked
            } else {
                phase = .welcome
            }
        } catch {
            phase = .unavailable(error.displayMessage)
        }
    }

    var isLocked: Bool { phase != .unlocked }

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
            return
        }
        await syncNow()
        startLive()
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
                scheduleSync(after: .seconds(error.retryAfterSeconds ?? 30))
            } else {
                sync.fail(error.displayMessage)
            }
        }
    }

    /// An edit on this device. Its status changes at once, and it syncs when it settles.
    private func localChangeMade() {
        if let status = try? core?.status() {
            self.status = status
        }
        scheduleSync(after: pushDelay)
    }

    private func scheduleSync(after delay: Duration) {
        guard status?.signedIn == true else { return }
        pushTask?.cancel()
        pushTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled, self.phase == .unlocked else { return }
            // One already running may have read the vault before this edit.
            while self.sync.isSyncing, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
            }
            guard !Task.isCancelled else { return }
            await self.syncNow()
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
        pushTask?.cancel()
        core.lock()
        vault.clear()
        sync.reset()
        refresh()
    }

    // MARK: Account

    func signIn(email: String, password: String, secretKey: String?) async throws {
        guard let core else { return }
        try await core.login(
            email: AccountEmail.cleaned(email), password: password, secretKey: secretKey
        )
        await didUnlock()
    }

    func signOut() async throws {
        guard let core else { return }
        pushTask?.cancel()
        defer {
            refresh()
            sync.reset()
        }
        try await core.logout()
    }

    /// Erases this device's vault, keys and session. Unsynced changes are gone for good.
    func removeVaultFromDevice() async throws {
        guard let core else { return }
        pushTask?.cancel()
        try await core.removeVaultFromDevice()
        forwards.stopAll()
        onVaultRemoved?()
        vault.clear()
        sync.reset()
        keyIsMissing = false
        unlockError = nil
        refresh()
    }

    func deleteAccount(password: String) async throws {
        guard let core else { return }
        pushTask?.cancel()
        try await core.deleteAccount(password: password)
        sync.reset()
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
