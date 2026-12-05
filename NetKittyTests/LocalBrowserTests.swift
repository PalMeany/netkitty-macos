import XCTest

@testable import NetKittyLogic

@MainActor
final class LocalBrowserTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("nk-local-\(UUID().uuidString)", isDirectory: true)
        let files = FileManager.default
        try files.createDirectory(at: root.appendingPathComponent("b-folder"), withIntermediateDirectories: true)
        try files.createDirectory(at: root.appendingPathComponent("A-folder/inner"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: root.appendingPathComponent("a.txt"))
        try Data("y".utf8).write(to: root.appendingPathComponent(".hidden"))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testListsFoldersFirstAndHidesDotFiles() {
        let model = LocalBrowserModel(folder: root)
        XCTAssertEqual(model.entries.map(\.name), ["A-folder", "b-folder", "a.txt"])
        model.showsHidden = true
        XCTAssertEqual(model.entries.map(\.name), ["A-folder", "b-folder", ".hidden", "a.txt"])
    }

    func testNavigatesWithBackAndForward() {
        let model = LocalBrowserModel(folder: root)
        model.open(model.entries[0])
        XCTAssertEqual(model.folder.lastPathComponent, "A-folder")
        XCTAssertEqual(model.entries.map(\.name), ["inner"])
        model.goUp()
        XCTAssertEqual(model.folder.path, root.standardizedFileURL.path)
        model.goBack()
        XCTAssertEqual(model.folder.lastPathComponent, "A-folder")
        model.goForward()
        XCTAssertEqual(model.folder.path, root.standardizedFileURL.path)
        XCTAssertFalse(model.history.canGoForward)
        model.navigate(to: root.appendingPathComponent("a.txt"))
        XCTAssertEqual(model.folder.path, root.standardizedFileURL.path, "a file is not a folder")
    }

    func testCrumbsRunFromTheRoot() {
        let model = LocalBrowserModel(folder: root.appendingPathComponent("A-folder/inner"))
        XCTAssertEqual(model.crumbs.first?.path, "/")
        XCTAssertEqual(model.crumbs.suffix(2).map(\.lastPathComponent), ["A-folder", "inner"])
    }

    func testCopyInAsksBeforeReplacing() throws {
        let model = LocalBrowserModel(folder: root.appendingPathComponent("b-folder"))
        let source = root.appendingPathComponent("a.txt")
        XCTAssertTrue(model.collisions(copying: [source]).isEmpty)
        model.copyIn([source], replacing: false)
        XCTAssertEqual(model.entries.map(\.name), ["a.txt"])
        try Data("new".utf8).write(to: source)
        XCTAssertEqual(model.collisions(copying: [source]), ["a.txt"])
        model.copyIn([source], replacing: false)
        let copy = root.appendingPathComponent("b-folder/a.txt")
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), "x")
        model.copyIn([source], replacing: true)
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), "new")
    }

    func testFolderNamesThatEscapeAreRefused() {
        let model = LocalBrowserModel(folder: root)
        model.makeFolder(named: "../escape")
        XCTAssertNotNil(model.errorMessage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.deletingLastPathComponent().appendingPathComponent("escape").path))
        model.errorMessage = nil
        model.makeFolder(named: "new")
        XCTAssertTrue(model.entries.contains { $0.name == "new" && $0.isDirectory })
    }

    func testHistoryDropsForwardOnANewVisit() {
        var history = NavigationHistory<Int>()
        history.visit(from: 1, to: 2)
        history.visit(from: 2, to: 2)
        XCTAssertEqual(history.back, [1])
        XCTAssertEqual(history.goBack(from: 2), 1)
        history.visit(from: 1, to: 3)
        XCTAssertFalse(history.canGoForward)
        var empty = NavigationHistory<Int>()
        XCTAssertNil(empty.goBack(from: 0))
    }

    func testRenameStaysInTheFolderAndKeepsWhatIsThere() {
        let model = LocalBrowserModel(folder: root)
        let file = model.entries.first { $0.name == "a.txt" }!
        XCTAssertEqual(file.permissions.map { $0 & 0o600 }, 0o600)
        model.rename(file, to: "../out.txt")
        XCTAssertNotNil(model.errorMessage)
        model.errorMessage = nil
        model.rename(file, to: "b-folder")
        XCTAssertNotNil(model.errorMessage, "an existing name is not replaced")
        model.errorMessage = nil
        model.rename(file, to: "c.txt")
        XCTAssertNil(model.errorMessage)
        XCTAssertTrue(model.entries.contains { $0.name == "c.txt" })
        XCTAssertEqual(model.parentRow?.name, "..")
        XCTAssertNil(LocalBrowserModel(folder: URL(fileURLWithPath: "/")).parentRow)
    }
}
