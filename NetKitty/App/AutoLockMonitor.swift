import AppKit

/// Tells `AutoLock` what only AppKit can see: activity in this app, sleep and the screen lock.
@MainActor
final class AutoLockMonitor {
    private let autoLock: AutoLock
    private var observers: [NSObjectProtocol] = []
    private var monitor: Any?
    private var timer: Timer?

    init(autoLock: AutoLock) {
        self.autoLock = autoLock
    }

    func install() {
        guard monitor == nil else { return }
        let autoLock = self.autoLock
        let events: NSEvent.EventTypeMask = [
            .keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel, .mouseMoved,
        ]
        monitor = NSEvent.addLocalMonitorForEvents(matching: events) { event in
            MainActor.assumeIsolated { autoLock.markActive() }
            return event
        }
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { _ in
            MainActor.assumeIsolated { autoLock.tick() }
        }
        let wentAway: @Sendable (Notification) -> Void = { _ in
            MainActor.assumeIsolated { autoLock.machineWentAway() }
        }
        observers.append(
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.willSleepNotification, object: nil, queue: .main,
                using: wentAway
            ))
        observers.append(
            DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main,
                using: wentAway
            ))
    }
}
