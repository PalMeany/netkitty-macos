import Foundation
import XCTest

@testable import NetKittyLogic

/// A core terminal with no core behind it: what was written, resized and closed.
final class FakeTerminalSession: TerminalSession, @unchecked Sendable {
    private let lock = NSLock()
    private var _written = Data()
    private var _sizes: [String] = []
    private var _closed = false

    init() { super.init(noHandle: NoHandle()) }

    required init(unsafeFromHandle handle: UInt64) { fatalError("not used") }

    var written: Data { lock.withLock { _written } }
    var sizes: [String] { lock.withLock { _sizes } }
    var closed: Bool { lock.withLock { _closed } }

    override func write(bytes: Data) async throws { lock.withLock { _written.append(bytes) } }
    override func resize(cols: UInt32, rows: UInt32) async throws { lock.withLock { _sizes.append("\(cols)x\(rows)") } }
    override func close() async throws { lock.withLock { _closed = true } }
}

/// Opens fake Telnet sessions, and keeps the delegate so a test can play the server.
@MainActor
final class FakeStreams {
    var failure: Error?
    private(set) var opens = 0
    private(set) var delegate: TerminalDelegate?
    private(set) var session: FakeTerminalSession?
    private(set) var term: String?

    func target(kind: StreamTarget.Kind = .telnet, hostId: String = "h1", label: String = "Router") -> StreamTarget {
        StreamTarget(
            kind: kind, logTarget: "10.0.0.1:23",
            history: ConnectionHistory.Target(
                hostId: hostId, hostLabel: label, address: "10.0.0.1:23", username: nil, protocolName: kind.rawValue),
            open: { [weak self] _, _, term, delegate, _ in
                guard let self else { throw CoreError.Cancelled }
                self.opens += 1
                self.term = term
                if let failure = self.failure { throw failure }
                let session = FakeTerminalSession()
                self.session = session
                self.delegate = delegate
                return session
            })
    }
}

/// An app with a local vault, unlocked.
@MainActor
func makeUnlockedApp() async throws -> AppModel {
    let app = try makeTestApp()
    try await app.createLocalVault()
    return app
}

@MainActor
func waitUntil(_ timeout: TimeInterval = 3, _ condition: () -> Bool) async {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition(), Date() < deadline {
        try? await Task.sleep(for: .milliseconds(10))
    }
}

@MainActor
final class HostProtocolTests: XCTestCase {
    func testStoredValuesRoundTripAndUnknownOnesStay() {
        XCTAssertEqual(HostProtocol(stored: nil), .ssh)
        XCTAssertEqual(HostProtocol(stored: "ssh"), .ssh)
        XCTAssertEqual(HostProtocol(stored: "telnet"), .telnet)
        XCTAssertEqual(HostProtocol(stored: "mosh"), .mosh)
        XCTAssertEqual(HostProtocol(stored: "rdp"), .other("rdp"))
        XCTAssertNil(HostProtocol.ssh.stored, "SSH is the default, stored as nothing")
        XCTAssertEqual(HostProtocol.other("rdp").stored, "rdp")
        var host = HostRecord.draft()
        host.hostProtocol = .telnet
        XCTAssertEqual(host.protocol, "telnet")
        XCTAssertEqual(host.effectiveTelnetPort, 23)
        host.telnetPort = 2323
        XCTAssertEqual(host.effectiveTelnetPort, 2323)
    }

    func testCardSubtitleNamesTheProtocol() async throws {
        let app = try await makeUnlockedApp()
        var identity = IdentityRecord.draft()
        identity.label = "root"
        identity.username = "root"
        let identityId = try app.vault.save(identity)
        var host = HostRecord.draft()
        host.label = "box"
        host.address = "10.0.0.2"
        host.identityId = identityId
        XCTAssertEqual(app.vault.subtitle(for: host), "ssh, root")
        host.hostProtocol = .mosh
        XCTAssertEqual(app.vault.subtitle(for: host), "mosh, root")
        host.hostProtocol = .telnet
        XCTAssertEqual(app.vault.subtitle(for: host), "telnet", "Telnet signs in at the server's prompt")
    }

    func testSavedHostKeepsProtocolTelnetPortAndMoshServer() async throws {
        let app = try await makeUnlockedApp()
        var host = HostRecord.draft()
        host.label = "switch"
        host.address = "10.0.0.3"
        host.hostProtocol = .telnet
        host.telnetPort = 2323
        host.moshServer = "/opt/bin/mosh-server"
        let id = try app.vault.save(host)
        let saved = try XCTUnwrap(app.vault.host(id))
        XCTAssertEqual(saved.hostProtocol, .telnet)
        XCTAssertEqual(saved.telnetPort, 2323)
        XCTAssertEqual(saved.moshServer, "/opt/bin/mosh-server")
        XCTAssertEqual(saved.port, 22, "the SSH port stays as it was")
    }

    func testMoshClientStatus() {
        XCTAssertEqual(MoshClientStatus.detect(find: { "/opt/homebrew/bin/mosh-client" }), .found("/opt/homebrew/bin/mosh-client"))
        XCTAssertEqual(MoshClientStatus.detect(find: { nil }), .missing)
        XCTAssertTrue(MoshClientStatus.missing.message.contains("brew install mosh"))
    }

    func testMoshLaunchKeepsTheKeyOutOfItsDescription() {
        let launch = MoshLaunch(
            MoshClientLaunch(
                program: "/usr/local/bin/mosh-client", arguments: ["192.0.2.1", "60001"],
                environment: [ProcessEnvVar(name: "MOSH_KEY", value: "s3cretKeyValue"), ProcessEnvVar(name: "LANG", value: "en_US.UTF-8")]))
        XCTAssertFalse(String(describing: launch).contains("s3cretKeyValue"))
        XCTAssertFalse(String(reflecting: launch).contains("s3cretKeyValue"))
        let environment = launch.processEnvironment(base: ["PATH": "/usr/bin", "TERM_SESSION_ID": "x", "TERM": "dumb"], term: "xterm-256color")
        XCTAssertEqual(environment["MOSH_KEY"], "s3cretKeyValue")
        XCTAssertEqual(environment["LANG"], "en_US.UTF-8")
        XCTAssertEqual(environment["TERM"], "xterm-256color")
        XCTAssertEqual(environment["PATH"], "/usr/bin")
        XCTAssertNil(environment["TERM_SESSION_ID"])
    }
}

@MainActor
final class QuickConnectProtocolTests: XCTestCase {
    func testTelnetCommand() throws {
        let plain = try XCTUnwrap(QuickConnectTarget.parse("telnet router"))
        XCTAssertEqual(plain.kind, .telnet)
        XCTAssertEqual(plain.host, "router")
        XCTAssertEqual(plain.port, 23)
        XCTAssertEqual(plain.label, "router")
        XCTAssertEqual(plain.command, "telnet router")

        let withPort = try XCTUnwrap(QuickConnectTarget.parse("telnet 10.0.0.1 2323"))
        XCTAssertEqual(withPort.port, 2323)
        XCTAssertEqual(withPort.label, "10.0.0.1:2323")
        XCTAssertEqual(withPort.command, "telnet 10.0.0.1 2323")
        XCTAssertEqual(QuickConnectTarget.parse(withPort.command), withPort, "the Logs connect again with the command")

        XCTAssertEqual(QuickConnectTarget.parse("telnet 10.0.0.1:2323")?.port, 2323)
        XCTAssertEqual(QuickConnectTarget.parse("telnet [::1]:2323")?.port, 2323)
        XCTAssertEqual(QuickConnectTarget.parse("telnet ::1")?.port, 23)
        XCTAssertNil(QuickConnectTarget.parse("telnet"))
        XCTAssertNil(QuickConnectTarget.parse("telnet host 0"))
        XCTAssertNil(QuickConnectTarget.parse("telnet host 23 more"))
        XCTAssertNil(QuickConnectTarget.parse("telnet root@host"), "Telnet asks for the user at its own prompt")
        XCTAssertNil(QuickConnectTarget.parse("telnet -l root host"))
        XCTAssertNil(QuickConnectTarget.parse("telnet host:23 24"))
    }

    func testMoshCommand() throws {
        let target = try XCTUnwrap(QuickConnectTarget.parse("mosh deploy@example.com"))
        XCTAssertEqual(target.kind, .mosh)
        XCTAssertEqual(target.username, "deploy")
        XCTAssertEqual(target.host, "example.com")
        XCTAssertEqual(target.port, 22)
        XCTAssertEqual(target.command, "mosh deploy@example.com")
        XCTAssertEqual(QuickConnectTarget.parse(target.command), target)
        XCTAssertEqual(QuickConnectTarget.parse("mosh nas")?.host, "nas")
        XCTAssertNil(QuickConnectTarget.parse("mosh"))
        XCTAssertNil(QuickConnectTarget.parse("mosh --ssh=evil host"))
        XCTAssertNil(QuickConnectTarget.parse("mosh host:2222"))
        XCTAssertNil(QuickConnectTarget.parse("mosh a b"))
    }

    func testSshStaysSsh() {
        XCTAssertEqual(QuickConnectTarget.parse("ssh root@example.com")?.kind, .ssh)
        XCTAssertEqual(QuickConnectTarget.parse("root@example.com")?.kind, .ssh)
    }
}

@MainActor
final class TelnetSessionTests: XCTestCase {
    private func make(_ streams: FakeStreams, history: ConnectionHistory? = nil) -> (TerminalSessionModel, RecordingScreen) {
        let pool = ConnectionPool()
        pool.history = history
        let screen = RecordingScreen()
        let model = TerminalSessionModel(hostId: "h1", hostLabel: "Router", pool: pool, screen: screen)
        model.routeOverride = { _ in .stream(streams.target()) }
        return (model, screen)
    }

    func testRunsLikeAShell() async throws {
        let streams = FakeStreams()
        let history = ConnectionHistory(fileURL: nil)
        let (model, screen) = make(streams, history: history)
        model.term = "vt100"
        await model.start()
        XCTAssertEqual(model.phase, .running)
        XCTAssertEqual(model.transport, .telnet)
        XCTAssertNil(model.connection, "Telnet has no shared SSH connection")
        XCTAssertEqual(streams.term, "vt100")
        XCTAssertEqual(model.streamLog.stage, .done)

        let delegate = try XCTUnwrap(streams.delegate)
        Task.detached { delegate.onOutput(bytes: Data("login: ".utf8)) }
        await waitUntil { screen.bytes == Array("login: ".utf8) }
        XCTAssertEqual(screen.bytes, Array("login: ".utf8))

        model.send(Array("admin\r".utf8))
        let session = try XCTUnwrap(streams.session)
        await waitUntil { session.written == Data("admin\r".utf8) }
        XCTAssertEqual(session.written, Data("admin\r".utf8))

        XCTAssertEqual(history.records.first?.outcome, .connected)
        XCTAssertEqual(history.records.first?.protocolText, "telnet")
        XCTAssertEqual(history.records.first?.channels, [.shell])
    }

    func testRecordingKeepsTelnetOutput() async throws {
        let streams = FakeStreams()
        let (model, _) = make(streams)
        let folder = testFolder("netkitty-telnet-log-")
        let recorder = SessionRecorder(folder: folder, hostLabel: "Router", plainText: true)
        model.startRecording(recorder)
        await model.start()
        let delegate = try XCTUnwrap(streams.delegate)
        Task.detached { delegate.onOutput(bytes: Data("hello\r\n".utf8)) }
        await waitUntil { model.recordingFile != nil }
        model.stopRecording()
        let file = try XCTUnwrap(model.recordingFile)
        await waitUntil { ((try? String(contentsOf: file, encoding: .utf8)) ?? "").contains("hello") }
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("hello"))
    }

    func testServerClosingDropsAndReconnectsOnItsOwn() async throws {
        let streams = FakeStreams()
        let history = ConnectionHistory(fileURL: nil)
        let (model, _) = make(streams, history: history)
        model.autoReconnect = true
        var clock = Date(timeIntervalSinceReferenceDate: 1_000)
        model.now = { clock }
        await model.start()
        let delegate = try XCTUnwrap(streams.delegate)
        Task.detached { delegate.onClosed(exitStatus: nil) }
        await waitUntil { model.phase == .lost }
        XCTAssertEqual(model.phase, .lost)
        XCTAssertEqual(history.records.first?.outcome, .dropped)
        XCTAssertNotNil(model.reconnectSecondsLeft)

        clock = clock.addingTimeInterval(2)
        model.tickReconnect()
        await waitUntil { streams.opens == 2 && model.phase == .running }
        XCTAssertEqual(model.phase, .running)
        XCTAssertEqual(history.records.count, 2, "each attempt is one entry")
        model.cancelAutoReconnect()
        model.close()
    }

    func testFailureIsShownWithItsLog() async {
        let streams = FakeStreams()
        streams.failure = CoreError.Network(reason: "connection refused")
        let history = ConnectionHistory(fileURL: nil)
        let (model, _) = make(streams, history: history)
        await model.start()
        guard case .failed = model.phase else { return XCTFail("\(model.phase)") }
        XCTAssertTrue(model.streamLog.failed)
        XCTAssertEqual(history.records.first?.outcome, .failed)
    }

    func testCloseEndsTheSessionAndItsEntry() async throws {
        let streams = FakeStreams()
        let history = ConnectionHistory(fileURL: nil)
        let (model, _) = make(streams, history: history)
        await model.start()
        model.close()
        let session = try XCTUnwrap(streams.session)
        await waitUntil { session.closed }
        XCTAssertTrue(session.closed)
        XCTAssertEqual(model.phase, .ended(exitStatus: nil))
        XCTAssertEqual(history.records.first?.outcome, .disconnected)
    }

    func testSavedTelnetHostGoesThroughTheCore() async throws {
        let app = try await makeUnlockedApp()
        var host = HostRecord.draft()
        host.label = "nothing here"
        host.address = "127.0.0.1"
        host.hostProtocol = .telnet
        host.telnetPort = try closedLoopbackPort()
        let id = try app.vault.save(host)
        guard case .stream(let target) = app.pool.route(for: id) else { return XCTFail("not a stream") }
        XCTAssertEqual(target.kind, .telnet)
        XCTAssertEqual(target.history.protocolName, "telnet")
        let model = TerminalSessionModel(hostId: id, hostLabel: host.label, pool: app.pool, screen: RecordingScreen())
        await model.start()
        guard case .failed = model.phase else { return XCTFail("\(model.phase)") }
        XCTAssertEqual(model.transport, .telnet)
        XCTAssertEqual(app.history.records.first?.protocolText, "telnet")
    }

    func testUnknownProtocolAsksForAnUpdate() async throws {
        let app = try await makeUnlockedApp()
        var host = HostRecord.draft()
        host.label = "future"
        host.address = "10.0.0.9"
        host.protocol = "rdp"
        let id = try app.vault.save(host)
        let model = TerminalSessionModel(hostId: id, hostLabel: "future", pool: app.pool, screen: RecordingScreen())
        await model.start()
        guard case .failed(let message) = model.phase else { return XCTFail() }
        XCTAssertTrue(message.contains("Update NetKitty"))
    }

    func testQuickTelnetRoute() async throws {
        let app = try await makeUnlockedApp()
        let target = try XCTUnwrap(QuickConnectTarget.parse("telnet 10.0.0.1 2323"))
        let id = app.pool.registerTelnet(target.telnet, label: target.label, command: target.command)
        XCTAssertEqual(app.pool.directLabel(id), "10.0.0.1:2323")
        guard case .stream(let stream) = app.pool.route(for: id) else { return XCTFail() }
        XCTAssertEqual(stream.history.quickConnect, "telnet 10.0.0.1 2323")
        XCTAssertEqual(stream.history.hostId, "")
    }

    /// A port nothing listens on: bound, then let go.
    private func closedLoopbackPort() throws -> UInt16 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, length) == 0 && getsockname(fd, $0, &length) == 0 }
        }
        guard bound else { throw CoreError.Network(reason: "no port") }
        return UInt16(bigEndian: address.sin_port)
    }
}

@MainActor
private final class FakeProgram: LocalProgram {
    private(set) var starts: [(program: String, arguments: [String], environment: [String: String])] = []
    var exited: ((Int32?) -> Void)?

    func start(
        program: String, arguments: [String], environment: [String: String], cols: Int, rows: Int,
        output: @escaping ([UInt8]) -> Void, exited: @escaping (Int32?) -> Void
    ) -> String? {
        starts.append((program, arguments, environment))
        self.exited = exited
        return nil
    }

    func write(_ bytes: [UInt8]) {}
    func resize(cols: Int, rows: Int) {}
    func terminate() {}
}

@MainActor
final class MoshSessionTests: XCTestCase {
    func testWithoutMoshClientNothingConnects() async throws {
        let app = try await makeUnlockedApp()
        var host = HostRecord.draft()
        host.label = "mosh box"
        host.address = "192.0.2.10"
        host.hostProtocol = .mosh
        let id = try app.vault.save(host)
        let model = TerminalSessionModel(hostId: id, hostLabel: "mosh box", pool: app.pool, screen: RecordingScreen())
        let program = FakeProgram()
        model.programRunner = program
        model.findMosh = { nil }
        await model.start()
        XCTAssertEqual(model.transport, .mosh)
        XCTAssertEqual(model.phase, .failed(MoshClientStatus.missingError))
        XCTAssertNil(model.connection, "no SSH connection is made when Mosh can't run")
        XCTAssertTrue(program.starts.isEmpty)
        XCTAssertTrue(app.history.records.isEmpty)
    }

    func testMoshHostsRecordTheirProtocol() async throws {
        let app = try await makeUnlockedApp()
        var host = HostRecord.draft()
        host.label = "mosh box"
        host.address = "192.0.2.10"
        host.hostProtocol = .mosh
        let id = try app.vault.save(host)
        guard case .mosh = app.pool.route(for: id) else { return XCTFail() }
        let connection = try XCTUnwrap(app.pool.acquire(hostId: id, holder: UUID()))
        XCTAssertEqual(connection.historyTarget?.protocolName, "mosh")

        let target = try XCTUnwrap(QuickConnectTarget.parse("mosh me@192.0.2.11"))
        let quick = app.pool.registerMosh(
            target.direct(defaultUser: "me", privateKey: nil), label: target.label, command: target.command)
        guard case .mosh = app.pool.route(for: quick) else { return XCTFail() }
        let quickConnection = try XCTUnwrap(app.pool.acquire(hostId: quick, holder: UUID()))
        XCTAssertEqual(quickConnection.historyTarget?.protocolName, "mosh")
        XCTAssertEqual(quickConnection.historyTarget?.quickConnect, "mosh me@192.0.2.11")
    }

    func testHistoryProtocolColumn() {
        var record = ConnectionRecord(
            id: UUID(), hostId: "", hostLabel: "x", address: "x", startedAt: Date(), outcome: .connected)
        XCTAssertEqual(record.protocolText, "ssh")
        record.protocolName = "mosh"
        XCTAssertEqual(record.protocolText, "mosh")
        record.protocolName = "serial"
        XCTAssertEqual(record.protocolText, "serial")
    }
}
