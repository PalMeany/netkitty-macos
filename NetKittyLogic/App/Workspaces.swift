import Foundation
import Observation

/// A pane of a saved layout: which host it connects to, or `local` for a shell on this Mac.
/// Nothing else is kept: no terminal contents, no credentials.
struct WorkspacePane: Codable, Equatable, Hashable, Sendable {
    var hostId: String

    /// A quick connect is not a vault host, so there is nothing to connect to later.
    var isSavable: Bool { !hostId.isEmpty && !hostId.hasPrefix(ConnectionPool.directPrefix) }
}

typealias WorkspaceTree = SplitNode<WorkspacePane>

/// A named layout of hosts, saved with ⌘S and opened from the palette.
struct Workspace: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var root: WorkspaceTree
    var created: Date

    var paneCount: Int { root.count }

    /// What can open of a layout: the panes whose host is still in the vault, and local
    /// shells. A pane that goes gives its room to its neighbour. `dropped` counts them.
    static func resolve(
        _ root: WorkspaceTree, hostExists: (String) -> Bool
    ) -> (root: WorkspaceTree?, dropped: Int) {
        let kept = root.compactMap { pane in
            pane.hostId == TerminalSessionModel.localHostId || hostExists(pane.hostId) ? pane : nil
        }
        return (kept, root.count - (kept?.count ?? 0))
    }
}

/// A session tab as Reopen keeps it between launches.
struct SavedTab: Codable, Equatable, Sendable {
    var title: String?
    var root: WorkspaceTree
    /// The focused pane, by its place in reading order.
    var focused: Int

    init(title: String?, root: WorkspaceTree, focused: Int = 0) {
        self.title = title
        self.root = root
        self.focused = focused
    }

    /// A live tab's layout, with each pane's host. Panes `hostId` has nothing for, and
    /// quick connects, are left out; `nil` if nothing is left.
    init?(title: String?, layout: PaneLayout, hostId: (UUID) -> String?) {
        let tree = layout.root.compactMap { id -> (UUID, WorkspacePane)? in
            guard let host = hostId(id) else { return nil }
            let pane = WorkspacePane(hostId: host)
            return pane.isSavable ? (id, pane) : nil
        }
        guard let tree else { return nil }
        self.title = title
        root = tree.map { $0.1 }
        focused = tree.leaves.firstIndex { $0.0 == layout.focused } ?? 0
    }
}

/// The session tabs open when the app last ran.
struct OpenTabs: Codable, Equatable, Sendable {
    var tabs: [SavedTab]
    /// The tab that was showing, if a session tab was.
    var selected: Int?
}

/// Saved workspaces and the open tabs to reopen, as JSON files beside the vault in
/// Application Support. They name hosts by vault ID and nothing more.
@MainActor
@Observable
final class WorkspaceStore {
    static let reopenTabsKey = "reopenTabsOnLaunch"
    static let workspacesFile = "workspaces.json"
    static let openTabsFile = "open-tabs.json"
    static let maxNameLength = 80

    /// By name.
    private(set) var workspaces: [Workspace] = []
    /// Why the last write failed, if it did.
    private(set) var lastError: String?

    /// Reopen tabs on launch. Turning it off forgets the tabs recorded so far.
    var reopenTabs: Bool {
        didSet {
            defaults.set(reopenTabs, forKey: Self.reopenTabsKey)
            if !reopenTabs { remove(Self.openTabsFile) }
        }
    }

    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let defaults: PreferenceStore

    init(directory: URL, defaults: PreferenceStore) {
        self.directory = directory
        self.defaults = defaults
        reopenTabs = defaults.object(forKey: Self.reopenTabsKey) as? Bool ?? true
        workspaces = (read(WorkspacesFile.self, from: Self.workspacesFile)?.workspaces ?? []).sorted(by: Self.order)
    }

    // MARK: Workspaces

    func workspace(_ id: UUID) -> Workspace? {
        workspaces.first { $0.id == id }
    }

    /// Saves a layout under a name. Quick connects are left out; `nil` if nothing is left.
    @discardableResult
    func save(name: String, root: WorkspaceTree, now: Date = Date()) -> Workspace? {
        guard let root = root.compactMap({ $0.isSavable ? $0 : nil }) else { return nil }
        let workspace = Workspace(id: UUID(), name: Self.clean(name), root: root, created: now)
        workspaces.append(workspace)
        workspaces.sort(by: Self.order)
        writeWorkspaces()
        return workspace
    }

    func rename(_ id: UUID, to name: String) {
        guard let index = workspaces.firstIndex(where: { $0.id == id }),
            !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return }
        workspaces[index].name = Self.clean(name)
        workspaces.sort(by: Self.order)
        writeWorkspaces()
    }

    func delete(_ id: UUID) {
        guard workspaces.contains(where: { $0.id == id }) else { return }
        workspaces.removeAll { $0.id == id }
        writeWorkspaces()
    }

    /// `base`, or `base 2`, `base 3`… so that a new workspace does not take an existing name.
    func suggestedName(_ base: String) -> String {
        let base = Self.clean(base)
        let taken = Set(workspaces.map { $0.name.lowercased() })
        guard taken.contains(base.lowercased()) else { return base }
        var number = 2
        while taken.contains("\(base) \(number)".lowercased()) { number += 1 }
        return "\(base) \(number)"
    }

    // MARK: Open tabs

    /// Keeps what is open for the next launch, while Reopen is on. No tabs, no file.
    func recordOpenTabs(_ tabs: OpenTabs) {
        guard reopenTabs else { return }
        if tabs.tabs.isEmpty { return remove(Self.openTabsFile) }
        write(OpenTabsFile(tabs: tabs.tabs, selected: tabs.selected), to: Self.openTabsFile)
    }

    /// The tabs to reopen, while Reopen is on.
    func openTabsToRestore() -> OpenTabs? {
        guard reopenTabs, let file = read(OpenTabsFile.self, from: Self.openTabsFile), !file.tabs.isEmpty
        else { return nil }
        return OpenTabs(tabs: file.tabs, selected: file.selected)
    }

    /// The vault has left this Mac: its hosts are gone, so are layouts of them.
    func forgetAll() {
        workspaces = []
        remove(Self.workspacesFile)
        remove(Self.openTabsFile)
    }

    // MARK: Files

    private struct WorkspacesFile: Codable {
        var version = 1
        var workspaces: [Workspace]
    }

    private struct OpenTabsFile: Codable {
        var version = 1
        var tabs: [SavedTab]
        var selected: Int?
    }

    private static func clean(_ name: String) -> String {
        let line = name.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return line.isEmpty ? "Workspace" : String(line.prefix(maxNameLength))
    }

    private static func order(_ a: Workspace, _ b: Workspace) -> Bool {
        switch a.name.localizedStandardCompare(b.name) {
        case .orderedAscending: true
        case .orderedDescending: false
        case .orderedSame: a.created < b.created
        }
    }

    private func writeWorkspaces() {
        if workspaces.isEmpty { return remove(Self.workspacesFile) }
        write(WorkspacesFile(workspaces: workspaces), to: Self.workspacesFile)
    }

    /// A file that can't be read counts as none; the next save replaces it.
    private func read<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    private func write<T: Encodable>(_ value: T, to name: String) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let url = directory.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try encoder.encode(value).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            lastError = nil
        } catch {
            lastError = "NetKitty can’t save \(name): \(error.localizedDescription)"
        }
    }

    private func remove(_ name: String) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
    }
}
