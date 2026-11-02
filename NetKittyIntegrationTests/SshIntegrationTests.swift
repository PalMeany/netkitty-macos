import XCTest

@testable import NetKittyLogic

/// SSH through the real FFI, driven through the app's own models.
@MainActor
final class SshIntegrationTests: XCTestCase {
    private var app: AppModel!
    private var responders: [Responder] = []

    override func setUp() async throws {
        app = try await makeDevice()
        try await app.createLocalVault()
    }

    override func tearDown() async throws {
        responders.forEach { $0.stop() }
        responders = []
    }

    private func addHost(port: UInt16, username: String, password: String? = nil, key: String? = nil) throws -> String {
        var identity = IdentityRecord.draft()
        identity.label = "test"
        identity.username = username
        identity.password = password
        identity.sshKeyId = key
        let identityId = try app.vault.save(identity)
        var host = HostRecord.draft()
        host.label = "test host"
        host.address = "127.0.0.1"
        host.port = port
        host.identityId = identityId
        host.keepaliveSecs = 5
        return try app.vault.save(host)
    }

    private func importClientKey() throws -> String {
        let text = try String(
            contentsOf: try TestEnvironment.fixtures().appendingPathComponent("id_ed25519"),
            encoding: .utf8
        )
        return try app.vault.importKey(label: "client", privateOpenssh: text, passphrase: nil)
    }

    /// Connects to a private sshd as the current user, trusting its key.
    private func connectToSshd(_ sshd: PrivateSshd) async throws -> (String, ManagedConnection, UUID) {
        let hostId = try addHost(port: sshd.port, username: NSUserName(), key: try importClientKey())
        return try await connect(hostId)
    }

    private func connect(_ hostId: String, answers: [Responder.Answer] = []) async throws -> (String, ManagedConnection, UUID) {
        let holder = UUID()
        let connection = try XCTUnwrap(app.pool.acquire(hostId: hostId, holder: holder))
        let responder = Responder(answers: answers)
        responder.watch(connection)
        responders.append(responder)
        connection.connect()
        _ = await connection.waitForConnection()
        return (hostId, connection, holder)
    }

    // MARK: Sign-in, against core's auth fixture

    private func fixturePort() throws -> UInt16 {
        try XCTUnwrap(UInt16(try TestEnvironment.value("NETKITTY_TEST_AUTH_FIXTURE_PORT")))
    }

    func testKeyboardInteractiveReachesThePrompterRoundByRound() async throws {
        let hostId = try addHost(port: try fixturePort(), username: "alice")
        let (_, connection, _) = try await connect(
            hostId, answers: [.values(["fixture-password"]), .values(["123"])]
        )
        XCTAssertEqual(connection.state, .connected)
        let responder = try XCTUnwrap(responders.first)
        XCTAssertEqual(responder.authRequests.count, 2)
        XCTAssertEqual(responder.authRequests[0].kind, .keyboardInteractive)
        XCTAssertFalse(responder.authRequests[0].fields[0].echo, "a password stays hidden")
        XCTAssertTrue(responder.authRequests[1].fields[0].echo)
        XCTAssertEqual(responder.hostKeys.count, 1, "the first connection asks about the key")
        XCTAssertEqual(app.core.map { (try? $0.listKnownHosts().count) ?? 0 }, 1)
        connection.close()
    }

    func testCancellingAPromptIsNotAFailure() async throws {
        let hostId = try addHost(port: try fixturePort(), username: "alice")
        let (_, connection, _) = try await connect(hostId, answers: [.cancel])
        XCTAssertEqual(connection.state, .idle, "the user's choice shows no error")
    }

    func testAWrongAnswerExplainsWhatWasTried() async throws {
        let hostId = try addHost(port: try fixturePort(), username: "alice")
        let (_, connection, _) = try await connect(hostId, answers: [.values(["wrong"])])
        guard case .failed(.message(let message)) = connection.state else {
            return XCTFail("wanted a failure, got \(connection.state)")
        }
        XCTAssertTrue(message.contains("keyboard-interactive"), message)
    }

    func testRejectingAHostKeyDoesNotConnectOrRemember() async throws {
        let hostId = try addHost(port: try fixturePort(), username: "alice")
        let holder = UUID()
        let connection = try XCTUnwrap(app.pool.acquire(hostId: hostId, holder: holder))
        let responder = Responder()
        responder.trustHostKey = false
        responder.watch(connection)
        responders.append(responder)
        connection.connect()
        _ = await connection.waitForConnection()
        XCTAssertNotEqual(connection.state, .connected)
        try app.vault.reload()
        XCTAssertTrue(app.vault.knownHosts.isEmpty)
    }

    func testAHostWithNoIdentitySaysSo() async throws {
        var host = HostRecord.draft()
        host.label = "bare"
        host.address = "127.0.0.1"
        let hostId = try app.vault.save(host)
        let (_, connection, _) = try await connect(hostId)
        guard case .failed(.message(let message)) = connection.state else {
            return XCTFail("wanted a failure, got \(connection.state)")
        }
        XCTAssertTrue(message.contains("identity"), message)
    }

    /// A server that accepts the connection and then says nothing. Cancelling has to end
    /// the attempt in the core, and close the socket, rather than only hide it.
    func testCancelReallyStopsASilentServer() async throws {
        let silent = try SilentServer()
        let hostId = try addHost(port: silent.port, username: "alice")
        let connection = try XCTUnwrap(app.pool.acquire(hostId: hostId, holder: UUID()))
        connection.connect()
        XCTAssertEqual(connection.state, .connecting)
        await eventually("the core to reach the server") { silent.hasClient }

        let started = Date()
        let waiter = Task { await connection.waitForConnection() }
        connection.cancel()
        let result = await waiter.value
        XCTAssertNil(result)
        XCTAssertEqual(connection.state, .idle, "cancelling shows no error")
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
        await eventually("the socket to really close") { silent.clientHungUp }
    }

    func testCancelInterruptsAnOpenAuthPrompt() async throws {
        let hostId = try addHost(port: try fixturePort(), username: "alice")
        let connection = try XCTUnwrap(app.pool.acquire(hostId: hostId, holder: UUID()))
        connection.connect()
        await eventually("the host key prompt") { connection.prompt != nil }
        connection.answerHostKey(trust: true)
        await eventually("the auth prompt") {
            if case .auth = connection.prompt { return true }
            return false
        }
        let waiter = Task { await connection.waitForConnection() }
        connection.cancel()
        let result = await waiter.value
        XCTAssertNil(result)
        XCTAssertEqual(connection.state, .idle)
        XCTAssertNil(connection.prompt, "no sheet may be left behind")
    }

    func testCancelInterruptsAnOpenHostKeyPrompt() async throws {
        let hostId = try addHost(port: try fixturePort(), username: "alice")
        let connection = try XCTUnwrap(app.pool.acquire(hostId: hostId, holder: UUID()))
        connection.connect()
        await eventually("the host key prompt") { connection.prompt != nil }
        let waiter = Task { await connection.waitForConnection() }
        connection.cancel()
        let result = await waiter.value
        XCTAssertNil(result)
        XCTAssertEqual(connection.state, .idle)
        XCTAssertNil(connection.prompt)
        try app.vault.reload()
        XCTAssertTrue(app.vault.knownHosts.isEmpty, "a cancelled prompt trusts nothing")
    }

    func testAFreshAttemptWorksAfterACancel() async throws {
        let hostId = try addHost(port: try fixturePort(), username: "alice")
        let holder = UUID()
        let connection = try XCTUnwrap(app.pool.acquire(hostId: hostId, holder: holder))
        connection.connect()
        await eventually("the host key prompt") { connection.prompt != nil }
        let waiter = Task { await connection.waitForConnection() }
        connection.cancel()
        _ = await waiter.value

        let responder = Responder(answers: [.values(["fixture-password"]), .values(["123"])])
        responder.watch(connection)
        responders.append(responder)
        connection.connect()
        _ = await connection.waitForConnection()
        XCTAssertEqual(connection.state, .connected)
        app.pool.release(hostId: hostId, holder: holder)
    }

    // MARK: Against a real OpenSSH server

    func testShellRoundTripAndResize() async throws {
        let sshd = try PrivateSshd()
        let hostId = try addHost(port: sshd.port, username: NSUserName(), key: try importClientKey())
        let model = TerminalSessionModel(
            hostId: hostId, hostLabel: "test", pool: app.pool, screen: RecordingScreen()
        )
        let collected = OutputCollector()
        model.outputTap = { collected.append($0) }
        let holderWatcher = Task { @MainActor in
            while model.connection == nil { try? await Task.sleep(for: .milliseconds(5)) }
            let responder = Responder()
            responder.watch(model.connection!)
            responders.append(responder)
        }
        await model.start()
        holderWatcher.cancel()
        XCTAssertEqual(model.phase, .running)

        model.send(Array("echo round-$((40+2))-trip\r".utf8))
        await eventually("the command's output") { collected.text.contains("round-42-trip") }

        // A real size change, as the view reports one during a window resize.
        model.sizeChanged(cols: 133, rows: 41)
        try await Task.sleep(for: .milliseconds(150))
        collected.clear()
        model.send(Array("stty size\r".utf8))
        await eventually("the new size") { collected.text.contains("41 133") }

        model.send(Array("exit 7\r".utf8))
        await eventually("the shell to end") { model.phase == .ended(exitStatus: 7) }
        model.close()
    }

    func testCancellingATerminalWhileConnectingIsQuiet() async throws {
        let silent = try SilentServer()
        let hostId = try addHost(port: silent.port, username: "alice")
        let model = TerminalSessionModel(
            hostId: hostId, hostLabel: "test", pool: app.pool, screen: RecordingScreen()
        )
        let started = Task { await model.start() }
        await eventually("the core to reach the server") { silent.hasClient }
        model.cancelConnecting()
        await started.value
        XCTAssertEqual(model.phase, .ended(exitStatus: nil), "cancelling shows no error")
        await eventually("the socket to really close") { silent.clientHungUp }
        model.close()
    }

    func testAnOpenThatIsCancelledReturnsNothing() async throws {
        let sshd = try PrivateSshd()
        let (_, connection, holder) = try await connectToSshd(sshd)
        let ssh = try XCTUnwrap(connection.ssh)
        let cancelled = CancelHandle()
        cancelled.cancel()

        let pump = TerminalOutputPump(feed: { _ in }, closed: { _ in })
        do {
            _ = try await ssh.openTerminal(
                cols: 80, rows: 24, term: nil, delegate: pump, cancel: cancelled
            )
            XCTFail("a cancelled shell must not open")
        } catch CoreError.Cancelled {
        }
        do {
            _ = try await ssh.openSftp(cancel: cancelled)
            XCTFail("a cancelled subsystem must not open")
        } catch CoreError.Cancelled {
        }
        pump.stop()
        XCTAssertEqual(connection.state, .connected, "the connection itself stays up")
        app.pool.release(hostId: connection.hostId, holder: holder)
    }

    func testLockingLeavesSessionsAndForwardsRunning() async throws {
        let sshd = try PrivateSshd()
        let echo = try EchoService()
        let hostId = try addHost(port: sshd.port, username: NSUserName(), key: try importClientKey())
        let model = TerminalSessionModel(
            hostId: hostId, hostLabel: "test", pool: app.pool, screen: RecordingScreen()
        )
        let collected = OutputCollector()
        model.outputTap = { collected.append($0) }
        let responderTask = Task { @MainActor in
            while model.connection == nil { try? await Task.sleep(for: .milliseconds(5)) }
            let responder = Responder()
            responder.watch(model.connection!)
            responders.append(responder)
        }
        await model.start()
        responderTask.cancel()
        XCTAssertEqual(model.phase, .running)
        let forward = try saveForward(hostId: hostId, kind: "local", bindPort: try freeLoopbackPort(), destPort: echo.port)
        let port = try await start(forward)

        app.lock()
        XCTAssertEqual(app.phase, .locked)
        XCTAssertTrue(app.vault.hosts.isEmpty, "nothing decrypted stays in memory")
        XCTAssertEqual(model.phase, .running, "the shell stays up behind the cover")
        XCTAssertEqual(try exchange(port: port, "while locked"), "while locked")
        model.send(Array("echo locked-$((40+2))\r".utf8))
        await eventually("output while locked") { collected.text.contains("locked-42") }

        await app.unlock()
        XCTAssertEqual(app.phase, .unlocked)
        XCTAssertEqual(try exchange(port: port, "after unlocking"), "after unlocking")
        app.forwards.stop(forward.itemId)
        model.close()
    }

    func testReconnectAfterTheServerGoesAway() async throws {
        let sshd = try PrivateSshd()
        let hostId = try addHost(port: sshd.port, username: NSUserName(), key: try importClientKey())
        let model = TerminalSessionModel(
            hostId: hostId, hostLabel: "test", pool: app.pool, screen: RecordingScreen()
        )
        let collected = OutputCollector()
        model.outputTap = { collected.append($0) }
        let responderTask = Task { @MainActor in
            while model.connection == nil { try? await Task.sleep(for: .milliseconds(5)) }
            let responder = Responder()
            responder.watch(model.connection!)
            responders.append(responder)
        }
        await model.start()
        responderTask.cancel()
        XCTAssertEqual(model.phase, .running)

        // Kills this connection's own shell, and the sshd child along with it.
        model.send(Array("kill -9 $PPID\r".utf8))
        await eventually(timeout: 25, "the drop to be noticed") {
            model.phase == .lost || model.phase == .ended(exitStatus: nil)
        }
        await eventually(timeout: 25, "the connection to count as gone") {
            model.connection?.state != .connected
        }

        collected.clear()
        await model.start()
        XCTAssertEqual(model.phase, .running)
        model.send(Array("echo back-$((1+1))\r".utf8))
        await eventually("output after reconnecting") { collected.text.contains("back-2") }
        model.close()
    }

    func testAFloodStaysBoundedAndTheMainThreadKeepsRunning() async throws {
        let sshd = try PrivateSshd()
        let hostId = try addHost(port: sshd.port, username: NSUserName(), key: try importClientKey())
        let (_, connection, holder) = try await connect(hostId)
        let ssh = try XCTUnwrap(connection.ssh)

        let queue = TerminalOutputQueue()
        var received = 0
        var sawEnd = false
        var longestGap: TimeInterval = 0
        var lastBeat = Date()
        let pump = TerminalOutputPump(
            queue: queue,
            feed: { bytes in
                received += bytes.count
                if String(decoding: bytes.suffix(64), as: UTF8.self).contains("FLOOD-42-DONE") {
                    sawEnd = true
                }
            },
            closed: { _ in }
        )
        let session = try await ssh.openTerminal(
            cols: 80, rows: 24, term: nil, delegate: pump, cancel: CancelHandle()
        )
        let beat = Timer.scheduledTimer(withTimeInterval: 0.005, repeats: true) { _ in
            let now = Date()
            MainActor.assumeIsolated {
                longestGap = max(longestGap, now.timeIntervalSince(lastBeat))
                lastBeat = now
            }
        }
        let megabytes = 60
        try await session.write(
            bytes: Data("head -c \(megabytes * 1_000_000) /dev/zero | tr '\\0' 'y'; echo FLOOD-$((40+2))-DONE\r".utf8)
        )
        await eventually(timeout: 120, "the flood to finish") { sawEnd }
        beat.invalidate()
        print("flood: \(received) bytes, peak queue \(queue.peakBytes), longest gap \(longestGap)s")
        XCTAssertGreaterThanOrEqual(received, megabytes * 1_000_000)
        XCTAssertLessThanOrEqual(queue.peakBytes, (1 << 20) + 64 * 1024, "memory must stay bounded")
        XCTAssertLessThan(longestGap, 0.25, "the main thread must keep turning")
        pump.stop()
        try await session.close()
        app.pool.release(hostId: hostId, holder: holder)
    }

    func testAChangedHostKeyBlocksUntilReplacedExplicitly() async throws {
        let first = try PrivateSshd(hostKey: "host_a")
        let hostId = try addHost(port: first.port, username: NSUserName(), key: try importClientKey())
        let (_, connection, holder) = try await connect(hostId)
        XCTAssertEqual(connection.state, .connected)
        connection.close()
        first.stop()
        try app.vault.reload()
        let trusted = try XCTUnwrap(app.vault.knownHosts.first?.fingerprintSha256)
        let port = first.port

        // The same address, and a different key.
        let second = try PrivateSshd(hostKey: "host_b", port: port)
        defer { second.stop() }
        connection.connect()
        _ = await connection.waitForConnection()
        guard
            case .failed(.hostKeyChanged(let host, let reportedPort, let fingerprints, let presented)) =
                connection.state
        else {
            return XCTFail("wanted a blocked connection, got \(connection.state)")
        }
        XCTAssertEqual(host, "127.0.0.1")
        XCTAssertEqual(reportedPort, port)
        XCTAssertEqual(fingerprints, [trusted])
        XCTAssertNotEqual(presented.fingerprintSha256, trusted)
        XCTAssertEqual(responders.first?.hostKeys.count, 1, "a changed key is never just asked about")

        try connection.replaceKeyAndReconnect(vault: app.vault)
        _ = await connection.waitForConnection()
        XCTAssertEqual(connection.state, .connected)
        try app.vault.reload()
        XCTAssertEqual(app.vault.knownHosts.map(\.fingerprintSha256), [presented.fingerprintSha256])
        app.pool.release(hostId: hostId, holder: holder)
    }

    func testSftpBrowsesTransfersAndCleansUp() async throws {
        let sshd = try PrivateSshd()
        let hostId = try addHost(port: sshd.port, username: NSUserName(), key: try importClientKey())
        let model = SftpBrowserModel(hostId: hostId, title: "test", pool: app.pool)
        let responderTask = Task { @MainActor in
            while model.connection == nil { try? await Task.sleep(for: .milliseconds(5)) }
            let responder = Responder()
            responder.watch(model.connection!)
            responders.append(responder)
        }
        await model.start()
        responderTask.cancel()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertFalse(model.path.isEmpty)

        let work = sshd.directory.appendingPathComponent("sftp", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        await model.navigate(to: work.path)
        XCTAssertEqual(model.path, work.path)
        XCTAssertTrue(model.entries.isEmpty)

        await model.makeDirectory(named: "folder")
        XCTAssertEqual(model.entries.map(\.name), ["folder"])
        XCTAssertEqual(model.entries.first?.kind, .directory)

        let localDirectory = testFolder("nk-local-")
        try FileManager.default.createDirectory(at: localDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: localDirectory) }
        let payload = Data((0..<3_000_000).map { UInt8($0 % 251) })
        let local = localDirectory.appendingPathComponent("payload.bin")
        try payload.write(to: local)

        await model.upload([local])
        XCTAssertNil(model.errorMessage)
        let uploaded = try XCTUnwrap(model.entries.first { $0.name == "payload.bin" })
        XCTAssertEqual(uploaded.size, UInt64(payload.count))
        XCTAssertEqual(model.transfers.first?.state, .finished)
        XCTAssertEqual(model.transfers.first?.fraction ?? 0, 1, accuracy: 0.01)
        XCTAssertEqual(model.collisions(uploading: [local]), ["payload.bin"])
        XCTAssertEqual(try Data(contentsOf: work.appendingPathComponent("payload.bin")), payload)

        await model.rename(uploaded, to: "renamed.bin")
        let renamed = try XCTUnwrap(model.entries.first { $0.name == "renamed.bin" })
        await model.chmod(renamed, mode: 0o600)
        let changed = try XCTUnwrap(model.entries.first { $0.name == "renamed.bin" })
        XCTAssertEqual((changed.permissions ?? 0) & 0o777, 0o600)

        let downloads = localDirectory.appendingPathComponent("down", isDirectory: true)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        await model.download([changed], to: downloads)
        XCTAssertEqual(try Data(contentsOf: downloads.appendingPathComponent("renamed.bin")), payload)

        // A folder goes across whole, in both directions.
        let tree = localDirectory.appendingPathComponent("tree", isDirectory: true)
        try FileManager.default.createDirectory(
            at: tree.appendingPathComponent("inner"), withIntermediateDirectories: true
        )
        try Data("nested".utf8).write(to: tree.appendingPathComponent("inner/a.txt"))
        await model.upload([tree])
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(
            try String(contentsOf: work.appendingPathComponent("tree/inner/a.txt"), encoding: .utf8),
            "nested"
        )

        await model.delete([changed])
        XCTAssertFalse(model.entries.contains { $0.name == "renamed.bin" })

        // Persian words and emoji sequences need the joiners, so this is an ordinary name.
        let joined = "می\u{200C}خواهم.txt"
        try Data("joined".utf8).write(to: work.appendingPathComponent(joined))
        await model.navigate(to: work.path)
        let entry = try XCTUnwrap(model.entries.first { $0.name == joined })
        XCTAssertFalse(entry.unsafeName)
        await model.download([entry], to: downloads)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(
            try String(contentsOf: downloads.appendingPathComponent(joined), encoding: .utf8),
            "joined"
        )
        model.close()
    }

    func testCancellingATransferLeavesNoPartialFile() async throws {
        let sshd = try PrivateSshd()
        let hostId = try addHost(port: sshd.port, username: NSUserName(), key: try importClientKey())
        let model = SftpBrowserModel(hostId: hostId, title: "test", pool: app.pool)
        let responderTask = Task { @MainActor in
            while model.connection == nil { try? await Task.sleep(for: .milliseconds(5)) }
            let responder = Responder()
            responder.watch(model.connection!)
            responders.append(responder)
        }
        await model.start()
        responderTask.cancel()
        let work = sshd.directory.appendingPathComponent("cancel", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        await model.navigate(to: work.path)

        let local = testFolder("nk-big-").appendingPathExtension("bin")
        defer { try? FileManager.default.removeItem(at: local) }
        // Sparse, so that this reads like a big file and takes no room on the disk.
        FileManager.default.createFile(atPath: local.path, contents: nil)
        let handle = try FileHandle(forWritingTo: local)
        try handle.truncate(atOffset: 400 * 1024 * 1024)
        try handle.close()

        let upload = Task { await model.upload([local]) }
        await eventually("the transfer to start") { (model.transfers.first?.done ?? 0) > 0 }
        model.transfers.first?.cancel()
        await upload.value
        XCTAssertEqual(model.transfers.first?.state, .cancelled, "cancelling is not a failure")
        XCTAssertNil(model.errorMessage)
        XCTAssertFalse(model.entries.contains { $0.name == local.lastPathComponent })
        model.close()
    }

    private func saveForward(
        hostId: String, kind: String, bindPort: UInt16, destPort: UInt16?
    ) throws -> PortForwardRecord {
        var record = PortForwardRecord.draft(hostId: hostId)
        record.label = kind
        record.kind = kind
        record.bindPort = bindPort
        record.destAddress = destPort == nil ? nil : "127.0.0.1"
        record.destPort = destPort
        let id = try app.vault.save(record)
        return try XCTUnwrap(app.vault.forwards.first { $0.id == id })
    }

    private func start(_ record: PortForwardRecord) async throws -> UInt16 {
        app.forwards.start(record)
        // The host key is first seen by this attempt, so somebody has to answer.
        await eventually("the connection to exist") {
            app.forwards.connection(for: record) != nil
        }
        let connection = try XCTUnwrap(app.forwards.connection(for: record))
        let responder = Responder()
        responder.watch(connection)
        responders.append(responder)
        await eventually("the forward to run") {
            if case .running = app.forwards.status(of: record.itemId) { return true }
            if case .failed(let message) = app.forwards.status(of: record.itemId) {
                XCTFail(message)
                return true
            }
            return false
        }
        guard case .running(let port) = app.forwards.status(of: record.itemId) else { return 0 }
        return port
    }

    func testLocalRemoteAndDynamicForwardsCarryBytes() async throws {
        let sshd = try PrivateSshd()
        let echo = try EchoService()
        let hostId = try addHost(port: sshd.port, username: NSUserName(), key: try importClientKey())

        // Saved before connecting.
        let local = try saveForward(hostId: hostId, kind: "local", bindPort: try freeLoopbackPort(), destPort: echo.port)
        let localPort = try await start(local)
        XCTAssertEqual(try exchange(port: localPort, "through local"), "through local")

        // Saved after the connection is up, on the same shared connection: the core has to
        // read the vault when this is called, not when it connected.
        let dynamic = try saveForward(hostId: hostId, kind: "dynamic", bindPort: try freeLoopbackPort(), destPort: nil)
        let dynamicPort = try await start(dynamic)
        XCTAssertEqual(
            try exchange(port: dynamicPort, "through socks", socks: ("127.0.0.1", echo.port)),
            "through socks"
        )

        let remote = try saveForward(hostId: hostId, kind: "remote", bindPort: try freeLoopbackPort(), destPort: echo.port)
        let remotePort = try await start(remote)
        XCTAssertEqual(try exchange(port: remotePort, "through remote"), "through remote")

        XCTAssertEqual(app.pool.connections.count, 1, "all three share one connection")

        app.forwards.stop(local.itemId)
        XCTAssertEqual(app.forwards.status(of: local.itemId), .stopped)
        await eventually("the port to close") { !canConnect(port: localPort) }
        app.forwards.stop(dynamic.itemId)
        app.forwards.stop(remote.itemId)
        await eventually("the shared connection to go") { app.pool.connections.isEmpty }
    }

    func testAForwardReportsItsPortInUse() async throws {
        let sshd = try PrivateSshd()
        let echo = try EchoService()
        let hostId = try addHost(port: sshd.port, username: NSUserName(), key: try importClientKey())
        let record = try saveForward(hostId: hostId, kind: "local", bindPort: echo.port, destPort: echo.port)
        app.forwards.start(record)
        await eventually("the connection to exist") { app.forwards.connection(for: record) != nil }
        let responder = Responder()
        responder.watch(try XCTUnwrap(app.forwards.connection(for: record)))
        responders.append(responder)
        await eventually("the failure to show") {
            if case .failed = app.forwards.status(of: record.itemId) { return true }
            return false
        }
    }
}

/// Stands in for the view. No test creates one.
@MainActor
final class RecordingScreen: TerminalScreen {
    func show(bytes: [UInt8]) {}
    func show(text: String) {}
}

final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: [UInt8] = []

    func append(_ more: [UInt8]) {
        lock.lock()
        bytes.append(contentsOf: more)
        lock.unlock()
    }

    func clear() {
        lock.lock()
        bytes.removeAll()
        lock.unlock()
    }

    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return String(decoding: bytes, as: UTF8.self)
    }
}
