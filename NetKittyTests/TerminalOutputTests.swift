import Foundation
import XCTest

@testable import NetKittyLogic

final class TerminalOutputQueueTests: XCTestCase {
    func testKeepsOrderAcrossSplitChunks() {
        let queue = TerminalOutputQueue(capacity: 100)
        queue.push([1, 2, 3])
        queue.push([4, 5])
        XCTAssertEqual(queue.pop(limit: 2), [1, 2])
        XCTAssertEqual(queue.pop(limit: 2), [3, 4])
        XCTAssertEqual(queue.pop(limit: 10), [5])
        XCTAssertEqual(queue.pop(limit: 10), [])
        XCTAssertTrue(queue.isEmpty)
    }

    func testPushBlocksWhenFullUntilDrained() {
        let queue = TerminalOutputQueue(capacity: 10)
        queue.push(Array(repeating: 1, count: 10))
        let pushed = expectation(description: "the second push got through")
        let blockedLongEnough = expectation(description: "still blocked")
        blockedLongEnough.isInverted = true
        DispatchQueue.global().async {
            queue.push([2])
            pushed.fulfill()
            blockedLongEnough.fulfill()
        }
        wait(for: [blockedLongEnough], timeout: 0.2)
        _ = queue.pop(limit: 5)
        wait(for: [pushed], timeout: 2)
    }

    func testOversizedChunkCannotDeadlock() {
        let queue = TerminalOutputQueue(capacity: 10)
        let pushed = expectation(description: "pushed")
        DispatchQueue.global().async {
            queue.push(Array(repeating: 1, count: 100))
            pushed.fulfill()
        }
        wait(for: [pushed], timeout: 2)
        XCTAssertEqual(queue.pop(limit: 1000).count, 100)
    }

    func testCloseReleasesABlockedProducer() {
        let queue = TerminalOutputQueue(capacity: 1)
        queue.push([1])
        let released = expectation(description: "released")
        DispatchQueue.global().async {
            XCTAssertFalse(queue.push([2]), "bytes after close are dropped")
            released.fulfill()
        }
        Thread.sleep(forTimeInterval: 0.05)
        queue.close()
        wait(for: [released], timeout: 2)
    }

    func testMemoryStaysBoundedUnderAFlood() {
        let queue = TerminalOutputQueue(capacity: 4096)
        let chunks = 2000
        let done = expectation(description: "producer finished")
        DispatchQueue.global().async {
            for _ in 0..<chunks {
                queue.push(Array(repeating: 7, count: 1024))
            }
            done.fulfill()
        }
        var received = 0
        while received < chunks * 1024 {
            let bytes = queue.pop(limit: 512)
            received += bytes.count
            if bytes.isEmpty { Thread.sleep(forTimeInterval: 0.0005) }
        }
        wait(for: [done], timeout: 5)
        XCTAssertLessThanOrEqual(queue.peakBytes, 4096)
    }
}

@MainActor
final class TerminalOutputPumpTests: XCTestCase {
    func testDeliversEverythingInOrderThenClosesLast() async {
        var received: [UInt8] = []
        var closedWith: UInt32??
        var closedAfter = 0
        let finished = expectation(description: "closed")
        let pump = TerminalOutputPump(
            feed: { received.append(contentsOf: $0) },
            closed: {
                closedWith = .some($0)
                closedAfter = received.count
                finished.fulfill()
            }
        )
        let total = 200_000
        let bytes = (0..<total).map { UInt8($0 % 251) }
        DispatchQueue.global().async {
            for start in stride(from: 0, to: total, by: 7_000) {
                pump.onOutput(bytes: Data(bytes[start..<min(start + 7_000, total)]))
            }
            pump.onClosed(exitStatus: 3)
        }
        await fulfillment(of: [finished], timeout: 10)
        XCTAssertEqual(received, bytes)
        XCTAssertEqual(closedWith, .some(3))
        XCTAssertEqual(closedAfter, total, "the close arrives after all output")
    }

    func testEachMainThreadTurnStaysShort() async {
        var longest: TimeInterval = 0
        var turnStart = Date()
        let finished = expectation(description: "closed")
        let pump = TerminalOutputPump(
            feed: { _ in
                // Stands in for a parser that takes real time.
                Thread.sleep(forTimeInterval: 0.002)
            },
            closed: { _ in finished.fulfill() }
        )
        let beat = Timer.scheduledTimer(withTimeInterval: 0.001, repeats: true) { _ in
            let now = Date()
            MainActor.assumeIsolated {
                longest = max(longest, now.timeIntervalSince(turnStart))
                turnStart = now
            }
        }
        DispatchQueue.global().async {
            for _ in 0..<60 {
                pump.onOutput(bytes: Data(count: 32 * 1024))
            }
            pump.onClosed(exitStatus: nil)
        }
        await fulfillment(of: [finished], timeout: 20)
        beat.invalidate()
        XCTAssertLessThan(longest, 0.1, "the main thread was held for \(longest)s")
    }

    func testStopReleasesTheCoreThread() async {
        let queue = TerminalOutputQueue(capacity: 1)
        let pump = TerminalOutputPump(queue: queue, feed: { _ in }, closed: { _ in })
        let released = expectation(description: "released")
        DispatchQueue.global().async {
            for _ in 0..<50 {
                pump.onOutput(bytes: Data([1, 2, 3]))
            }
            released.fulfill()
        }
        pump.stop()
        await fulfillment(of: [released], timeout: 5)
    }
}
