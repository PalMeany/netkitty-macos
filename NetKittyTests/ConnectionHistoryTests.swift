import XCTest

@testable import NetKittyLogic

@MainActor
final class ConnectionHistoryTests: XCTestCase {
    private var clock = Date(timeIntervalSince1970: 1_780_000_000)
    private let target = ConnectionHistory.Target(
        hostId: "h1", hostLabel: "web-1", address: "192.0.2.11", username: "root")

    private func store(_ url: URL? = nil, limit: Int = ConnectionHistory.limit) -> ConnectionHistory {
        ConnectionHistory(fileURL: url, limit: limit) { [unowned self] in self.clock }
    }

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    func testAConnectionGoesFromConnectingToDisconnected() {
        let history = store()
        let id = history.begin(target)
        XCTAssertEqual(history.records.first?.outcome, .connecting)
        clock += 5
        history.connected(id)
        history.opened(id, .shell)
        history.opened(id, .sftp)
        history.opened(id, .shell)
        XCTAssertEqual(history.records.first?.resultTitle, "Connected")
        XCTAssertEqual(history.records.first?.protocolText, "ssh, sftp")
        clock += 4 * 3600 + 12 * 60
        history.ended(id, dropped: false)
        let record = history.records[0]
        XCTAssertEqual(record.outcome, .disconnected)
        XCTAssertEqual(record.durationText(), "4 h 12 min")
        XCTAssertEqual(record.username, "root")
        // Ending twice changes nothing.
        history.ended(id, dropped: true)
        XCTAssertEqual(history.records[0].outcome, .disconnected)
    }

    func testFailuresKeepAShortReasonOnOneLine() {
        let history = store()
        let id = history.begin(target)
        history.failed(id, reason: "Permission denied\n(publickey)\u{1B}[31m" + String(repeating: "x", count: 300))
        let record = history.records[0]
        XCTAssertEqual(record.outcome, .failed)
        XCTAssertFalse(record.reason!.contains("\n"))
        XCTAssertFalse(record.reason!.contains("\u{1B}"))
        XCTAssertLessThanOrEqual(record.reason!.count, ConnectionHistory.reasonLimit)
        XCTAssertNil(record.durationText())
        XCTAssertEqual(record.protocolText, "ssh")
    }

    func testNewestFirstAndCapped() {
        let history = store(limit: 3)
        for n in 0..<5 {
            var next = target
            next.hostLabel = "host-\(n)"
            history.begin(next)
        }
        XCTAssertEqual(history.records.map(\.hostLabel), ["host-4", "host-3", "host-2"])
    }

    func testKeptInAPrivateFileAndTidiedOnLoad() throws {
        let folder = testFolder("netkitty-history-")
        let url = folder.appendingPathComponent("connection-history.json")
        let history = store(url)
        let open = history.begin(target)
        history.connected(open)
        let pending = history.begin(target)
        _ = pending
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("web-1"))

        // As after a quit: whatever was open did not end on its own.
        let reopened = store(url)
        XCTAssertEqual(reopened.records.map(\.outcome), [.cancelled, .interrupted])
        XCTAssertEqual(reopened.records[1].resultTitle, "NetKitty quit")
        XCTAssertNil(reopened.records[1].durationText())

        reopened.clear()
        XCTAssertTrue(reopened.records.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        try? FileManager.default.removeItem(at: folder)
    }

    func testSearchLooksAtHostAddressUserAndResult() {
        let history = store()
        history.begin(target)
        var other = target
        other.hostLabel = "db"
        other.address = "198.51.100.7:2222"
        other.username = "postgres"
        let failed = history.begin(other)
        history.failed(failed, reason: "Connection refused")
        XCTAssertEqual(history.matching("").count, 2)
        XCTAssertEqual(history.matching("refused").map(\.hostLabel), ["db"])
        XCTAssertEqual(history.matching("ROOT web").map(\.hostLabel), ["web-1"])
        XCTAssertEqual(history.matching("2222 failed").map(\.hostLabel), ["db"])
        XCTAssertTrue(history.matching("nothing").isEmpty)
    }

    func testTimesReadAsTermiusShowsThem() {
        let start = Date(timeIntervalSince1970: 1_783_555_080)  // 2026-07-08 23:58 UTC
        var record = ConnectionRecord(
            id: UUID(), hostId: "", hostLabel: "x", address: "x", startedAt: start, connectedAt: start + 10,
            endedAt: start + 10 + 20 * 3600, outcome: .disconnected)
        let posix = Locale(identifier: "en_US_POSIX")
        // Foundation puts a narrow no-break space before AM and PM.
        func plain(_ text: String) -> String { text.replacingOccurrences(of: "\u{202F}", with: " ") }
        XCTAssertEqual(plain(record.timeRange(calendar: utc, locale: posix)), "11:58 PM – 7:58 PM (+1d)")
        XCTAssertEqual(record.dateText(calendar: utc, locale: posix), "Jul 8, 2026")
        XCTAssertEqual(record.durationText(), "20 h")
        record.outcome = .connected
        record.endedAt = nil
        XCTAssertEqual(plain(record.timeRange(calendar: utc, locale: posix)), "11:58 PM – now")
        XCTAssertEqual(record.durationText(now: start + 70), "1 min")
        record.outcome = .failed
        record.connectedAt = nil
        XCTAssertEqual(plain(record.timeRange(calendar: utc, locale: posix)), "11:58 PM")
        XCTAssertEqual(ConnectionRecord.duration(20), "under a minute")
        XCTAssertEqual(ConnectionRecord.duration(2 * 86400 + 3 * 3600), "2 d 3 h")
    }

    func testThePoolTellsEachConnectionWhoItIsTo() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        var identity = IdentityRecord.draft()
        identity.label = "deploy"
        identity.username = "deploy"
        let identityId = try app.vault.save(identity)
        var host = HostRecord.draft()
        host.label = "web-1"
        host.address = "192.0.2.11"
        host.port = 2222
        host.identityId = identityId
        let hostId = try app.vault.save(host)
        let holder = UUID()
        let connection = app.pool.acquire(hostId: hostId, holder: holder)
        XCTAssertEqual(
            connection?.historyTarget,
            ConnectionHistory.Target(hostId: hostId, hostLabel: "web-1", address: "192.0.2.11:2222", username: "deploy"))
        XCTAssertTrue(connection?.history === app.history)
        app.pool.release(hostId: hostId, holder: holder)

        let direct = app.pool.registerDirect(
            DirectConnection(
                host: "198.51.100.7", port: 22, username: "me", password: nil, privateOpenssh: nil,
                passphrase: nil, keepaliveSecs: nil),
            label: "me@198.51.100.7")
        let quick = app.pool.acquire(hostId: direct, holder: holder)
        XCTAssertEqual(quick?.historyTarget?.hostId, "")
        XCTAssertEqual(quick?.historyTarget?.quickConnect, "me@198.51.100.7")
        app.pool.release(hostId: direct, holder: holder)
        // Nothing connected, so nothing was logged.
        XCTAssertTrue(app.history.records.isEmpty)
    }
}
