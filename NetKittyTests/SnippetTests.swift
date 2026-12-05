import XCTest

@testable import NetKittyLogic

@MainActor
final class SnippetTests: XCTestCase {
    func testPastingLeavesTheLastLineOpen() {
        XCTAssertEqual(SnippetText.bytes(for: "ls -la\n", run: false), Array("ls -la".utf8))
        XCTAssertEqual(SnippetText.bytes(for: "cd /srv\r\nls\n\n", run: false), Array("cd /srv\rls".utf8))
    }

    func testRunningPressesReturnOnce() {
        XCTAssertEqual(SnippetText.bytes(for: "uptime", run: true), Array("uptime\r".utf8))
        XCTAssertEqual(SnippetText.bytes(for: "a\nb\n", run: true), Array("a\rb\r".utf8))
    }

    func testFilterMatchesEveryWordAcrossFields() {
        var a = SnippetRecord.draft()
        a.label = "Disk usage"
        a.script = "df -h"
        a.tags = ["ops"]
        var b = SnippetRecord.draft()
        b.label = "Restart nginx"
        b.script = "sudo systemctl restart nginx"
        XCTAssertEqual(SnippetText.filter([a, b], query: "").count, 2)
        XCTAssertEqual(SnippetText.filter([a, b], query: "OPS df").map(\.label), ["Disk usage"])
        XCTAssertEqual(SnippetText.filter([a, b], query: "systemctl").map(\.label), ["Restart nginx"])
        XCTAssertTrue(SnippetText.filter([a, b], query: "zzz").isEmpty)
    }

    func testPreviewIsTheFirstLine() {
        XCTAssertEqual(SnippetText.preview("  echo hi  \necho bye"), "echo hi")
        XCTAssertEqual(SnippetText.preview(String(repeating: "x", count: 100), limit: 10), "xxxxxxxxx…")
    }

    func testHistoryIsNewestFirstWithoutRepeats() {
        var history = CommandHistory()
        let now = Date(timeIntervalSince1970: 0)
        history.record("ls", hostLabel: "web", now: now)
        history.record("uptime", hostLabel: "web", now: now)
        history.record(" ls \n", hostLabel: "db", now: now)
        history.record("   ", hostLabel: "db", now: now)
        XCTAssertEqual(history.entries.map(\.command), ["ls", "uptime"])
        XCTAssertEqual(history.entries.first?.hostLabel, "db")
        XCTAssertEqual(history.matching("UP").map(\.command), ["uptime"])
        for n in 0..<(CommandHistory.limit + 5) { history.record("c\(n)", hostLabel: "x", now: now) }
        XCTAssertEqual(history.entries.count, CommandHistory.limit)
    }

    func testSnippetsSaveToTheVaultAndSurviveReload() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        var snippet = SnippetRecord.draft()
        snippet.label = "Disk usage"
        snippet.script = "df -h"
        snippet.tags = ["ops"]
        let id = try app.vault.save(snippet)
        try app.vault.reload()
        XCTAssertEqual(app.vault.snippets.map(\.label), ["Disk usage"])
        XCTAssertEqual(app.vault.snippets.first?.itemId, id)
        try app.vault.delete(id)
        XCTAssertTrue(app.vault.snippets.isEmpty)
        app.lock()
        XCTAssertTrue(app.vault.snippets.isEmpty)
    }
}
