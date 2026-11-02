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
    }

    private(set) var isSyncing = false
    private(set) var liveState: LiveState?
    private(set) var lastSyncedAt: Date?
    private(set) var lastError: String?
    /// The server asked this device to slow down. That is not a failure, and sync comes back
    /// by itself.
    private(set) var isPostponed = false
    private(set) var lastSummary: SyncSummary?
    private(set) var integrityWarning: IntegrityWarning?

    private let defaults: PreferenceStore

    init(defaults: PreferenceStore) {
        self.defaults = defaults
        let replays = UInt64(defaults.integer(forKey: DefaultsKey.integrityReplays))
        let tampered = UInt64(defaults.integer(forKey: DefaultsKey.integrityTampered))
        if replays > 0 || tampered > 0 {
            integrityWarning = IntegrityWarning(replays: replays, tampered: tampered)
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
        isPostponed = false
        if summary.replaysRefused > 0 || summary.tamperedRefused > 0 {
            var warning = integrityWarning ?? IntegrityWarning(replays: 0, tampered: 0)
            warning.replays += summary.replaysRefused
            warning.tampered += summary.tamperedRefused
            integrityWarning = warning
            defaults.set(Int(warning.replays), forKey: DefaultsKey.integrityReplays)
            defaults.set(Int(warning.tampered), forKey: DefaultsKey.integrityTampered)
        }
    }

    func fail(_ message: String) {
        isSyncing = false
        // Live sync reports its failures as text, so this is all there is to go on.
        if message.contains("server error 429") {
            postpone()
            return
        }
        lastError = message
    }

    /// A rate limit. Whatever was showing is out of date, and this is nothing to alarm about.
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
    }

    /// Forgets what only made sense while unlocked. The integrity warning stays.
    func reset() {
        isSyncing = false
        liveState = nil
        lastError = nil
        isPostponed = false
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

    func onSyncFailed(message: String) {
        Task { @MainActor [center] in center.fail(message) }
    }

    func onLiveState(state: LiveState) {
        Task { @MainActor [center] in center.setLive(state) }
    }
}
