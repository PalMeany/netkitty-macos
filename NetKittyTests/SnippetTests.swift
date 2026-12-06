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

    func testLiveTargetsDropDeletedHostsAndRepeats() {
        var web = HostRecord.draft()
        web.id = "web"
        var db = HostRecord.draft()
        db.id = "db"
        XCTAssertEqual(
            SnippetText.liveTargets(["db", "gone", "web", "db"], in: [web, db]), ["db", "web"])
        XCTAssertEqual(SnippetText.liveTargets([], in: [web]), [])
    }

    func testTargetsAreSavedWithTheSnippet() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        var host = HostRecord.draft()
        host.label = "web"
        host.address = "192.0.2.10"
        let hostId = try app.vault.save(host)
        var snippet = SnippetRecord.draft()
        snippet.label = "Uptime"
        snippet.script = "uptime"
        snippet.targetHostIds = [hostId]
        let id = try app.vault.save(snippet)
        XCTAssertEqual(app.vault.snippet(id)?.targetHostIds, [hostId])
        try app.vault.delete(hostId)
        let saved = try XCTUnwrap(app.vault.snippet(id))
        XCTAssertEqual(SnippetText.liveTargets(saved.targetHostIds, in: app.vault.hosts), [])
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

@MainActor
final class SnippetPackageTests: XCTestCase {
    func testPackageLivesInExtraJsonAndKeepsOtherFields() {
        var snippet = SnippetRecord.draft()
        XCTAssertNil(snippet.package)
        snippet.package = "  Deploy "
        XCTAssertEqual(snippet.package, "Deploy")
        snippet.extraJson = #"{"futureField":1,"netkittyPackage":"Deploy"}"#
        snippet.package = "Ops"
        XCTAssertTrue(snippet.extraJson.contains("futureField"))
        XCTAssertEqual(snippet.package, "Ops")
        snippet.package = nil
        XCTAssertEqual(snippet.extraJson, #"{"futureField":1}"#)
        snippet.extraJson = ""
        snippet.package = ""
        XCTAssertEqual(snippet.extraJson, "")
    }

    func testGroupedPutsLooseSnippetsFirst() {
        func make(_ label: String, _ package: String?) -> SnippetRecord {
            var s = SnippetRecord.draft()
            s.label = label
            s.package = package
            return s
        }
        let groups = SnippetText.grouped([make("a", "ops"), make("b", nil), make("c", "Deploy"), make("d", "ops")])
        XCTAssertEqual(groups.map(\.package), [nil, "Deploy", "ops"])
        XCTAssertEqual(groups.last?.snippets.map(\.label), ["a", "d"])
        XCTAssertEqual(SnippetText.packages([make("a", "ops"), make("d", "ops"), make("c", "Deploy")]), ["Deploy", "ops"])
    }

    func testPackageSurvivesTheVault() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        var snippet = SnippetRecord.draft()
        snippet.label = "Restart"
        snippet.script = "systemctl restart app"
        snippet.package = "Deploy"
        try app.vault.save(snippet)
        XCTAssertEqual(app.vault.snippets.first?.package, "Deploy")
    }

    func testAHostsStartupSnippetIsWhatItsShellTypesFirst() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        var snippet = SnippetRecord.draft()
        snippet.label = "tmux"
        snippet.script = "tmux attach || tmux\n"
        let snippetId = try app.vault.save(snippet)
        var host = HostRecord.draft()
        host.label = "web"
        host.address = "192.0.2.1"
        host.startupSnippetId = snippetId
        let hostId = try app.vault.save(host)
        XCTAssertEqual(app.vault.startupInput(forHost: hostId), Array("tmux attach || tmux\r".utf8))
        try app.vault.delete(snippetId)
        XCTAssertNil(app.vault.startupInput(forHost: hostId), "a deleted snippet types nothing")
    }
}
