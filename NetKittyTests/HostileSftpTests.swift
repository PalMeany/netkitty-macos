import Foundation
import XCTest

@testable import NetKittyLogic

/// A server that lists whatever a test tells it to. It records every local path the app
/// asks to write, which is the thing that must never leave the chosen folder.
private final class HostileSftp: SftpSessionProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var listings: [String: [RemoteEntry]]
    private(set) var writes: [String] = []
    private(set) var uploads: [String] = []
    private(set) var changes: [String] = []
    private let infiniteDepth: Bool

    init(listings: [String: [RemoteEntry]] = [:], infiniteDepth: Bool = false) {
        self.listings = listings
        self.infiniteDepth = infiniteDepth
    }

    private func record(_ path: String) {
        lock.withLock { changes.append(path) }
    }

    func canonicalize(path: String) async throws -> String { "/home/victim" }

    func list(path: String) async throws -> [RemoteEntry] {
        if infiniteDepth {
            return [entry("deeper", path: path + "/deeper", kind: .directory)]
        }
        return listings[path] ?? []
    }

    func stat(path: String) async throws -> RemoteEntry { entry("x", path: path, kind: .file) }
    func mkdir(path: String) async throws {}
    func rename(from: String, to: String) async throws { record(from) }
    func delete(path: String) async throws { record(path) }
    func chmod(path: String, mode: UInt32) async throws { record(path) }
    func close() async throws {}

    func upload(
        localPath: String, remotePath: String, delegate: TransferDelegate?, cancel: CancelHandle?
    ) async throws -> UInt64 {
        lock.withLock { uploads.append(remotePath) }
        return 0
    }

    func download(
        remotePath: String, localPath: String, delegate: TransferDelegate?, cancel: CancelHandle?
    ) async throws -> UInt64 {
        lock.withLock { writes.append(localPath) }
        return 0
    }
}

private func entry(_ name: String, path: String? = nil, kind: RemoteEntryKind) -> RemoteEntry {
    RemoteEntry(
        name: name, path: path ?? "/srv/\(name)", kind: kind, size: 1, permissions: nil,
        modifiedSecs: nil, unsafeName: false
    )
}

/// What the core hands over for a name no file should have: no path, and flagged.
private func unsafeEntry(_ name: String) -> RemoteEntry {
    RemoteEntry(
        name: name, path: "", kind: .file, size: 1, permissions: nil, modifiedSecs: nil,
        unsafeName: true
    )
}

@MainActor
final class HostileSftpTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = testFolder("nk-hostile-")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func browser(_ sftp: HostileSftp) async throws -> SftpBrowserModel {
        let model = SftpBrowserModel(hostId: "h", title: "t", pool: ConnectionPool())
        await model.attach(sftp: sftp)
        return model
    }

    private var root: String { folder.standardizedFileURL.resolvingSymlinksInPath().path + "/" }

    func testRemoteBackAndForward() async throws {
        let sftp = HostileSftp(listings: [
            "/home/victim": [entry("srv", path: "/srv", kind: .directory)],
            "/srv": [entry("app", path: "/srv/app", kind: .directory)],
        ])
        let model = try await browser(sftp)
        XCTAssertEqual(model.path, "/home/victim")
        XCTAssertFalse(model.history.canGoBack, "the first listing is not a step")
        await model.open(model.entries[0])
        await model.open(model.entries[0])
        XCTAssertEqual(model.path, "/srv/app")
        await model.goBack()
        await model.goBack()
        XCTAssertEqual(model.path, "/home/victim")
        await model.goForward()
        XCTAssertEqual(model.path, "/srv")
        XCTAssertTrue(model.history.canGoForward)
    }

    func testTraversalNamesAreRefusedAndReportedVisibly() async throws {
        let sftp = HostileSftp()
        let model = try await browser(sftp)
        let refused = await model.download(
            [
                entry("../../../.ssh/authorized_keys", kind: .file),
                entry("sub/dir/x", kind: .file),
                entry("..\\..\\evil.exe", kind: .file),
                entry("\u{202E}txt.exe", kind: .file),
                entry("fine.txt", kind: .file),
            ],
            to: folder
        )
        XCTAssertEqual(refused.count, 4)
        XCTAssertEqual(sftp.writes, [root + "fine.txt"])
        XCTAssertTrue(refused.contains("⟦U+202E⟧txt.exe"), "the spoof shows in the message")
        XCTAssertNotNil(model.errorMessage)
    }

    func testAHostileNameInsideAFolderDownloadIsRefusedToo() async throws {
        let sftp = HostileSftp(listings: [
            "/srv/dir": [
                entry("../escape", path: "/srv/dir/../escape", kind: .file),
                entry("../up", path: "/srv/dir/../up", kind: .directory),
                entry("ok.txt", path: "/srv/dir/ok.txt", kind: .file),
            ]
        ])
        let model = try await browser(sftp)
        let refused = await model.download([entry("dir", path: "/srv/dir", kind: .directory)], to: folder)
        XCTAssertEqual(refused.count, 2)
        XCTAssertEqual(sftp.writes, [root + "dir/ok.txt"])
        let parent = folder.deletingLastPathComponent()
        XCTAssertFalse(FileManager.default.fileExists(atPath: parent.appendingPathComponent("up").path))
    }

    func testAHostileFolderNameIsNeverCreated() async throws {
        let model = try await browser(HostileSftp())
        await model.download([entry("../made-it-out", kind: .directory)], to: folder)
        let parent = folder.deletingLastPathComponent()
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: parent.appendingPathComponent("made-it-out").path)
        )
    }

    func testEndlessFoldersStopAtTheDepthLimit() async throws {
        let sftp = HostileSftp(infiniteDepth: true)
        let model = try await browser(sftp)
        let refused = await model.download([entry("deeper", kind: .directory)], to: folder)
        XCTAssertEqual(refused.count, 1, "it stops instead of recursing forever")
    }

    func testADeviceOrPipeIsNeverRead() async throws {
        let sftp = HostileSftp()
        let model = try await browser(sftp)
        let refused = await model.download([entry("fifo", kind: .other)], to: folder)
        XCTAssertEqual(refused, ["fifo"])
        XCTAssertTrue(sftp.writes.isEmpty)
    }

    func testAnUnsafeEntryIsListedButNeverActedOn() async throws {
        let sftp = HostileSftp()
        let model = try await browser(sftp)
        let hostile = unsafeEntry("a/b\u{1B}[2J")
        let refused = await model.download([hostile], to: folder)
        XCTAssertEqual(refused, ["a/b⟦U+001B⟧[2J"], "it shows, escaped")
        XCTAssertTrue(sftp.writes.isEmpty)
        XCTAssertTrue(model.collisions(downloading: [hostile], to: folder).isEmpty)

        await model.delete([hostile])
        await model.rename(hostile, to: "x")
        await model.chmod(hostile, mode: 0o777)
        await model.open(hostile)
        XCTAssertTrue(sftp.changes.isEmpty, "an empty path must never reach the server")
    }

    func testSeveralUnsafeEntriesKeepTheirOwnRows() {
        let sorted = SftpBrowserModel.sorted([unsafeEntry("a/b"), unsafeEntry("c/d")])
        XCTAssertEqual(sorted.count, 2, "they all have an empty path")
        XCTAssertEqual(Set(sorted.map(\.rowId)).count, 2)
    }

    func testAPathListedTwiceIsOneRow() {
        let sorted = SftpBrowserModel.sorted([
            entry("a", path: "/srv/a", kind: .file), entry("a", path: "/srv/a", kind: .file),
            entry("..", path: "/srv/..", kind: .directory),
        ])
        XCTAssertEqual(sorted.map(\.path), ["/srv/a"])
    }

    func testReplacingALocalFileIsTheUsersCall() async throws {
        try Data().write(to: folder.appendingPathComponent("taken.txt"))
        let model = try await browser(HostileSftp())
        XCTAssertEqual(
            model.collisions(
                downloading: [entry("taken.txt", kind: .file), entry("new.txt", kind: .file)],
                to: folder
            ),
            ["taken.txt"]
        )
    }

    func testALinkInsideAnUploadedFolderIsNotFollowed() async throws {
        let tree = folder.appendingPathComponent("tree", isDirectory: true)
        try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: tree.appendingPathComponent("file.txt"))
        try FileManager.default.createSymbolicLink(
            at: tree.appendingPathComponent("loop"), withDestinationURL: tree
        )
        let sftp = HostileSftp()
        let model = try await browser(sftp)
        await model.upload([tree])
        XCTAssertEqual(sftp.uploads, ["/home/victim/tree/file.txt"])
    }

    func testCancellingBeforeAnythingStartedReturnsToClosed() async throws {
        let model = SftpBrowserModel(hostId: "h", title: "t", pool: ConnectionPool())
        XCTAssertEqual(model.phase, .connecting)
        model.cancelConnecting()
        XCTAssertEqual(model.phase, .closed)
    }

    func testAFolderDownloadMergesButAFileInTheWayIsRefused() async throws {
        try Data().write(to: folder.appendingPathComponent("taken"))
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("existing"), withIntermediateDirectories: true
        )
        let sftp = HostileSftp(listings: [
            "/srv/existing": [entry("a.txt", path: "/srv/existing/a.txt", kind: .file)]
        ])
        let model = try await browser(sftp)
        let refused = await model.download(
            [entry("existing", kind: .directory), entry("taken", kind: .directory)], to: folder
        )
        XCTAssertEqual(refused, ["taken"])
        XCTAssertEqual(sftp.writes, [root + "existing/a.txt"])
    }
}
