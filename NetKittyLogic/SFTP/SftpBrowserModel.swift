import Foundation
import Observation

extension RemoteEntry {
    /// A row's identity. An entry with an unsafe name has an empty `path`, and there can be
    /// several, so its name stands in.
    var rowId: String { unsafeName ? "unsafe:\(name)" : path }
}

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
    private(set) var history = NavigationHistory<String>()
    private(set) var connection: ManagedConnection?

    @ObservationIgnored private let pool: ConnectionPool
    @ObservationIgnored private var sftp: SftpSessionProtocol?
    /// Counts attempts to open, so that one the user walked away from can't take over.
    @ObservationIgnored private var attempt = 0
    /// Stops the subsystem being opened. The core closes whatever arrives after that.
    @ObservationIgnored private var openCancel: CancelHandle?

    init(hostId: String, title: String, pool: ConnectionPool) {
        self.hostId = hostId
        self.title = title
        self.pool = pool
    }

    func start() async {
        attempt += 1
        let current = attempt
        phase = .connecting
        if connection == nil {
            connection = pool.acquire(hostId: hostId, holder: id)
        }
        guard let connection else { return }
        connection.connect()
        guard let ssh = await connection.waitForConnection() else {
            guard current == attempt else { return }
            switch connection.state {
            case .failed(.message(let message)): phase = .failed(message)
            // The view shows the blocking review for this state.
            case .failed(.hostKeyChanged): phase = .connecting
            default: phase = .closed
            }
            return
        }
        guard current == attempt else { return }
        await attach(ssh, attempt: current)
    }

    private func attach(_ ssh: SshConnection, attempt current: Int) async {
        let cancel = CancelHandle()
        openCancel = cancel
        defer { if openCancel === cancel { openCancel = nil } }
        connection?.noteOpening("SFTP")
        do {
            let opened = try await ssh.openSftp(cancel: cancel)
            guard current == attempt else { return }
            connection?.noteOpened("SFTP")
            await attach(sftp: opened)
        } catch {
            guard current == attempt else { return }
            phase = error.isUserChoice ? .closed : .failed(error.displayMessage)
            if !error.isUserChoice { connection?.noteFailed(error.displayMessage) }
        }
    }

    /// Stops opening, at whatever stage that has reached. The call that is waiting then
    /// fails with `Cancelled`, and that is what moves the phase on. A connection that is up
    /// already stays up.
    func cancelConnecting() {
        guard phase == .connecting else { return }
        if let openCancel {
            openCancel.cancel()
        } else if connection?.state == .connecting {
            connection?.cancel()
        } else {
            attempt += 1
            phase = .closed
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
        attempt += 1
        openCancel?.cancel()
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
        await list(target, recording: true)
    }

    func goBack() async {
        guard let previous = history.goBack(from: path) else { return }
        await list(previous, recording: false)
    }

    func goForward() async {
        guard let next = history.goForward(from: path) else { return }
        await list(next, recording: false)
    }

    private func list(_ target: String, recording: Bool) async {
        guard let sftp else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let listed = try await sftp.list(path: target)
            if recording, !path.isEmpty { history.visit(from: path, to: target) }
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
        guard !entry.unsafeName else { return }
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

    /// Directories first, then by name, without `.` and `..`. A server can list a path twice,
    /// and a row has one identity.
    static func sorted(_ entries: [RemoteEntry]) -> [RemoteEntry] {
        var seen = Set<String>()
        let unique = entries.filter { $0.name != "." && $0.name != ".." && seen.insert($0.rowId).inserted }
        return unique.sorted { left, right in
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
        guard !entry.unsafeName else { return }
        let target = RemotePath.join(RemotePath.parent(of: entry.path), name)
        await perform { try await $0.rename(from: entry.path, to: target) }
    }

    func delete(_ entries: [RemoteEntry]) async {
        await perform { sftp in
            for entry in entries where !entry.unsafeName {
                try await sftp.delete(path: entry.path)
            }
        }
    }

    func chmod(_ entry: RemoteEntry, mode: UInt32) async {
        guard !entry.unsafeName else { return }
        await perform { try await $0.chmod(path: entry.path, mode: mode) }
    }

    // MARK: Transfers

    /// Which of these local files would replace something in the current folder.
    func collisions(uploading urls: [URL]) -> [String] {
        let names = Set(entries.map(\.name))
        return urls.map(\.lastPathComponent).filter(names.contains)
    }

    /// Which of these would replace something in `folder`. Saving over a local file is the
    /// user's call, as uploading over a remote one is.
    func collisions(downloading entries: [RemoteEntry], to folder: URL) -> [String] {
        entries.compactMap { entry in
            guard !entry.unsafeName,
                let local = RemotePath.localDestination(for: entry.name, in: folder)
            else { return nil }
            return FileManager.default.fileExists(atPath: local.path) ? entry.name : nil
        }
    }

    func upload(_ urls: [URL]) async {
        guard let sftp else { return }
        let directory = path
        for url in urls {
            await upload(url, into: directory, depth: 0, sftp: sftp)
        }
        await refresh()
    }

    private func upload(
        _ url: URL, into directory: String, depth: Int, sftp: SftpSessionProtocol
    ) async {
        let target = RemotePath.join(directory, url.lastPathComponent)
        // A link inside a folder can lead back up it, so links are not followed.
        if depth > 0, (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
            return
        }
        guard depth < Self.maxTreeDepth else {
            errorMessage = "That folder is nested too deeply to upload."
            return
        }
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
                    await upload(child, into: target, depth: depth + 1, sftp: sftp)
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
    static let maxTreeDepth = 64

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
            errorMessage = "Skipped what isn’t safe to save: "
                + refused.joined(separator: ", ")
        }
        return refused
    }

    private func download(
        _ entry: RemoteEntry, to folder: URL, depth: Int, sftp: SftpSessionProtocol,
        refused: inout [String]
    ) async {
        guard depth < Self.maxTreeDepth, entry.kind != .other, !entry.unsafeName,
            let local = RemotePath.localDestination(for: entry.name, in: folder)
        else {
            // `.other` is a device or a pipe, and reading one may never end.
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
