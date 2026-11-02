import Foundation
import XCTest

@testable import NetKittyLogic

enum TestEnvironment {
    static func value(_ name: String) throws -> String {
        guard let value = ProcessInfo.processInfo.environment[name], !value.isEmpty else {
            throw XCTSkip("\(name) is not set. Run scripts/integration-test.sh.")
        }
        return value
    }

    static func serverUrl() throws -> String { try value("NETKITTY_TEST_SERVER_URL") }
    static func fixtures() throws -> URL {
        URL(fileURLWithPath: try value("NETKITTY_TEST_SSH_FIXTURES"), isDirectory: true)
    }
}

/// A folder for one test. `FileManager.temporaryDirectory` ignores `TMPDIR`, so the scripts
/// name a folder of their own here and remove it when they finish. Run any other way, this
/// falls back to the system's temporary folder, and what a test leaves stays there.
func testFolder(_ prefix: String) -> URL {
    let base = ProcessInfo.processInfo.environment["NETKITTY_TEST_TMP"].map {
        URL(fileURLWithPath: $0, isDirectory: true)
    }
    return (base ?? FileManager.default.temporaryDirectory)
        .appendingPathComponent("\(prefix)\(UUID().uuidString)", isDirectory: true)
}

/// A device: its own database and secrets, pointed at the test server. Nothing is faked.
@MainActor
func makeDevice(
    server: String? = nil, secrets: SecretStore = MemorySecretStore(),
    directory: URL = testFolder("nk-")
) async throws -> AppModel {
    let app = AppModel(
        environment: AppEnvironment(
            dataDirectory: directory, secretStore: secrets, defaults: MemoryPreferences(),
            usesKeychain: false
        )
    )
    app.start()
    if let server {
        _ = try await app.setServer(url: server, allowInsecure: false)
    }
    return app
}

func uniqueEmail() -> String {
    "user-\(UUID().uuidString.lowercased())@example.com"
}

let strongPassword = "correct horse battery staple 42"

extension AppModel {
    /// Registers through the same flow the screens drive.
    @discardableResult
    func register(
        email: String, password: String, security: AccountSecurity
    ) async throws -> IssuedSecrets {
        let flow = RegisterFlow(app: self)
        flow.email = email
        flow.newPassword = password
        flow.confirmPassword = password
        flow.security = security
        await flow.prepare()
        if flow.needsVaultRemoval { throw CoreError.LocalVaultExists }
        if let error = flow.error { throw CoreError.Internal(reason: error) }
        let issued = try XCTUnwrap(flow.issued)
        flow.savedConfirmed = true
        await flow.commit()
        if let error = flow.error { throw CoreError.Internal(reason: error) }
        return issued
    }

    @discardableResult
    func changePassword(
        current: String, new: String, security: AccountSecurity
    ) async throws -> IssuedSecrets? {
        let flow = ChangePasswordFlow(app: self)
        flow.currentPassword = current
        flow.newPassword = new
        flow.confirmPassword = new
        flow.security = security
        await flow.prepare()
        if let error = flow.error { throw CoreError.Internal(reason: error) }
        let issued = flow.issued
        if flow.commitStep == .saveCredentials {
            flow.savedConfirmed = true
            await flow.commit()
        }
        return issued
    }
}

/// Polls on the main actor, for what only shows up through observation.
@MainActor
func eventually(
    timeout: TimeInterval = 15, _ what: String = "condition",
    file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool
) async {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(20))
    }
    XCTFail("timed out waiting for \(what)", file: file, line: line)
}

/// Answers whatever a connection asks, as a user at the sheets would.
@MainActor
final class Responder {
    enum Answer {
        case values([String])
        case cancel
    }

    private var script: [Answer]
    private(set) var authRequests: [AuthPromptRequest] = []
    private(set) var hostKeys: [PresentedHostKey] = []
    private var task: Task<Void, Never>?
    var trustHostKey = true

    init(answers: [Answer] = []) {
        script = answers
    }

    func watch(_ connection: ManagedConnection) {
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.respond(connection)
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
    }

    private func respond(_ connection: ManagedConnection) {
        switch connection.prompt {
        case .newHostKey(let key):
            hostKeys.append(key)
            connection.answerHostKey(trust: trustHostKey)
        case .auth(let request):
            authRequests.append(request)
            if script.isEmpty {
                connection.answerAuth(.cancelled)
                return
            }
            switch script.removeFirst() {
            case .values(let values): connection.answerAuth(.answers(values: values))
            case .cancel: connection.answerAuth(.cancelled)
            }
        case nil:
            break
        }
    }

    func stop() {
        task?.cancel()
    }
}

/// A private, unprivileged sshd, as core's `crates/netkitty-ssh/tests/openssh.rs` runs it.
final class PrivateSshd {
    let port: UInt16
    private let process = Process()
    let directory: URL

    init(hostKey: String = "host_a", extra: String = "", port requested: UInt16? = nil) throws {
        let binary = try TestEnvironment.value("NETKITTY_TEST_SSHD")
        let fixtures = try TestEnvironment.fixtures()
        directory = testFolder("nksshd-")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        port = try requested ?? freeLoopbackPort()

        func install(_ name: String, as target: String) throws -> URL {
            let url = directory.appendingPathComponent(target)
            try Data(contentsOf: fixtures.appendingPathComponent(name)).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return url
        }
        let key = try install(hostKey, as: "host_key")
        let authorized = try install("id_ed25519.pub", as: "authorized_keys")
        let sftpServer = "/usr/libexec/sftp-server"
        // A plain /bin/sh for every session, so that no login shell runs the user's dotfiles.
        let session = directory.appendingPathComponent("session.sh")
        try """
            #!/bin/sh
            case "$SSH_ORIGINAL_COMMAND" in
              *sftp-server*) exec \(sftpServer) ;;
              "") PS1='$ ' exec /bin/sh -i ;;
              *) exec /bin/sh -c "$SSH_ORIGINAL_COMMAND" ;;
            esac

            """.write(to: session, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: session.path)
        let config = """
            \(extra)Port \(port)
            ListenAddress 127.0.0.1
            HostKey \(key.path)
            PidFile \(directory.appendingPathComponent("sshd.pid").path)
            AuthorizedKeysFile \(authorized.path)
            StrictModes no
            UsePAM no
            PasswordAuthentication no
            AllowTcpForwarding yes
            GatewayPorts no
            ForceCommand \(session.path)
            Subsystem sftp \(sftpServer)

            """
        let configURL = directory.appendingPathComponent("sshd_config")
        try config.write(to: configURL, atomically: true, encoding: .utf8)

        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["-D", "-e", "-f", configURL.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()

        for _ in 0..<200 {
            if canConnect(port: port) { return }
            Thread.sleep(forTimeInterval: 0.025)
        }
        throw XCTSkip("sshd did not start")
    }

    func stop() {
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
    }

    deinit {
        stop()
        try? FileManager.default.removeItem(at: directory)
    }
}

func freeLoopbackPort() throws -> UInt16 {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    defer { close(fd) }
    var address = loopback(port: 0)
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let bound = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, length) }
    }
    guard bound == 0 else { throw XCTSkip("no free port") }
    _ = withUnsafeMutablePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
    }
    return UInt16(bigEndian: address.sin_port)
}

func loopback(port: UInt16) -> sockaddr_in {
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    address.sin_port = port.bigEndian
    return address
}

func canConnect(port: UInt16) -> Bool {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    defer { close(fd) }
    var address = loopback(port: port)
    let length = socklen_t(MemoryLayout<sockaddr_in>.size)
    return withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, length) == 0 }
    }
}

/// Accepts one connection and never says a word, and reports when the client goes away.
/// A test polls these, because blocking the main actor would stop the connect itself.
final class SilentServer: @unchecked Sendable {
    let port: UInt16
    private let listener: Int32
    private let lock = NSLock()
    private var accepted = false
    private var closed = false

    init() throws {
        let listening = socket(AF_INET, SOCK_STREAM, 0)
        var address = loopback(port: 0)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listening, $0, length) }
        }
        listen(listening, 8)
        _ = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(listening, $0, &length)
            }
        }
        listener = listening
        port = UInt16(bigEndian: address.sin_port)
        Thread.detachNewThread { [self] in
            let client = accept(listening, nil, nil)
            guard client >= 0 else { return }
            lock.withLock { accepted = true }
            var buffer = [UInt8](repeating: 0, count: 1024)
            // The client's banner arrives, and then EOF once it really hangs up.
            while read(client, &buffer, buffer.count) > 0 {}
            close(client)
            lock.withLock { closed = true }
        }
    }

    var hasClient: Bool { lock.withLock { accepted } }
    var clientHungUp: Bool { lock.withLock { closed } }

    deinit {
        close(listener)
    }
}

/// A plain blocking TCP echo service, for proving a forward carries bytes.
final class EchoService: @unchecked Sendable {
    let port: UInt16
    private let listener: Int32
    private let lock = NSLock()
    private var stopped = false

    init() throws {
        let listening = socket(AF_INET, SOCK_STREAM, 0)
        var address = loopback(port: 0)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        var one: Int32 = 1
        setsockopt(listening, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        _ = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listening, $0, length) }
        }
        listen(listening, 8)
        _ = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(listening, $0, &length)
            }
        }
        listener = listening
        port = UInt16(bigEndian: address.sin_port)
        Thread.detachNewThread {
            while true {
                let client = accept(listening, nil, nil)
                if client < 0 { return }
                Thread.detachNewThread {
                    var buffer = [UInt8](repeating: 0, count: 4096)
                    while true {
                        let count = read(client, &buffer, buffer.count)
                        if count <= 0 { break }
                        _ = write(client, buffer, count)
                    }
                    close(client)
                }
            }
        }
    }

    deinit {
        close(listener)
    }
}

/// Sends a line through `port` and returns what comes back.
func exchange(port: UInt16, _ message: String, socks: (host: String, port: UInt16)? = nil) throws -> String {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    defer { close(fd) }
    var timeout = timeval(tv_sec: 10, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    var address = loopback(port: port)
    let length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let connected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, length) }
    }
    guard connected == 0 else {
        throw NSError(domain: "exchange", code: Int(errno))
    }

    func readExactly(_ count: Int) throws -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: count)
        var filled = 0
        while filled < count {
            let got = buffer.withUnsafeMutableBytes { pointer in
                read(fd, pointer.baseAddress! + filled, count - filled)
            }
            guard got > 0 else { throw NSError(domain: "exchange", code: -1) }
            filled += got
        }
        return buffer
    }

    if let socks {
        // SOCKS5: no auth, then CONNECT by IPv4 address.
        _ = write(fd, [0x05, 0x01, 0x00] as [UInt8], 3)
        let greeting = try readExactly(2)
        guard greeting == [0x05, 0x00] else { throw NSError(domain: "socks", code: 1) }
        let parts = socks.host.split(separator: ".").compactMap { UInt8($0) }
        let request: [UInt8] =
            [0x05, 0x01, 0x00, 0x01] + parts + [UInt8(socks.port >> 8), UInt8(socks.port & 0xFF)]
        _ = write(fd, request, request.count)
        let reply = try readExactly(10)
        guard reply[1] == 0 else { throw NSError(domain: "socks", code: Int(reply[1])) }
    }

    let bytes = Array(message.utf8)
    _ = write(fd, bytes, bytes.count)
    return String(decoding: try readExactly(bytes.count), as: UTF8.self)
}
