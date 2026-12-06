import Foundation
import XCTest

@testable import NetKittyLogic

/// A host's files in memory: folders and file contents by path. It records where files
/// went on this Mac on the way through, and what was written on the server.
private final class MemorySftp: SftpSessionProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: Data]
    private var folders: Set<String>
    private(set) var stagedAt: [String] = []
    private(set) var uploads: [String] = []
    private let home: String
    /// Runs inside each download, before it returns.
    var duringDownload: (@Sendable () async -> Void)?
    var downloadError: Error?

    init(home: String, folders: Set<String>, files: [String: Data] = [:]) {
        self.home = home
        self.folders = folders.union([home, "/"])
        self.files = files
    }

    func content(_ path: String) -> Data? { lock.withLock { files[path] } }
    func isFolder(_ path: String) -> Bool { lock.withLock { folders.contains(path) } }

    func canonicalize(path: String) async throws -> String { home }

    func list(path: String) async throws -> [RemoteEntry] {
        lock.withLock {
            let dirs = folders.filter { $0 != path && RemotePath.parent(of: $0) == path }
                .map { entry($0, kind: .directory) }
            let plain = files.filter { RemotePath.parent(of: $0.key) == path }
                .map { entry($0.key, kind: .file, size: UInt64($0.value.count)) }
            return dirs + plain
        }
    }

    func stat(path: String) async throws -> RemoteEntry {
        try lock.withLock {
            if folders.contains(path) { return entry(path, kind: .directory) }
            if let data = files[path] { return entry(path, kind: .file, size: UInt64(data.count)) }
            throw CoreError.Ssh(reason: "no such file")
        }
    }

    func mkdir(path: String) async throws {
        try lock.withLock {
            guard folders.contains(RemotePath.parent(of: path)) else {
                throw CoreError.Ssh(reason: "no parent")
            }
            folders.insert(path)
        }
    }

    func rename(from: String, to: String) async throws {}
    func delete(path: String) async throws {}
    func chmod(path: String, mode: UInt32) async throws {}
    func close() async throws {}

    func download(
        remotePath: String, localPath: String, delegate: TransferDelegate?, cancel: CancelHandle?
    ) async throws -> UInt64 {
        if let downloadError { throw downloadError }
        guard let data = content(remotePath) else { throw CoreError.Ssh(reason: "no such file") }
        try data.write(to: URL(fileURLWithPath: localPath))
        lock.withLock { stagedAt.append(localPath) }
        delegate?.onProgress(doneBytes: UInt64(data.count), totalBytes: UInt64(data.count))
        await duringDownload?()
        return UInt64(data.count)
    }

    func upload(
        localPath: String, remotePath: String, delegate: TransferDelegate?, cancel: CancelHandle?
    ) async throws -> UInt64 {
        let data = try Data(contentsOf: URL(fileURLWithPath: localPath))
        try lock.withLock {
            guard folders.contains(RemotePath.parent(of: remotePath)) else {
                throw CoreError.Ssh(reason: "no parent")
            }
            files[remotePath] = data
            uploads.append(remotePath)
        }
        return UInt64(data.count)
    }
}

private func entry(_ path: String, kind: RemoteEntryKind, size: UInt64? = nil, name: String? = nil) -> RemoteEntry {
    RemoteEntry(
        name: name ?? String(path.split(separator: "/").last ?? ""), path: path, kind: kind,
        size: size, permissions: nil, modifiedSecs: nil, unsafeName: false)
}

@MainActor
final class RemoteCopyTests: XCTestCase {
    private var staging: URL!

    override func setUpWithError() throws {
        staging = testFolder("nk-copy-")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: staging)
    }

    private func pane(_ sftp: MemorySftp, host: String) async -> SftpBrowserModel {
        let model = SftpBrowserModel(hostId: host, title: host, pool: ConnectionPool())
        model.stagingRoot = staging
        await model.attach(sftp: sftp)
        return model
    }

    private func stagingIsEmpty() throws -> Bool {
        try FileManager.default.contentsOfDirectory(atPath: staging.path).isEmpty
    }

    // MARK: Names and progress

    func testKeepBothNamesAsFinderDoes() {
        XCTAssertEqual(RemoteCopy.keepBothName(for: "a.txt", taken: []), "a.txt")
        XCTAssertEqual(RemoteCopy.keepBothName(for: "a.txt", taken: ["a.txt"]), "a 2.txt")
        XCTAssertEqual(RemoteCopy.keepBothName(for: "a.txt", taken: ["a.txt", "a 2.txt"]), "a 3.txt")
        XCTAssertEqual(RemoteCopy.keepBothName(for: "logs", taken: ["logs"]), "logs 2")
        XCTAssertEqual(RemoteCopy.keepBothName(for: ".bashrc", taken: [".bashrc"]), ".bashrc 2")
        XCTAssertEqual(RemoteCopy.keepBothName(for: "a.tar.gz", taken: ["a.tar.gz"]), "a.tar 2.gz")
    }

    func testThePlanSkipsReplacesOrKeepsBoth() {
        let names = ["a", "b", "a"]
        XCTAssertEqual(RemoteCopy.plan(names, existing: ["a"], choice: .skip), [nil, "b", nil])
        XCTAssertEqual(RemoteCopy.plan(names, existing: ["a"], choice: .replace), ["a", "b", "a"])
        XCTAssertEqual(
            RemoteCopy.plan(names, existing: ["a"], choice: .keepBoth), ["a 2", "b", "a 3"],
            "two copies kept both never share a name")
    }

    func testProgressFillsInTwoHalves() {
        XCTAssertEqual(RemoteCopy.progress(upload: false, done: 50, total: 100).done, 50)
        XCTAssertEqual(RemoteCopy.progress(upload: false, done: 50, total: 100).total, 200)
        XCTAssertEqual(RemoteCopy.progress(upload: true, done: 50, total: 100).done, 150)
        XCTAssertEqual(RemoteCopy.progress(upload: true, done: 100, total: 100).done, 200)
        XCTAssertNil(RemoteCopy.progress(upload: false, done: 5, total: nil).total)
        XCTAssertEqual(RemoteCopy.progress(upload: true, done: 1, total: .max).total, .max)
    }

    func testInsideAFolder() {
        XCTAssertTrue(RemotePath.isSameOrInside("/srv/app", "/srv/app"))
        XCTAssertTrue(RemotePath.isSameOrInside("/srv/app/x", "/srv/app/"))
        XCTAssertFalse(RemotePath.isSameOrInside("/srv/apple", "/srv/app"))
        XCTAssertFalse(RemotePath.isSameOrInside("/srv", "/srv/app"))
    }

    func testADragNamesAPaneAndARow() {
        let payload = RemoteCopy.DragPayload(pane: UUID(), row: "/srv/a b.txt")
        XCTAssertEqual(RemoteCopy.DragPayload.decode(payload.encoded), payload)
        XCTAssertNil(RemoteCopy.DragPayload.decode(Data("nope".utf8)))
    }

    // MARK: Copies

    func testAFileGoesFromOneHostToAnotherAndLeavesNothingOnThisMac() async throws {
        let a = MemorySftp(home: "/home/a", folders: [], files: ["/home/a/report.pdf": Data("pdf".utf8)])
        let b = MemorySftp(home: "/home/b", folders: [])
        let source = await pane(a, host: "a")
        let target = await pane(b, host: "b")
        let refused = await target.copyIn(source.entries, from: source)
        XCTAssertEqual(refused, [])
        XCTAssertEqual(b.content("/home/b/report.pdf"), Data("pdf".utf8))
        XCTAssertEqual(target.transfers.count, 1)
        XCTAssertEqual(target.transfers[0].direction, .copy)
        XCTAssertEqual(target.transfers[0].state, .finished)
        XCTAssertTrue(target.entries.contains { $0.name == "report.pdf" }, "the target lists it")
        XCTAssertTrue(a.stagedAt.allSatisfy { $0.hasPrefix(staging.path) }, "it waited in the private folder")
        XCTAssertFalse(a.stagedAt[0].contains("report"), "no server name becomes a local path")
        XCTAssertTrue(try stagingIsEmpty(), "and was deleted once sent")
    }

    func testAFolderIsCopiedWithEverythingInIt() async throws {
        let a = MemorySftp(
            home: "/home/a", folders: ["/home/a/site", "/home/a/site/css"],
            files: ["/home/a/site/index.html": Data("i".utf8), "/home/a/site/css/a.css": Data("c".utf8)])
        let b = MemorySftp(home: "/srv", folders: [])
        let source = await pane(a, host: "a")
        let target = await pane(b, host: "b")
        await target.copyIn(source.entries, from: source)
        XCTAssertTrue(b.isFolder("/srv/site/css"))
        XCTAssertEqual(b.content("/srv/site/index.html"), Data("i".utf8))
        XCTAssertEqual(b.content("/srv/site/css/a.css"), Data("c".utf8))
        XCTAssertEqual(target.transfers.count, 2)
        XCTAssertTrue(try stagingIsEmpty())
    }

    func testCollisionsAndTheThreeChoices() async throws {
        let a = MemorySftp(home: "/a", folders: [], files: ["/a/x.txt": Data("new".utf8)])
        let b = MemorySftp(home: "/b", folders: [], files: ["/b/x.txt": Data("old".utf8)])
        let source = await pane(a, host: "a")
        let target = await pane(b, host: "b")
        XCTAssertEqual(target.collisions(copying: source.entries), ["x.txt"])

        await target.copyIn(source.entries, from: source, choice: .skip)
        XCTAssertEqual(b.content("/b/x.txt"), Data("old".utf8))
        XCTAssertTrue(target.transfers.isEmpty)

        await target.copyIn(source.entries, from: source, choice: .keepBoth)
        XCTAssertEqual(b.content("/b/x.txt"), Data("old".utf8))
        XCTAssertEqual(b.content("/b/x 2.txt"), Data("new".utf8))

        await target.copyIn(source.entries, from: source, choice: .replace)
        XCTAssertEqual(b.content("/b/x.txt"), Data("new".utf8))
    }

    func testAHostileNameFromOneServerNeverBecomesAPathOnTheOther() async throws {
        let a = MemorySftp(home: "/a", folders: ["/a/dir"], files: ["/a/dir/ok": Data("1".utf8)])
        let b = MemorySftp(home: "/b", folders: [])
        let source = await pane(a, host: "a")
        let target = await pane(b, host: "b")
        let hostile = [
            entry("/a/dir/ok", kind: .file, name: "../../etc/passwd"),
            entry("/a/x", kind: .file, name: "\u{202E}txt.exe"),
            RemoteEntry(
                name: "a/b", path: "", kind: .file, size: 1, permissions: nil, modifiedSecs: nil,
                unsafeName: true),
            entry("/a/fifo", kind: .other),
        ]
        let refused = await target.copyIn(hostile, from: source)
        XCTAssertEqual(refused.count, 4)
        XCTAssertTrue(b.uploads.isEmpty)
        XCTAssertNotNil(target.errorMessage)
    }

    func testAFolderCantBeCopiedIntoItselfOnOneHost() async throws {
        let a = MemorySftp(home: "/a", folders: ["/a/dir"], files: ["/a/dir/f": Data("1".utf8)])
        let left = await pane(a, host: "same")
        let right = await pane(a, host: "same")
        await right.navigate(to: "/a/dir")
        let refused = await right.copyIn(left.entries, from: left)
        XCTAssertEqual(refused, ["dir (into itself)"])
        XCTAssertFalse(a.isFolder("/a/dir/dir"))
    }

    func testCopiesWithinOneHostKeepBoth() async throws {
        let a = MemorySftp(home: "/a", folders: ["/a/b"], files: ["/a/f.txt": Data("1".utf8)])
        let left = await pane(a, host: "same")
        let right = await pane(a, host: "same")
        let file = left.entries.filter { $0.name == "f.txt" }
        await right.copyIn(file, from: left, choice: .replace)
        XCTAssertTrue(right.transfers.isEmpty, "a file over itself is left alone")
        await right.copyIn(file, from: left, choice: .keepBoth)
        XCTAssertEqual(a.content("/a/f 2.txt"), Data("1".utf8))
        await right.navigate(to: "/a/b")
        await right.copyIn(file, from: left)
        XCTAssertEqual(a.content("/a/b/f.txt"), Data("1".utf8))
    }

    func testCancellingAfterTheDownloadNeverUploads() async throws {
        let a = MemorySftp(home: "/a", folders: [], files: ["/a/big": Data("x".utf8)])
        let b = MemorySftp(home: "/b", folders: [])
        let source = await pane(a, host: "a")
        let target = await pane(b, host: "b")
        a.duringDownload = { @MainActor [weak target] in target?.transfers.first?.cancel() }
        await target.copyIn(source.entries, from: source)
        XCTAssertEqual(target.transfers.first?.state, .cancelled)
        XCTAssertTrue(b.uploads.isEmpty)
        XCTAssertTrue(try stagingIsEmpty())
    }

    func testAFailedDownloadIsShownAndCleanedUp() async throws {
        let a = MemorySftp(home: "/a", folders: [], files: ["/a/f": Data("x".utf8)])
        a.downloadError = CoreError.Ssh(reason: "permission denied")
        let b = MemorySftp(home: "/b", folders: [])
        let source = await pane(a, host: "a")
        let target = await pane(b, host: "b")
        await target.copyIn(source.entries, from: source)
        guard case .failed? = target.transfers.first?.state else {
            return XCTFail("expected a failure, got \(String(describing: target.transfers.first?.state))")
        }
        XCTAssertTrue(try stagingIsEmpty())
    }

    // MARK: Panes

    func testEitherPaneCanBeThisMacOrAHost() {
        var made: [String] = []
        let panes = SftpPanes(
            local: LocalBrowserModel(folder: staging),
            makeLocal: { LocalBrowserModel(folder: self.staging) },
            makeRemote: { id in
                made.append(id)
                return id == "gone" ? nil : SftpBrowserModel(hostId: id, title: id, pool: ConnectionPool())
            })
        XCTAssertEqual(panes.left.source, .local, "the left pane starts on this Mac")
        XCTAssertNil(panes.right.source, "the right pane starts on the picker")

        let a = panes.show(.host("a"), on: .left)
        XCTAssertEqual(panes.left.source, .host("a"))
        XCTAssertNil(panes.show(.host("a"), on: .left), "the same host stays as it is")
        XCTAssertEqual(made, ["a"])

        panes.show(.host("b"), on: .right)
        XCTAssertEqual(panes.remotes.map(\.hostId), ["a", "b"])
        XCTAssertEqual(panes.side(of: a!), .left)
        XCTAssertTrue(panes.remote(id: a!.id) === a)

        panes.show(.local, on: .left)
        XCTAssertEqual(a?.phase, .closed, "a host left behind is closed")
        XCTAssertTrue(panes.left.local === panes.local, "the left pane keeps its folder")
        XCTAssertNil(panes.side(of: a!))

        panes.show(.local, on: .right)
        let right = panes.right.local
        XCTAssertNotNil(right)
        XCTAssertFalse(right === panes.local, "each pane has its own folder")
        panes.show(nil, on: .right)
        panes.show(.local, on: .right)
        XCTAssertTrue(panes.right.local === right, "and keeps it")

        panes.show(.host("gone"), on: .right)
        XCTAssertEqual(panes.right.source, .local, "a host that can't open changes nothing")
    }

    func testClosingEveryHostLeavesTheStartingPanes() {
        let panes = SftpPanes(
            local: LocalBrowserModel(folder: staging), makeLocal: { LocalBrowserModel(folder: self.staging) },
            makeRemote: { SftpBrowserModel(hostId: $0, title: $0, pool: ConnectionPool()) })
        let left = panes.show(.host("a"), on: .left)
        let right = panes.show(.host("b"), on: .right)
        panes.closeRemotes()
        XCTAssertEqual(left?.phase, .closed)
        XCTAssertEqual(right?.phase, .closed)
        XCTAssertEqual(panes.left.source, .local)
        XCTAssertNil(panes.right.source)
    }

    func testSwitchingAPaneDropsWhatWasSentToIt() {
        let panes = SftpPanes(
            local: LocalBrowserModel(folder: staging), makeLocal: { LocalBrowserModel(folder: self.staging) },
            makeRemote: { SftpBrowserModel(hostId: $0, title: $0, pool: ConnectionPool()) })
        panes.uploadRequests[.right] = [staging]
        panes.show(.host("b"), on: .right)
        XCTAssertNil(panes.uploadRequests[.right])
    }
}
