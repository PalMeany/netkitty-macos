import Foundation

/// When to open a dropped session again: after 1, 2, 5, 10 and then every 30 seconds, up to
/// a number of tries. Times come in from outside, so that tests need no clock.
struct ReconnectSchedule: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case idle
        /// Counting down to a try. `attempt` counts from 1.
        case waiting(attempt: Int, until: Date)
        case trying(attempt: Int)
        /// Every try failed. The user can still reconnect by hand.
        case gaveUp(attempts: Int)
    }

    /// Seconds before each try. Tries past the end wait as long as the last.
    static let delays: [TimeInterval] = [1, 2, 5, 10, 30]
    static let defaultMaxAttempts = 8
    /// A session that drops again this soon after a try worked counts as the same outage,
    /// so that a server that lets the shell in and drops it at once is not tried forever.
    static let settleTime: TimeInterval = 15

    let maxAttempts: Int
    private(set) var state: State = .idle
    /// The last try that worked, and when, while it may still be part of the same outage.
    private var lastSuccess: (attempt: Int, at: Date)?

    init(maxAttempts: Int = Self.defaultMaxAttempts) {
        self.maxAttempts = max(1, maxAttempts)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.maxAttempts == rhs.maxAttempts && lhs.state == rhs.state
            && lhs.lastSuccess?.attempt == rhs.lastSuccess?.attempt
            && lhs.lastSuccess?.at == rhs.lastSuccess?.at
    }

    static func delay(beforeAttempt attempt: Int) -> TimeInterval {
        delays[min(max(attempt, 1), delays.count) - 1]
    }

    var isActive: Bool {
        switch state {
        case .waiting, .trying: true
        case .idle, .gaveUp: false
        }
    }

    /// The connection dropped: start counting down to the first try.
    mutating func dropped(at now: Date) {
        guard state == .idle else { return }
        var next = 1
        if let lastSuccess, now.timeIntervalSince(lastSuccess.at) < Self.settleTime {
            next = lastSuccess.attempt + 1
        }
        lastSuccess = nil
        schedule(next, from: now)
    }

    /// Starts the try whose time has come. Returns true when the caller should connect.
    mutating func beginIfDue(at now: Date) -> Bool {
        guard case .waiting(let attempt, let until) = state, now >= until else { return false }
        state = .trying(attempt: attempt)
        return true
    }

    /// Reconnect Now: skips the rest of the countdown.
    mutating func beginNow() -> Bool {
        guard case .waiting(let attempt, _) = state else { return false }
        state = .trying(attempt: attempt)
        return true
    }

    /// The try failed: wait for the next one, or give up after the last.
    mutating func attemptFailed(at now: Date) {
        guard case .trying(let attempt) = state else { return }
        if attempt >= maxAttempts {
            state = .gaveUp(attempts: attempt)
        } else {
            schedule(attempt + 1, from: now)
        }
    }

    mutating func succeeded(at now: Date) {
        if case .trying(let attempt) = state {
            lastSuccess = (attempt, now)
        }
        state = .idle
    }

    /// The user stopped it, disconnected or reconnected by hand.
    mutating func cancel() {
        state = .idle
        lastSuccess = nil
    }

    /// Whole seconds left before the next try, rounded up, while counting down.
    func secondsLeft(at now: Date) -> Int? {
        guard case .waiting(_, let until) = state else { return nil }
        return max(0, Int(until.timeIntervalSince(now).rounded(.up)))
    }

    private mutating func schedule(_ attempt: Int, from now: Date) {
        guard attempt <= maxAttempts else {
            state = .gaveUp(attempts: attempt - 1)
            return
        }
        state = .waiting(attempt: attempt, until: now.addingTimeInterval(Self.delay(beforeAttempt: attempt)))
    }
}
