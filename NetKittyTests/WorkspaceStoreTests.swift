import XCTest

@testable import NetKittyLogic

@MainActor
final class WorkspaceStoreTests: XCTestCase {
    private var folder: URL!
    private var defaults: MemoryPreferences!

    override func setUp() async throws {
        folder = testFolder("netkitty-workspaces-")
        defaults = MemoryPreferences()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func store() -> WorkspaceStore { WorkspaceStore(directory: folder, defaults: defaults) }

    private func pane(_ host: String) -> WorkspaceTree { .leaf(WorkspacePane(hostId: host)) }

    private var webAndDb: WorkspaceTree {
        .split(.horizontal, ratio: 0.6, pane("web"), .split(.vertical, ratio: 0.5, pane("db"), pane("local")))
    }

    func testSavedWorkspacesComeBackInANewStore() throws {
        let first = store()
        let saved = try XCTUnwrap(first.save(name: "  Prod\nboxes ", root: webAndDb))
        XCTAssertEqual(saved.name, "Prod boxes", "one line, trimmed")
        XCTAssertEqual(saved.paneCount, 3)
        let again = store()
        XCTAssertEqual(again.workspaces.map(\.name), ["Prod boxes"])
        XCTAssertEqual(again.workspaces.first?.root, webAndDb, "the layout and its ratios")
        XCTAssertEqual(again.workspace(saved.id)?.id, saved.id)
    }

    func testListedByName() {
        let store = store()
        store.save(name: "staging", root: pane("a"))
        store.save(name: "Edge 10", root: pane("b"))
        store.save(name: "Edge 9", root: pane("c"))
        XCTAssertEqual(store.workspaces.map(\.name), ["Edge 9", "Edge 10", "staging"])
    }

    func testRenameAndDelete() throws {
        let store = store()
        let saved = try XCTUnwrap(store.save(name: "One", root: pane("a")))
        store.rename(saved.id, to: "   ")
        XCTAssertEqual(store.workspaces.first?.name, "One", "an empty name changes nothing")
        store.rename(saved.id, to: " Two ")
        XCTAssertEqual(self.store().workspaces.first?.name, "Two")
        store.delete(saved.id)
        XCTAssertTrue(store.workspaces.isEmpty)
        XCTAssertTrue(self.store().workspaces.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(WorkspaceStore.workspacesFile).path))
    }

    func testNamesHaveADefaultAndALimit() throws {
        let store = store()
        XCTAssertEqual(store.save(name: "", root: pane("a"))?.name, "Workspace")
        XCTAssertEqual(store.save(name: String(repeating: "x", count: 200), root: pane("a"))?.name.count, WorkspaceStore.maxNameLength)
        XCTAssertEqual(store.suggestedName("Workspace"), "Workspace 2")
        store.save(name: "workspace 2", root: pane("a"))
        XCTAssertEqual(store.suggestedName("Workspace"), "Workspace 3")
        XCTAssertEqual(store.suggestedName("web-1"), "web-1")
    }

    func testQuickConnectsAreNotSaved() {
        let store = store()
        let quick = ConnectionPool.directPrefix + UUID().uuidString
        let saved = store.save(name: "Mixed", root: .split(.horizontal, ratio: 0.5, pane("web"), pane(quick)))
        XCTAssertEqual(saved?.root, pane("web"))
        XCTAssertNil(store.save(name: "Only quick", root: pane(quick)))
        XCTAssertEqual(store.workspaces.count, 1)
    }

    func testDeletedHostsAreLeftOutWhenOpening() {
        let alive: Set<String> = ["web"]
        let (root, dropped) = Workspace.resolve(webAndDb) { alive.contains($0) }
        XCTAssertEqual(root, .split(.horizontal, ratio: 0.6, pane("web"), pane("local")), "local needs no host")
        XCTAssertEqual(dropped, 1)
        let none = Workspace.resolve(pane("gone")) { _ in false }
        XCTAssertNil(none.root)
        XCTAssertEqual(none.dropped, 1)
        XCTAssertEqual(Workspace.resolve(webAndDb) { _ in true }.dropped, 0)
    }

    func testAnUnreadableFileCountsAsNone() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: folder.appendingPathComponent(WorkspaceStore.workspacesFile))
        let store = store()
        XCTAssertTrue(store.workspaces.isEmpty)
        store.save(name: "Fresh", root: pane("a"))
        XCTAssertEqual(self.store().workspaces.map(\.name), ["Fresh"])
    }

    func testFilesAreOnlyForTheUser() throws {
        store().save(name: "Mine", root: pane("a"))
        let attributes = try FileManager.default.attributesOfItem(
            atPath: folder.appendingPathComponent(WorkspaceStore.workspacesFile).path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func testTheFileHoldsHostIDsAndLayoutOnly() throws {
        store().save(name: "Mine", root: webAndDb)
        let text = try String(contentsOf: folder.appendingPathComponent(WorkspaceStore.workspacesFile), encoding: .utf8)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let workspace = try XCTUnwrap((json["workspaces"] as? [[String: Any]])?.first)
        XCTAssertEqual(Set(workspace.keys), ["id", "name", "root", "created"])
        XCTAssertTrue(text.contains("\"hostId\" : \"web\""), text)
    }

    // MARK: Reopen

    func testReopenIsOnByDefaultAndRoundTrips() {
        let store = store()
        XCTAssertTrue(store.reopenTabs)
        XCTAssertNil(store.openTabsToRestore())
        let open = OpenTabs(tabs: [SavedTab(title: nil, root: webAndDb, focused: 2), SavedTab(title: "Logs", root: pane("db"))], selected: 1)
        store.recordOpenTabs(open)
        XCTAssertEqual(self.store().openTabsToRestore(), open)
    }

    func testNoTabsLeavesNothingToReopen() {
        let store = store()
        store.recordOpenTabs(OpenTabs(tabs: [SavedTab(title: nil, root: pane("a"))], selected: nil))
        store.recordOpenTabs(OpenTabs(tabs: [], selected: nil))
        XCTAssertNil(self.store().openTabsToRestore())
    }

    func testTurningReopenOffForgetsTheTabs() {
        let store = store()
        store.recordOpenTabs(OpenTabs(tabs: [SavedTab(title: nil, root: pane("a"))], selected: 0))
        store.reopenTabs = false
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(WorkspaceStore.openTabsFile).path))
        store.recordOpenTabs(OpenTabs(tabs: [SavedTab(title: nil, root: pane("a"))], selected: 0))
        XCTAssertNil(store.openTabsToRestore())
        let later = self.store()
        XCTAssertFalse(later.reopenTabs, "the choice is kept")
        later.reopenTabs = true
        XCTAssertNil(later.openTabsToRestore(), "nothing was recorded while off")
    }

    func testForgetAllRemovesBothFiles() {
        let store = store()
        store.save(name: "Mine", root: pane("a"))
        store.recordOpenTabs(OpenTabs(tabs: [SavedTab(title: nil, root: pane("a"))], selected: 0))
        store.forgetAll()
        XCTAssertTrue(store.workspaces.isEmpty)
        let later = self.store()
        XCTAssertTrue(later.workspaces.isEmpty)
        XCTAssertNil(later.openTabsToRestore())
    }

    // MARK: From a live tab

    func testASavedTabKeepsHostsLayoutAndFocus() throws {
        let (a, b, c) = (UUID(), UUID(), UUID())
        var layout = PaneLayout(first: a)
        layout.split(adding: b, axis: .horizontal)
        layout.split(adding: c, axis: .vertical)
        layout.setRatio(0.7, at: [])
        let hosts = [a: "web", b: "local", c: "db"]
        let tab = try XCTUnwrap(SavedTab(title: "Prod", layout: layout) { hosts[$0] })
        XCTAssertEqual(
            tab.root, .split(.horizontal, ratio: 0.7, pane("web"), .split(.vertical, ratio: 0.5, pane("local"), pane("db"))))
        XCTAssertEqual(tab.focused, 2)
        XCTAssertEqual(tab.title, "Prod")
    }

    func testASavedTabLeavesOutQuickConnects() throws {
        let (a, b) = (UUID(), UUID())
        var layout = PaneLayout(first: a)
        layout.split(adding: b, axis: .horizontal)
        let hosts = [a: ConnectionPool.directPrefix + "x", b: "db"]
        let tab = try XCTUnwrap(SavedTab(title: nil, layout: layout) { hosts[$0] })
        XCTAssertEqual(tab.root, pane("db"))
        XCTAssertEqual(tab.focused, 0, "the focused pane went; the first one stands in")
        XCTAssertNil(SavedTab(title: nil, layout: PaneLayout(first: a)) { hosts[$0] })
    }
}
