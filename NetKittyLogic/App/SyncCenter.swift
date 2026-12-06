import Foundation
import Observation

/// What sync is doing, and anything the user has to know about it.
@MainActor
@Observable
final class SyncCenter {
    /// A report showed the server replaying or altering data. It stays until dismissed,
    /// across launches, because a later clean sync does not undo it.
    struct IntegrityWarning: Equatable {
        var replays: UInt64
        var tampered: UInt64
        /// Rows too broken to tell which item they were for.
        var unreadableRows: UInt64 = 0
        /// Vaults the server listed that could not be read.
        var vaultsRefused: UInt64 = 0
    }

    private(set) var isSyncing = false
    private(set) var liveState: LiveState?
    private(set) var lastSyncedAt: Date?
    private(set) var lastError: String?
    /// The server asked this device to slow down. That is not a failure, and sync comes back
    /// by itself.
    private(set) var isPostponed = false
    /// The server ended this device's session, and the last sync said so. Signing in may not
    /// be possible any more, if the account is gone, so this is what offers a way out.
    private(set) var sessionEnded = false
    private(set) var lastSummary: SyncSummary?
    private(set) var integrityWarning: IntegrityWarning?

    private let defaults: PreferenceStore
    /// A sync failed because a team key rotated. Team sync takes the new key, then items
    /// sync again.
    @ObservationIgnored var onStaleKey: (() -> Void)?

    init(defaults: PreferenceStore) {
        self.defaults = defaults
        let warning = IntegrityWarning(
            replays: UInt64(defaults.integer(forKey: DefaultsKey.integrityReplays)),
            tampered: UInt64(defaults.integer(forKey: DefaultsKey.integrityTampered)),
            unreadableRows: UInt64(defaults.integer(forKey: DefaultsKey.integrityUnreadableRows)),
            vaultsRefused: UInt64(defaults.integer(forKey: DefaultsKey.integrityVaultsRefused))
        )
        if warning != IntegrityWarning(replays: 0, tampered: 0) {
            integrityWarning = warning
        }
    }

    func begin() {
        isSyncing = true
    }

    func record(_ summary: SyncSummary) {
        isSyncing = false
        lastSummary = summary
        lastSyncedAt = Date()
        lastError = nil
        sessionEnded = false
        // A rate limit comes through here: what finished is stored, and the rest follows.
        isPostponed = summary.rateLimited
        if summary.replaysRefused > 0 || summary.tamperedRefused > 0
            || summary.unreadableRows > 0 || summary.vaultsRefused > 0
        {
            var warning = integrityWarning ?? IntegrityWarning(replays: 0, tampered: 0)
            warning.replays += summary.replaysRefused
            warning.tampered += summary.tamperedRefused
            // These two come back on every sync, so adding them up would only inflate them.
            warning.unreadableRows = max(warning.unreadableRows, summary.unreadableRows)
            warning.vaultsRefused = max(warning.vaultsRefused, summary.vaultsRefused)
            integrityWarning = warning
            defaults.set(Int(warning.replays), forKey: DefaultsKey.integrityReplays)
            defaults.set(Int(warning.tampered), forKey: DefaultsKey.integrityTampered)
            defaults.set(Int(warning.unreadableRows), forKey: DefaultsKey.integrityUnreadableRows)
            defaults.set(Int(warning.vaultsRefused), forKey: DefaultsKey.integrityVaultsRefused)
        }
    }

    func fail(code: String, message: String) {
        isSyncing = false
        isPostponed = false
        sessionEnded = SyncFailure.endsSession(code)
        lastError = message
        if code == TeamsSupport.staleKeyCode { onStaleKey?() }
    }

    /// A rate limit thrown by a call. Whatever was showing is out of date, and this is
    /// nothing to alarm about.
    func postpone() {
        isSyncing = false
        isPostponed = true
        lastError = nil
    }

    func setLive(_ state: LiveState) {
        liveState = state
    }

    func dismissIntegrityWarning() {
        integrityWarning = nil
        defaults.removeObject(forKey: DefaultsKey.integrityReplays)
        defaults.removeObject(forKey: DefaultsKey.integrityTampered)
        defaults.removeObject(forKey: DefaultsKey.integrityUnreadableRows)
        defaults.removeObject(forKey: DefaultsKey.integrityVaultsRefused)
    }

    /// Forgets what only made sense while unlocked. The integrity warning stays.
    func reset() {
        isSyncing = false
        liveState = nil
        lastError = nil
        isPostponed = false
        sessionEnded = false
        lastSummary = nil
    }

    /// One line for the sidebar, or nil when something else explains the state.
    var problems: [String] {
        guard let summary = lastSummary else { return [] }
        var lines: [String] = []
        if summary.quotaExceeded {
            lines.append("The account is full. Some changes are waiting to upload.")
        }
        if summary.oversized > 0 {
            lines.append("\(summary.oversized) items are too large for this server.")
        }
        if summary.rejected > 0 {
            lines.append("The server refused \(summary.rejected) items. They are still pending.")
        }
        return lines
    }
}

/// The `code` values of a failed sync that the app acts on.
enum SyncFailure {
    /// The core says this for as long as it runs, once the server ended the session.
    static let sessionExpired = "session_expired"
    /// The same session after a restart: the core no longer knows why there are no tokens.
    static let notSignedIn = "not_signed_in"

    static func endsSession(_ code: String) -> Bool {
        code == sessionExpired || code == notSignedIn
    }

    /// The same names, for an error thrown by a call.
    static func code(of error: Error) -> String {
        switch error as? CoreError {
        case .SessionExpired: sessionExpired
        case .NotSignedIn: notSignedIn
        case .Server(_, let code, _, _): code
        default: ""
        }
    }
}

/// `SyncDelegate`, called on a core thread.
final class SyncBridge: SyncDelegate, Sendable {
    private let center: SyncCenter
    private let changed: @MainActor @Sendable () -> Void

    init(center: SyncCenter, changed: @escaping @MainActor @Sendable () -> Void) {
        self.center = center
        self.changed = changed
    }

    func onSynced(summary: SyncSummary) {
        Task { @MainActor [center, changed] in
            center.record(summary)
            changed()
        }
    }

    func onSyncFailed(code: String, message: String) {
        Task { @MainActor [center] in center.fail(code: code, message: message) }
    }

    func onLiveState(state: LiveState) {
        Task { @MainActor [center] in center.setLive(state) }
    }
}
