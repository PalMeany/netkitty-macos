import Foundation
import XCTest

@testable import NetKittyLogic

final class ConnectionLogTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000)

    func testASuccessfulAttemptWalksEveryStage() {
        var log = ConnectionLog()
        log.begin(target: "10.0.0.5:2222", now: now)
        XCTAssertEqual(log.stage, .connecting)
        XCTAssertEqual(log.entries.first?.text, "Starting a new connection to 10.0.0.5:2222")
        log.newHostKey(fingerprint: "SHA256:abc", now: now)
        XCTAssertEqual(log.stage, .verifying)
        log.hostKeyAnswered(trusted: true, now: now)
        log.authPrompt(asking: "a password", now: now)
        XCTAssertEqual(log.stage, .authenticating)
        log.connected(now: now)
        log.opening("a shell", now: now)
        XCTAssertEqual(log.stage, .opening)
        log.opened("The shell", now: now)
        XCTAssertEqual(log.stage, .done)
        XCTAssertFalse(log.failed)
        XCTAssertEqual(log.entries.map(\.kind), [.info, .waiting, .success, .waiting, .success, .info, .success])
        XCTAssertEqual(log.entries.map(\.id), Array(0..<7))
    }

    func testTheStageNeverGoesBack() {
        var log = ConnectionLog()
        log.begin(target: nil, now: now)
        log.connected(now: now)
        log.newHostKey(fingerprint: "SHA256:late", now: now)
        XCTAssertEqual(log.stage, .opening)
        XCTAssertEqual(log.entries.first?.text, "Starting a new connection")
    }

    func testAFailureKeepsTheStageItReached() {
        var log = ConnectionLog()
        log.begin(target: "host", now: now)
        log.authPrompt(asking: "a password", now: now)
        log.fail("Permission denied", now: now)
        XCTAssertTrue(log.failed)
        XCTAssertEqual(log.stage, .authenticating)
        XCTAssertEqual(log.entries.last, ConnectionLog.Entry(id: 2, date: now, kind: .failure, text: "Permission denied"))
    }

    func testANewAttemptStartsAFreshLog() {
        var log = ConnectionLog()
        log.begin(target: "host", now: now)
        log.fail("Timed out", now: now)
        log.begin(target: "host", now: now)
        XCTAssertFalse(log.failed)
        XCTAssertEqual(log.stage, .connecting)
        XCTAssertEqual(log.entries.count, 1)
    }

    func testTheLogIsCapped() {
        var log = ConnectionLog()
        log.begin(target: nil, now: now)
        for _ in 0..<(ConnectionLog.limit + 10) { log.cancelled(now: now) }
        XCTAssertEqual(log.entries.count, ConnectionLog.limit)
        XCTAssertEqual(log.entries.last?.id, ConnectionLog.limit + 10)
    }

    func testPlainTextHasATimeAndMarkPerLine() {
        var log = ConnectionLog()
        log.begin(target: "host:2222", now: now)
        log.fail("Permission denied", now: now + 61)
        XCTAssertEqual(
            log.plainText(timeZone: TimeZone(identifier: "UTC")!),
            "00:16:40   Starting a new connection to host:2222\n00:17:41 ✗ Permission denied")
    }
}
