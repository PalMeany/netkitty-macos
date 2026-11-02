import AppKit
import Observation

/// Locks after idle, on sleep and when the screen locks.
@MainActor
@Observable
final class AutoLock {
    static let choices: [(minutes: Int, title: String)] = [
        (1, "1 minute"), (5, "5 minutes"), (15, "15 minutes"), (30, "30 minutes"),
        (60, "1 hour"), (0, "Never"),
    ]

    var minutes: Int {
        didSet { defaults.set(minutes, forKey: DefaultsKey.autoLockMinutes) }
    }
    var lockOnSleep: Bool {
        didSet { defaults.set(lockOnSleep, forKey: DefaultsKey.lockOnSleep) }
    }

    @ObservationIgnored var onLock: (() -> Void)?
    @ObservationIgnored private var lastActivity = Date()
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var timer: Timer?

    init(defaults: UserDefaults) {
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

    func install() {
        guard monitor == nil else { return }
        let events: NSEvent.EventTypeMask = [
            .keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel, .mouseMoved,
        ]
        monitor = NSEvent.addLocalMonitorForEvents(matching: events) { event in
            MainActor.assumeIsolated { self.markActive() }
            return event
        }
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { _ in
            MainActor.assumeIsolated {
                if self.isIdle(at: Date()) { self.onLock?() }
            }
        }
        let center = NSWorkspace.shared.notificationCenter
        observers.append(
            center.addObserver(
                forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    if self.lockOnSleep { self.onLock?() }
                }
            })
        observers.append(
            DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    if self.lockOnSleep { self.onLock?() }
                }
            })
    }
}
