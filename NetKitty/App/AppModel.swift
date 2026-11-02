import Foundation
import Observation

/// The recovery code and optional secret key, shown once.
struct IssuedSecrets: Identifiable {
    let id = UUID()
    var recoveryCode: String?
    var secretKey: String?
    var verificationPending = false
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
    /// True while the vault's key is missing from the Keychain.
    private(set) var keyIsMissing = false
    /// Shown above everything until the user confirms they were saved.
    var issuedSecrets: IssuedSecrets?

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
        } catch {
            phase = .unavailable(error.displayMessage)
        }
    }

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
            if !status.hasVault {
                phase = .welcome
            } else if status.unlocked {
                phase = .unlocked
            } else {
                phase = .locked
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
        } catch {
            unlockError = error.displayMessage
        }
    }

    /// Everything that follows a successful unlock. Sync is not automatic in the core.
    func didUnlock() async {
        refresh()
        do {
            try vault.reload()
        } catch {
            unlockError = error.displayMessage
        }
        autoLock.markActive()
        await syncAfterAuthentication()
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
            sync.fail(error.displayMessage)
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
        vault.clear()
        sync.reset()
        issuedSecrets = nil
        refresh()
    }

    // MARK: Account

    func register(
        email: String, password: String, security: AccountSecurity, inviteCode: String?
    ) async throws {
        guard let core else { return }
        let issued = try await core.register(
            email: email, password: password, security: security, inviteCode: inviteCode
        )
        issuedSecrets = IssuedSecrets(
            recoveryCode: issued.recoveryCode, secretKey: issued.secretKey,
            verificationPending: issued.verificationPending
        )
        refresh()
        if issued.verificationPending {
            // Nothing can sync until the address is confirmed and the user signs in.
            try? vault.reload()
        } else {
            await didUnlock()
        }
    }

    func signIn(email: String, password: String, secretKey: String?) async throws {
        guard let core else { return }
        try await core.login(email: email, password: password, secretKey: secretKey)
        await didUnlock()
    }

    func signOut() async throws {
        guard let core else { return }
        defer {
            refresh()
            sync.reset()
        }
        try await core.logout()
    }

    /// Erases this device's vault, keys and session. Unsynced changes are gone for good.
    func removeVaultFromDevice() async throws {
        guard let core else { return }
        try await core.removeVaultFromDevice()
        vault.clear()
        sync.reset()
        keyIsMissing = false
        unlockError = nil
        refresh()
    }

    func deleteAccount(password: String) async throws {
        guard let core else { return }
        try await core.deleteAccount(password: password)
        sync.reset()
        refresh()
    }

    func changePassword(
        current: String, new: String, security: AccountSecurity
    ) async throws {
        guard let core else { return }
        if let secretKey = try await core.changePassword(
            currentPassword: current, newPassword: new, security: security
        ) {
            issuedSecrets = IssuedSecrets(recoveryCode: nil, secretKey: secretKey)
        }
    }

    func setServer(url: String, allowInsecure: Bool) async throws -> ServerInfo {
        guard let core else { throw CoreError.NotInitialized }
        let info = try await core.setServerUrl(url: url, allowInsecure: allowInsecure)
        environment.defaults.set(allowInsecure, forKey: DefaultsKey.allowInsecureServer)
        refresh()
        return info
    }
}
