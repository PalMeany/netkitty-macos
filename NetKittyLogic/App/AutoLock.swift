import Foundation
import Observation

/// Locks after idle, on sleep and when the screen locks. `AutoLockMonitor` in the app feeds
/// this with the events that only AppKit can see.
@MainActor
@Observable
final class AutoLock {
    static let choices: [(minutes: Int, title: String)] = [
        (1, "1 minute"), (5, "5 minutes"), (15, "15 minutes"), (30, "30 minutes"),
        (60, "1 hour"), (0, "Never"),
    ]

    /// How long past the idle limit a credential change on screen can hold off the lock.
    static let maxHold: TimeInterval = 15 * 60

    var minutes: Int {
        didSet { defaults.set(minutes, forKey: DefaultsKey.autoLockMinutes) }
    }
    var lockOnSleep: Bool {
        didSet { defaults.set(lockOnSleep, forKey: DefaultsKey.lockOnSleep) }
    }

    @ObservationIgnored var onLock: (() -> Void)?
    /// True while locking would throw away work the user can't get back. An idle lock waits
    /// for that, but only for `maxHold`: what is on screen may be a secret.
    @ObservationIgnored var holdsIdleLock: (() -> Bool)?
    @ObservationIgnored private var lastActivity = Date()
    @ObservationIgnored private let defaults: PreferenceStore

    init(defaults: PreferenceStore) {
        self.defaults = defaults
        minutes = defaults.object(forKey: DefaultsKey.autoLockMinutes) as? Int ?? 15
        lockOnSleep = defaults.object(forKey: DefaultsKey.lockOnSleep) as? Bool ?? true
    }

    func markActive() {
        lastActivity = Date()
    }

    /// True once `minutes` have passed since the last activity at `now`.
    func isIdle(at now: Date) -> Bool {
        minutes > 0 && now.timeIntervalSince(lastActivity) >= TimeInterval(minutes * 60)
    }

    /// The idle timer's tick.
    func tick(at now: Date = Date()) {
        guard isIdle(at: now) else { return }
        let held = now.timeIntervalSince(lastActivity) - TimeInterval(minutes * 60)
        if held < Self.maxHold, holdsIdleLock?() == true { return }
        onLock?()
    }

    /// The Mac went to sleep, or its screen locked.
    func machineWentAway() {
        if lockOnSleep { onLock?() }
    }
}
