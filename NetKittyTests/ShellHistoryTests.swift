import Foundation
import XCTest

@testable import NetKittyLogic

/// Fixtures only: no history file from this Mac or any real server is read.
final class ShellHistoryTests: XCTestCase {
    private func data(_ text: String) -> Data { Data(text.utf8) }

    func testBashPlainAndWithTimestamps() {
        let parsed = ShellHistory.parseBash(data("ls -la\n\n#1700000000\nsudo apt update\r\n  git status  \n#nope\n"))
        XCTAssertEqual(parsed.map(\.command), ["ls -la", "sudo apt update", "git status", "#nope"])
        XCTAssertNil(parsed[0].date)
        XCTAssertEqual(parsed[1].date, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertNil(parsed[2].date)
    }

    func testZshExtendedWithCommandsOverSeveralLines() {
        let text = """
            : 1700000000:0;cd /srv
            : 1700000100:3;for f in *.log; do\\
              gzip "$f"\\
            done
            : 1700000200:0;echo "a\\\\"
            plain line
            : bad header;still a command

            """
        let parsed = ShellHistory.parseZsh(data(text))
        XCTAssertEqual(parsed.map(\.command), [
            "cd /srv",
            "for f in *.log; do\n  gzip \"$f\"\ndone",
            "echo \"a\\\\\"",
            "plain line",
            ": bad header;still a command",
        ])
        XCTAssertEqual(parsed[1].date, Date(timeIntervalSince1970: 1_700_000_100))
        XCTAssertNil(parsed[3].date)
    }

    func testZshMetafiedBytesAreRestored() {
        // "é" is C3 A9; zsh writes A9 as 83 89 (0x89 ^ 0x20 = 0xA9).
        let bytes: [UInt8] = Array(": 1700000000:0;echo caf".utf8) + [0xC3, 0x83, 0x89] + Array("\n".utf8)
        XCTAssertEqual(ShellHistory.parseZsh(Data(bytes)).map(\.command), ["echo café"])
    }

    func testControlCharactersAndJunkAreLeftOut() {
        let text = "echo ok\nprintf '\u{1B}]52;c;aGk=\u{07}'\nbad\u{9B}31m\n" + String(repeating: "x", count: 5000) + "\n"
        var bytes = Array(text.utf8)
        bytes += [0xFF, 0xFE] + Array("\n".utf8)
        XCTAssertEqual(ShellHistory.parseBash(Data(bytes)).map(\.command), ["echo ok"])
        XCTAssertEqual(ShellHistory.clean("a\tb"), "a\tb")
        XCTAssertNil(ShellHistory.clean("   "))
    }

    func testMergeIsNewestFirstAndEachCommandOnce() {
        let zsh = [
            ShellHistory.Parsed(command: "make", date: Date(timeIntervalSince1970: 100)),
            ShellHistory.Parsed(command: "ls", date: Date(timeIntervalSince1970: 300)),
            ShellHistory.Parsed(command: "make", date: Date(timeIntervalSince1970: 500)),
        ]
        // Bash has no times: its lines take the file's date, in file order.
        let bash = [
            ShellHistory.Parsed(command: "top", date: nil),
            ShellHistory.Parsed(command: "ls", date: nil),
            ShellHistory.Parsed(command: "df -h", date: nil),
        ]
        let merged = ShellHistory.merge([
            (zsh, Date(timeIntervalSince1970: 600)), (bash, Date(timeIntervalSince1970: 400)),
        ])
        XCTAssertEqual(merged.map(\.command), ["make", "df -h", "ls", "top"])
        XCTAssertEqual(merged.first?.date, Date(timeIntervalSince1970: 500))
        XCTAssertEqual(ShellHistory.merge([(bash, nil)], limit: 2).map(\.command), ["df -h", "ls"])
        XCTAssertEqual(ShellHistory.matching(merged, query: "DF").map(\.command), ["df -h"])
        XCTAssertEqual(ShellHistory.matching(merged, query: "").count, 4)
    }

    func testLoadsBothFilesFromHomeAndLeavesNothingBehind() async throws {
        let scratch = testFolder("netkitty-shell-history-")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let server = HistoryServer(files: [
            "/home/ops/.zsh_history": (data(": 1700000000:0;uptime\n: 1700000500:0;journalctl -f\n"), 1_700_000_600),
            "/home/ops/.bash_history": (data("uptime\nfree -m\n"), 1_600_000_000),
        ])
        let loaded = try await ShellHistory.load(from: server, scratch: scratch)
        XCTAssertEqual(loaded.files, [".zsh_history", ".bash_history"])
        XCTAssertEqual(loaded.entries.map(\.command), ["journalctl -f", "uptime", "free -m"])
        XCTAssertTrue(loaded.skipped.isEmpty)
        // The downloads are gone once read.
        let left = (try? FileManager.default.contentsOfDirectory(atPath: scratch.path)) ?? []
        XCTAssertEqual(left, [])
    }

    func testMissingHugeAndOddFilesAreSkipped() async throws {
        let scratch = testFolder("netkitty-shell-history-")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let server = HistoryServer(
            files: ["/home/ops/.bash_history": (data("ls\n"), 0)],
            sizes: ["/home/ops/.bash_history": ShellHistory.fileLimit + 1])
        let loaded = try await ShellHistory.load(from: server, scratch: scratch)
        XCTAssertTrue(loaded.entries.isEmpty)
        XCTAssertEqual(loaded.skipped, [".bash_history is over 8 MB"])
        XCTAssertEqual(server.downloads, [])
    }

    @MainActor
    func testTheCacheKeepsEachHostUntilCleared() async throws {
        let cache = HostHistoryCache()
        let server = HistoryServer(files: ["/home/ops/.bash_history": (data("whoami\n"), 0)])
        cache.load(hostId: "h1", scratch: testFolder("netkitty-shell-history-")) { server }
        XCTAssertEqual(cache.state(for: "h1"), .loading)
        for _ in 0..<200 where cache.state(for: "h1") == .loading {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard case .loaded(let loaded)? = cache.state(for: "h1") else {
            return XCTFail("not loaded: \(String(describing: cache.state(for: "h1")))")
        }
        XCTAssertEqual(loaded.entries.map(\.command), ["whoami"])
        XCTAssertTrue(server.closed)
        XCTAssertNil(cache.state(for: "h2"))
        cache.clear()
        XCTAssertNil(cache.state(for: "h1"))
    }
}

/// A server whose home holds the given files. Anything else does not exist.
private final class HistoryServer: SftpSessionProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private let files: [String: (Data, UInt32)]
    private let sizes: [String: UInt64]
    private var _downloads: [String] = []
    private var _closed = false

    var downloads: [String] { lock.withLock { _downloads } }
    var closed: Bool { lock.withLock { _closed } }

    init(files: [String: (Data, UInt32)], sizes: [String: UInt64] = [:]) {
        self.files = files
        self.sizes = sizes
    }

    struct Missing: Error {}

    func canonicalize(path: String) async throws -> String { "/home/ops" }

    func stat(path: String) async throws -> RemoteEntry {
        guard let file = files[path] else { throw Missing() }
        return RemoteEntry(
            name: (path as NSString).lastPathComponent, path: path, kind: .file,
            size: sizes[path] ?? UInt64(file.0.count), permissions: 0o600, modifiedSecs: file.1,
            unsafeName: false)
    }

    func download(
        remotePath: String, localPath: String, delegate: TransferDelegate?, cancel: CancelHandle?
    ) async throws -> UInt64 {
        guard let file = files[remotePath] else { throw Missing() }
        lock.withLock { _downloads.append(remotePath) }
        try file.0.write(to: URL(fileURLWithPath: localPath))
        return UInt64(file.0.count)
    }

    func close() async throws { lock.withLock { _closed = true } }
    func list(path: String) async throws -> [RemoteEntry] { [] }
    func mkdir(path: String) async throws {}
    func rename(from: String, to: String) async throws {}
    func delete(path: String) async throws {}
    func chmod(path: String, mode: UInt32) async throws {}
    func upload(
        localPath: String, remotePath: String, delegate: TransferDelegate?, cancel: CancelHandle?
    ) async throws -> UInt64 { 0 }
}
