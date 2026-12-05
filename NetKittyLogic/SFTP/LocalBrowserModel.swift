import Foundation
import Observation

/// Back and forward through folders, as a browser does.
struct NavigationHistory<Location: Equatable>: Equatable {
    private(set) var back: [Location] = []
    private(set) var forward: [Location] = []

    var canGoBack: Bool { !back.isEmpty }
    var canGoForward: Bool { !forward.isEmpty }

    /// Moving somewhere new drops the forward list.
    mutating func visit(from current: Location, to next: Location) {
        guard current != next else { return }
        back.append(current)
        forward = []
    }

    mutating func goBack(from current: Location) -> Location? {
        guard let previous = back.popLast() else { return nil }
        forward.append(current)
        return previous
    }

    mutating func goForward(from current: Location) -> Location? {
        guard let next = forward.popLast() else { return nil }
        back.append(current)
        return next
    }
}

/// A file or folder on this Mac, in the local pane of the SFTP tab.
struct LocalEntry: Identifiable, Equatable {
    var id: String { url.path }
    let url: URL
    let name: String
    let isDirectory: Bool
    let size: Int64?
    let modified: Date?
    let isHidden: Bool
    /// The low nine mode bits, for the line under the name.
    var permissions: UInt32? = nil
    /// The `..` row at the top of the table: the folder above, not something in this one.
    var isParent = false

    var row: FileListing.Row {
        FileListing.Row(name: name, isDirectory: isDirectory, modified: modified, size: size)
    }
}

/// The left pane of the SFTP tab: a folder on this Mac.
@MainActor
@Observable
final class LocalBrowserModel {
    private(set) var folder: URL
    private(set) var entries: [LocalEntry] = []
    private(set) var history = NavigationHistory<URL>()
    var showsHidden = false { didSet { reload() } }
    var selection: Set<String> = []
    var errorMessage: String?

    @ObservationIgnored private let files: FileManager

    /// `loadsNow: false` leaves the listing empty until `reloadInBackground()`: the app makes
    /// this model at launch, and reading a folder there once hung the launch with no window.
    init(
        folder: URL = FileManager.default.homeDirectoryForCurrentUser, files: FileManager = .default,
        loadsNow: Bool = true
    ) {
        self.folder = folder.standardizedFileURL
        self.files = files
        loadsInBackground = !loadsNow
        if loadsNow { reload() }
    }

    /// The app's model reads every folder off the main thread; tests read in place.
    @ObservationIgnored private let loadsInBackground: Bool

    /// Bumped by each reload, so that a slow background read cannot overwrite a newer one.
    @ObservationIgnored private var generation = 0
    private(set) var isLoading = false

    var canGoUp: Bool { folder.path != "/" }

    /// The folders from the root to here, for the path bar.
    var crumbs: [URL] {
        var result: [URL] = []
        var url = folder
        while true {
            result.insert(url, at: 0)
            let parent = url.deletingLastPathComponent().standardizedFileURL
            if parent.path == url.path { break }
            url = parent
        }
        return result
    }

    func reload() {
        if loadsInBackground { return reloadInBackground() }
        generation += 1
        apply(Result { try Self.read(folder) })
    }

    /// Reads the folder off the main thread. A folder on a stalled network volume, or one
    /// macOS asks about, then holds up only this pane, not the app.
    func reloadInBackground() {
        generation += 1
        let wanted = generation
        let folder = folder
        isLoading = true
        Task.detached(priority: .userInitiated) {
            let result = Result { try Self.read(folder) }
            await MainActor.run { [weak self] in
                guard let self, self.generation == wanted else { return }
                self.apply(result)
            }
        }
    }

    private func apply(_ result: Result<[LocalEntry], Error>) {
        isLoading = false
        switch result {
        case .success(let all):
            errorMessage = nil
            entries = Self.sorted(all.filter { showsHidden || !$0.isHidden })
            selection = selection.filter { id in entries.contains { $0.id == id } }
        case .failure(let error):
            entries = []
            errorMessage = error.localizedDescription
        }
    }

    /// The folder's entries. The mode comes from `lstat`, which reads no extended attributes:
    /// `attributesOfItem` does, and one such read once blocked for good.
    nonisolated static func read(_ folder: URL) throws -> [LocalEntry] {
        let keys: [URLResourceKey] = [
            .isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .isHiddenKey,
        ]
        let urls = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys, options: []
        )
        return urls.map { url -> LocalEntry in
            let values = try? url.resourceValues(forKeys: Set(keys))
            var info = stat()
            let mode: UInt32? = lstat(url.path, &info) == 0 ? UInt32(info.st_mode) & 0o777 : nil
            return LocalEntry(
                url: url, name: url.lastPathComponent,
                isDirectory: values?.isDirectory ?? false,
                size: values?.fileSize.map(Int64.init), modified: values?.contentModificationDate,
                isHidden: values?.isHidden ?? url.lastPathComponent.hasPrefix("."),
                permissions: mode
            )
        }
    }

    /// Folders first, then files, by name as Finder sorts them.
    static func sorted(_ entries: [LocalEntry]) -> [LocalEntry] {
        entries.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    func navigate(to url: URL) {
        let target = url.standardizedFileURL
        var isDirectory: ObjCBool = false
        guard files.fileExists(atPath: target.path, isDirectory: &isDirectory), isDirectory.boolValue
        else { return }
        history.visit(from: folder, to: target)
        folder = target
        selection = []
        reload()
    }

    func open(_ entry: LocalEntry) {
        if entry.isDirectory { navigate(to: entry.url) }
    }

    func goUp() {
        guard canGoUp else { return }
        navigate(to: folder.deletingLastPathComponent())
    }

    func goBack() {
        guard let previous = history.goBack(from: folder) else { return }
        folder = previous
        reload()
    }

    func goForward() {
        guard let next = history.goForward(from: folder) else { return }
        folder = next
        reload()
    }

    /// Names in this folder that copying these files in would replace.
    func collisions(copying urls: [URL]) -> [String] {
        urls.map(\.lastPathComponent).filter { files.fileExists(atPath: folder.appendingPathComponent($0).path) }
    }

    /// Copies files here, from Finder or from a remote drag. `replacing` says whether a
    /// file of the same name may go.
    func copyIn(_ urls: [URL], replacing: Bool) {
        for url in urls where url.isFileURL {
            let destination = folder.appendingPathComponent(url.lastPathComponent)
            guard destination.standardizedFileURL != url.standardizedFileURL else { continue }
            do {
                if files.fileExists(atPath: destination.path) {
                    guard replacing else { continue }
                    try files.removeItem(at: destination)
                }
                try files.copyItem(at: url, to: destination)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        reload()
    }

    func makeFolder(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.contains("/"), trimmed != ".", trimmed != ".." else {
            errorMessage = "That name can’t be used for a folder."
            return
        }
        do {
            try files.createDirectory(at: folder.appendingPathComponent(trimmed), withIntermediateDirectories: false)
        } catch {
            errorMessage = error.localizedDescription
        }
        reload()
    }

    /// The `..` row, when there is a folder above.
    var parentRow: LocalEntry? {
        guard canGoUp else { return nil }
        return LocalEntry(
            url: folder.deletingLastPathComponent().standardizedFileURL, name: "..", isDirectory: true,
            size: nil, modified: nil, isHidden: false, isParent: true)
    }

    /// Renames in place. A name with a slash, or `.`/`..`, would land somewhere else.
    func rename(_ entry: LocalEntry, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.contains("/"), trimmed != ".", trimmed != ".." else {
            errorMessage = "That name can’t be used."
            return
        }
        guard trimmed != entry.name else { return }
        let target = folder.appendingPathComponent(trimmed)
        guard !files.fileExists(atPath: target.path) else {
            errorMessage = "Something called “\(trimmed)” is already here."
            return
        }
        do {
            try files.moveItem(at: entry.url, to: target)
        } catch {
            errorMessage = error.localizedDescription
        }
        reload()
    }

    /// Moves to the Trash, so that a slip can be undone in Finder.
    func trash(_ entries: [LocalEntry]) {
        for entry in entries {
            do {
                try files.trashItem(at: entry.url, resultingItemURL: nil)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        reload()
    }

    var selectedEntries: [LocalEntry] { entries.filter { selection.contains($0.id) } }
}
