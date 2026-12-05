import XCTest

@testable import NetKittyLogic

final class ReconnectScheduleTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000)

    func testBacksOffThenGivesUp() {
        var schedule = ReconnectSchedule(maxAttempts: 7)
        var now = start
        schedule.dropped(at: now)
        var waits: [TimeInterval] = []
        while case .waiting(_, let until) = schedule.state {
            waits.append(until.timeIntervalSince(now))
            XCTAssertFalse(schedule.beginIfDue(at: until.addingTimeInterval(-0.01)))
            now = until
            XCTAssertTrue(schedule.beginIfDue(at: now))
            schedule.attemptFailed(at: now)
        }
        XCTAssertEqual(waits, [1, 2, 5, 10, 30, 30, 30])
        XCTAssertEqual(schedule.state, .gaveUp(attempts: 7))
        XCTAssertFalse(schedule.isActive)
    }

    func testCountdownRoundsUp() {
        var schedule = ReconnectSchedule()
        schedule.dropped(at: start)
        XCTAssertEqual(schedule.secondsLeft(at: start), 1)
        _ = schedule.beginNow()
        schedule.attemptFailed(at: start)
        XCTAssertEqual(schedule.secondsLeft(at: start), 2)
        XCTAssertEqual(schedule.secondsLeft(at: start.addingTimeInterval(0.4)), 2)
        XCTAssertEqual(schedule.secondsLeft(at: start.addingTimeInterval(1.2)), 1)
        XCTAssertEqual(schedule.secondsLeft(at: start.addingTimeInterval(9)), 0)
    }

    func testReconnectNowSkipsTheWaitAndCancelStops() {
        var schedule = ReconnectSchedule()
        XCTAssertFalse(schedule.beginNow(), "Nothing to start before a drop")
        schedule.dropped(at: start)
        XCTAssertTrue(schedule.beginNow())
        XCTAssertEqual(schedule.state, .trying(attempt: 1))
        schedule.cancel()
        XCTAssertEqual(schedule.state, .idle)
        XCTAssertNil(schedule.secondsLeft(at: start))
    }

    func testADropSoonAfterSuccessContinuesTheSameOutage() {
        var schedule = ReconnectSchedule(maxAttempts: 3)
        schedule.dropped(at: start)
        _ = schedule.beginNow()
        schedule.attemptFailed(at: start)
        _ = schedule.beginNow()
        schedule.succeeded(at: start)
        XCTAssertEqual(schedule.state, .idle)

        // Dropped again a moment later: the third and last try, not the first.
        schedule.dropped(at: start.addingTimeInterval(2))
        guard case .waiting(let attempt, _) = schedule.state else { return XCTFail() }
        XCTAssertEqual(attempt, 3)
        _ = schedule.beginNow()
        schedule.succeeded(at: start.addingTimeInterval(3))
        schedule.dropped(at: start.addingTimeInterval(4))
        XCTAssertEqual(schedule.state, .gaveUp(attempts: 3))

        // A session that stayed up for a while starts over.
        var settled = ReconnectSchedule(maxAttempts: 3)
        settled.dropped(at: start)
        _ = settled.beginNow()
        settled.succeeded(at: start)
        settled.dropped(at: start.addingTimeInterval(ReconnectSchedule.settleTime + 1))
        guard case .waiting(let first, _) = settled.state else { return XCTFail() }
        XCTAssertEqual(first, 1)
    }

    func testOnlyAnIdleScheduleStartsOnADrop() {
        var schedule = ReconnectSchedule()
        schedule.dropped(at: start)
        let waiting = schedule.state
        schedule.dropped(at: start.addingTimeInterval(5))
        XCTAssertEqual(schedule.state, waiting)
    }
}

@MainActor
final class TerminalBehaviorTests: XCTestCase {
    private var clock = Date(timeIntervalSinceReferenceDate: 5_000)

    /// A remote tab with no vault behind it: every try fails at once, with no network.
    private func droppedSession(autoReconnect: Bool = true) -> TerminalSessionModel {
        let model = TerminalSessionModel(
            hostId: "host", hostLabel: "web-1", pool: ConnectionPool(), screen: RecordingScreen()
        )
        model.autoReconnect = autoReconnect
        model.now = { [unowned self] in clock }
        model.setPhaseForRendering(.lost)
        model.connectionDropped()
        return model
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    func testADropCountsDownAndAFailedTryWaitsForTheNext() async {
        let model = droppedSession()
        XCTAssertEqual(model.reconnectSecondsLeft, 1)
        XCTAssertTrue(model.reconnectSchedule.isActive)

        clock += 1
        model.tickReconnect()
        await waitUntil { model.reconnectSecondsLeft != nil }
        // The try failed, and the terminal stays on screen with the next countdown.
        XCTAssertEqual(model.phase, .lost)
        XCTAssertEqual(model.reconnectError, "The vault is not available.")
        XCTAssertEqual(model.reconnectSecondsLeft, 2)
        guard case .waiting(let attempt, _) = model.reconnectSchedule.state else { return XCTFail() }
        XCTAssertEqual(attempt, 2)
        model.close()
    }

    func testCancelStopsAndDisconnectNeverReconnects() async {
        let model = droppedSession()
        model.cancelAutoReconnect()
        XCTAssertNil(model.reconnectSecondsLeft)
        XCTAssertEqual(model.reconnectSchedule.state, .idle)
        XCTAssertEqual(model.phase, .lost)

        let other = droppedSession()
        other.disconnect()
        XCTAssertEqual(other.reconnectSchedule.state, .idle)
        XCTAssertEqual(other.phase, .ended(exitStatus: nil))
        // A session the user ended does not count as dropped.
        other.connectionDropped()
        XCTAssertEqual(other.reconnectSchedule.state, .idle)
        model.close()
        other.close()
    }

    func testOffInSettingsLeavesTheSessionDropped() {
        let model = droppedSession(autoReconnect: false)
        XCTAssertEqual(model.reconnectSchedule.state, .idle)
        XCTAssertNil(model.reconnectSecondsLeft)
        model.close()
    }

    func testGivesUpAfterTheLastTry() async {
        let model = droppedSession()
        for _ in 0..<ReconnectSchedule.defaultMaxAttempts {
            model.reconnectNow()
            await waitUntil { !model.reconnectSchedule.isActive || model.reconnectSecondsLeft != nil }
        }
        // The last failure is shown on the connection screen, with its log.
        XCTAssertEqual(
            model.reconnectSchedule.state, .gaveUp(attempts: ReconnectSchedule.defaultMaxAttempts))
        XCTAssertEqual(model.phase, .failed("The vault is not available."))
        model.close()
    }

    func testALocalShellThatEndsIsNotReconnected() async {
        let model = TerminalSessionModel(
            local: IdleShell(), label: "Local", pool: ConnectionPool(), screen: RecordingScreen()
        )
        model.autoReconnect = true
        model.setPhaseForRendering(.lost)
        model.connectionDropped()
        XCTAssertEqual(model.reconnectSchedule.state, .idle)
    }

    func testBellMarksATabOutOfSightUntilShown() {
        let model = TerminalSessionModel(
            hostId: "host", hostLabel: "web-1", pool: ConnectionPool(), screen: RecordingScreen()
        )
        XCTAssertFalse(model.bellRang(.none, shown: false))
        XCTAssertFalse(model.bellBadge, "No bell, no badge")
        XCTAssertTrue(model.bellRang(.sound, shown: true))
        XCTAssertFalse(model.bellBadge, "A tab on screen needs no badge")
        XCTAssertTrue(model.bellRang(.visual, shown: false))
        XCTAssertTrue(model.bellBadge)
        model.bellSeen()
        XCTAssertFalse(model.bellBadge)
    }

    func testSettingsPersistAndRejectUnknownValues() {
        let defaults = MemoryPreferences()
        let settings = TerminalSettings(defaults: defaults)
        XCTAssertEqual(settings.cursorShape, .block)
        XCTAssertTrue(settings.cursorBlink)
        XCTAssertEqual(settings.bell, .sound)
        XCTAssertFalse(settings.selectToCopy)
        XCTAssertFalse(settings.boldIsBright)
        XCTAssertTrue(settings.autoReconnect)
        XCTAssertEqual(settings.terminalType, "xterm-256color")

        let before = settings.signature
        settings.cursorShape = .bar
        settings.cursorBlink = false
        settings.bell = .visual
        settings.selectToCopy = true
        settings.boldIsBright = true
        settings.autoReconnect = false
        settings.terminalType = "vt100"
        XCTAssertNotEqual(settings.signature, before)

        let again = TerminalSettings(defaults: defaults)
        XCTAssertEqual(again.cursorShape, .bar)
        XCTAssertFalse(again.cursorBlink)
        XCTAssertEqual(again.bell, .visual)
        XCTAssertTrue(again.selectToCopy)
        XCTAssertTrue(again.boldIsBright)
        XCTAssertFalse(again.autoReconnect)
        XCTAssertEqual(again.terminalType, "vt100")
        XCTAssertEqual(again.signature, settings.signature)

        defaults.set("dumb", forKey: DefaultsKey.terminalType)
        defaults.set("triangle", forKey: DefaultsKey.terminalCursorShape)
        defaults.set("siren", forKey: DefaultsKey.terminalBell)
        let odd = TerminalSettings(defaults: defaults)
        XCTAssertEqual(odd.terminalType, TerminalSettings.defaultTerminalType)
        XCTAssertEqual(odd.cursorShape, .block)
        XCTAssertEqual(odd.bell, .sound)
    }
}

@MainActor
private final class IdleShell: LocalShell {
    func start(
        cols: Int, rows: Int, output: @escaping ([UInt8]) -> Void,
        exited: @escaping (Int32?) -> Void
    ) -> String? { nil }
    func write(_ bytes: [UInt8]) {}
    func resize(cols: Int, rows: Int) {}
    func terminate() {}
}
