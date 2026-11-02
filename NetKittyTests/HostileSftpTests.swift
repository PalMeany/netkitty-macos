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
    private let infiniteDepth: Bool

    init(listings: [String: [RemoteEntry]] = [:], infiniteDepth: Bool = false) {
        self.listings = listings
        self.infiniteDepth = infiniteDepth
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
    func rename(from: String, to: String) async throws {}
    func delete(path: String) async throws {}
    func chmod(path: String, mode: UInt32) async throws {}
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
        modifiedSecs: nil
    )
}

@MainActor
final class HostileSftpTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("nk-hostile-\(UUID().uuidString)", isDirectory: true)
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

    func testCancellingWhileOpeningReturnsToClosed() async throws {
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
