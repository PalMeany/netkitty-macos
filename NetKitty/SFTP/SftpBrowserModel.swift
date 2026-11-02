import Foundation
import Observation

/// One upload or download.
@MainActor
@Observable
final class TransferItem: Identifiable {
    enum Direction { case upload, download }
    enum State: Equatable {
        case running
        case finished
        case cancelled
        case failed(String)
    }

    let id = UUID()
    let name: String
    let direction: Direction
    private(set) var done: UInt64 = 0
    private(set) var total: UInt64?
    private(set) var state: State = .running
    @ObservationIgnored let cancelHandle = CancelHandle()

    init(name: String, direction: Direction) {
        self.name = name
        self.direction = direction
    }

    var fraction: Double? {
        guard let total, total > 0 else { return nil }
        return min(1, Double(done) / Double(total))
    }

    /// Throttled progress can arrive after the end, and must not move a finished bar.
    func update(done: UInt64, total: UInt64?) {
        guard state == .running else { return }
        self.done = done
        self.total = total
    }

    func finish(_ state: State) {
        self.state = state
    }

    func cancel() {
        cancelHandle.cancel()
    }
}

/// Progress arrives on a core thread, far more often than the UI needs it.
private final class ProgressBridge: TransferDelegate, @unchecked Sendable {
    private let item: TransferItem
    private let lock = NSLock()
    private var scheduled = false
    private var latest: (UInt64, UInt64?) = (0, nil)

    init(item: TransferItem) {
        self.item = item
    }

    func onProgress(doneBytes: UInt64, totalBytes: UInt64?) {
        lock.lock()
        latest = (doneBytes, totalBytes)
        let shouldSchedule = !scheduled
        scheduled = true
        lock.unlock()
        guard shouldSchedule else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [self] in
            lock.lock()
            let (done, total) = latest
            scheduled = false
            lock.unlock()
            MainActor.assumeIsolated { item.update(done: done, total: total) }
        }
    }
}

/// The file browser for one connected host.
@MainActor
@Observable
final class SftpBrowserModel: Identifiable {
    enum Phase: Equatable {
        case connecting
        case ready
        case failed(String)
        case closed
    }

    let id = UUID()
    let hostId: String
    let title: String
    private(set) var phase: Phase = .connecting
    private(set) var path = ""
    private(set) var entries: [RemoteEntry] = []
    private(set) var isLoading = false
    var selection: Set<String> = []
    var errorMessage: String?
    private(set) var transfers: [TransferItem] = []
    private(set) var connection: ManagedConnection?

    @ObservationIgnored private let pool: ConnectionPool
    @ObservationIgnored private var sftp: SftpSessionProtocol?

    init(hostId: String, title: String, pool: ConnectionPool) {
        self.hostId = hostId
        self.title = title
        self.pool = pool
    }

    func start() async {
        phase = .connecting
        if connection == nil {
            connection = pool.acquire(hostId: hostId, holder: id)
        }
        guard let connection else { return }
        connection.connect()
        guard let ssh = await connection.waitForConnection() else {
            switch connection.state {
            case .failed(.message(let message)): phase = .failed(message)
            case .failed(.hostKeyChanged): phase = .failed("The host key changed.")
            default: phase = .closed
            }
            return
        }
        await attach(ssh)
    }

    func attach(_ ssh: SshConnection) async {
        do {
            await attach(sftp: try await ssh.openSftp())
        } catch {
            phase = .failed(error.displayMessage)
        }
    }

    func attach(sftp: SftpSessionProtocol) async {
        do {
            self.sftp = sftp
            let home = try await sftp.canonicalize(path: ".")
            phase = .ready
            await navigate(to: home)
        } catch {
            phase = .failed(error.displayMessage)
        }
    }

    func close() {
        let sftp = self.sftp
        self.sftp = nil
        for transfer in transfers where transfer.state == .running {
            transfer.cancel()
        }
        Task { try? await sftp?.close() }
        pool.release(hostId: hostId, holder: id)
        connection = nil
        phase = .closed
    }

    // MARK: Navigation

    func navigate(to target: String) async {
        guard let sftp else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let listed = try await sftp.list(path: target)
            path = target
            entries = Self.sorted(listed)
            selection = []
        } catch {
            errorMessage = error.displayMessage
        }
    }

    func refresh() async {
        await navigate(to: path)
    }

    func goUp() async {
        await navigate(to: RemotePath.parent(of: path))
    }

    func open(_ entry: RemoteEntry) async {
        switch entry.kind {
        case .directory:
            await navigate(to: entry.path)
        case .symlink:
            // A link may lead to a directory, and only following it can tell.
            if let target = try? await sftp?.stat(path: entry.path), target.kind == .directory {
                await navigate(to: entry.path)
            }
        case .file, .other:
            break
        }
    }

    /// Directories first, then by name, without `.` and `..`.
    static func sorted(_ entries: [RemoteEntry]) -> [RemoteEntry] {
        entries.filter { $0.name != "." && $0.name != ".." }.sorted { left, right in
            if (left.kind == .directory) != (right.kind == .directory) {
                return left.kind == .directory
            }
            return left.name.localizedStandardCompare(right.name) == .orderedAscending
        }
    }

    // MARK: Changes

    private func perform(_ action: (SftpSessionProtocol) async throws -> Void) async {
        guard let sftp else { return }
        do {
            try await action(sftp)
        } catch {
            errorMessage = error.displayMessage
        }
        await refresh()
    }

    func makeDirectory(named name: String) async {
        let target = RemotePath.join(path, name)
        await perform { try await $0.mkdir(path: target) }
    }

    func rename(_ entry: RemoteEntry, to name: String) async {
        let target = RemotePath.join(RemotePath.parent(of: entry.path), name)
        await perform { try await $0.rename(from: entry.path, to: target) }
    }

    func delete(_ entries: [RemoteEntry]) async {
        await perform { sftp in
            for entry in entries {
                try await sftp.delete(path: entry.path)
            }
        }
    }

    func chmod(_ entry: RemoteEntry, mode: UInt32) async {
        await perform { try await $0.chmod(path: entry.path, mode: mode) }
    }

    // MARK: Transfers

    /// Which of these local files would replace something in the current folder.
    func collisions(uploading urls: [URL]) -> [String] {
        let names = Set(entries.map(\.name))
        return urls.map(\.lastPathComponent).filter(names.contains)
    }

    func upload(_ urls: [URL]) async {
        guard let sftp else { return }
        let directory = path
        for url in urls {
            await upload(url, into: directory, sftp: sftp)
        }
        await refresh()
    }

    private func upload(_ url: URL, into directory: String, sftp: SftpSessionProtocol) async {
        let target = RemotePath.join(directory, url.lastPathComponent)
        var isDirectory: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        if isDirectory.boolValue {
            do {
                if (try? await sftp.stat(path: target)) == nil {
                    try await sftp.mkdir(path: target)
                }
                let children = try FileManager.default.contentsOfDirectory(
                    at: url, includingPropertiesForKeys: nil
                )
                for child in children {
                    await upload(child, into: target, sftp: sftp)
                }
            } catch {
                errorMessage = error.displayMessage
            }
            return
        }
        let item = TransferItem(name: url.lastPathComponent, direction: .upload)
        transfers.insert(item, at: 0)
        await run(item) { delegate in
            try await sftp.upload(
                localPath: url.path, remotePath: target, delegate: delegate,
                cancel: item.cancelHandle
            )
        }
    }

    /// A folder deeper than this is a server trying to run the Mac out of disk or stack.
    static let maxDownloadDepth = 64

    /// Returns what was refused, as text safe to show. Names come from the server, so each
    /// one goes through `RemotePath.localDestination` and none is ever joined directly.
    @discardableResult
    func download(_ entries: [RemoteEntry], to folder: URL) async -> [String] {
        guard let sftp else { return [] }
        var refused: [String] = []
        for entry in entries {
            await download(entry, to: folder, depth: 0, sftp: sftp, refused: &refused)
        }
        if !refused.isEmpty {
            errorMessage = "Skipped names that aren’t safe to save: "
                + refused.joined(separator: ", ")
        }
        return refused
    }

    private func download(
        _ entry: RemoteEntry, to folder: URL, depth: Int, sftp: SftpSessionProtocol,
        refused: inout [String]
    ) async {
        guard depth < Self.maxDownloadDepth,
            let local = RemotePath.localDestination(for: entry.name, in: folder)
        else {
            refused.append(UntrustedText.visible(entry.name))
            return
        }
        if entry.kind == .directory {
            do {
                try FileManager.default.createDirectory(
                    at: local, withIntermediateDirectories: false
                )
            } catch CocoaError.fileWriteFileExists {
                // Merging into a folder that is already there is fine. A file is not.
                var isDirectory: ObjCBool = false
                FileManager.default.fileExists(atPath: local.path, isDirectory: &isDirectory)
                guard isDirectory.boolValue else {
                    refused.append(UntrustedText.visible(entry.name))
                    return
                }
            } catch {
                errorMessage = error.displayMessage
                return
            }
            do {
                let children = try await sftp.list(path: entry.path)
                for child in Self.sorted(children) {
                    await download(child, to: local, depth: depth + 1, sftp: sftp, refused: &refused)
                }
            } catch {
                errorMessage = error.displayMessage
            }
            return
        }
        let item = TransferItem(name: local.lastPathComponent, direction: .download)
        transfers.insert(item, at: 0)
        await run(item) { delegate in
            try await sftp.download(
                remotePath: entry.path, localPath: local.path, delegate: delegate,
                cancel: item.cancelHandle
            )
        }
    }

    private func run(
        _ item: TransferItem, _ body: (TransferDelegate) async throws -> UInt64
    ) async {
        do {
            let bytes = try await body(ProgressBridge(item: item))
            item.update(done: bytes, total: bytes)
            item.finish(.finished)
        } catch {
            item.finish(error.isUserChoice ? .cancelled : .failed(error.displayMessage))
        }
    }

    func clearFinishedTransfers() {
        transfers.removeAll { $0.state != .running }
    }
}
