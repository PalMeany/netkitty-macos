import Foundation
import XCTest

@testable import NetKittyLogic

final class PromptLineTests: XCTestCase {
    func testCommonPrompts() {
        XCTAssertEqual(
            PromptLine.read(beforeCursor: "user@web-1:~/src$ git sta"),
            PromptLine.Reading(prompt: "user@web-1:~/src$", input: "git sta"))
        XCTAssertEqual(PromptLine.read(beforeCursor: "root@db:/var/log# tail -f sys")?.input, "tail -f sys")
        XCTAssertEqual(PromptLine.read(beforeCursor: "[deploy@edge app]$ ls")?.input, "ls")
        XCTAssertEqual(PromptLine.read(beforeCursor: "mac% brew up")?.input, "brew up")
        XCTAssertEqual(PromptLine.read(beforeCursor: "~/src ❯ cargo b")?.input, "cargo b")
        XCTAssertEqual(PromptLine.read(beforeCursor: "$ ")?.input, "")
    }

    func testTheFirstTerminatorEndsThePromptSoRedirectsStayInTheCommand() {
        let reading = PromptLine.read(beforeCursor: "u@h:~$ echo hi > out.txt")
        XCTAssertEqual(reading?.prompt, "u@h:~$")
        XCTAssertEqual(reading?.input, "echo hi > out.txt")
    }

    func testNotAPrompt() {
        XCTAssertNil(PromptLine.read(beforeCursor: "[sudo] password for deploy: "))
        XCTAssertNil(PromptLine.read(beforeCursor: "Password: "))
        XCTAssertNil(PromptLine.read(beforeCursor: "Reading package lists... Done"))
        XCTAssertNil(PromptLine.read(beforeCursor: String(repeating: "x", count: 200) + "$ ls"))
    }

    func testTheCursorMustBeAtTheEndOfWhatWasTyped() {
        XCTAssertNil(PromptLine.read(beforeCursor: "u@h:~$ git ", afterCursor: "status"))
        XCTAssertNotNil(PromptLine.read(beforeCursor: "u@h:~$ git ", afterCursor: "   "))
    }

    func testFolderFromThePrompt() {
        XCTAssertEqual(PromptLine.directory(inPrompt: "user@web-1:~/src$"), "~/src")
        XCTAssertEqual(PromptLine.directory(inPrompt: "root@db:/var/log#"), "/var/log")
        XCTAssertEqual(PromptLine.directory(inPrompt: "user@host /etc/nginx %"), "/etc/nginx")
        XCTAssertEqual(PromptLine.directory(inPrompt: "u@h:~$"), "~")
        XCTAssertNil(PromptLine.directory(inPrompt: "[deploy@edge app]$"))
        XCTAssertNil(PromptLine.directory(inPrompt: "mac%"))
    }

    func testFolderFromOSC7() {
        XCTAssertEqual(PromptLine.directory(fromOSC7: "file://web-1/home/deploy/My%20Docs"), "/home/deploy/My Docs")
        XCTAssertEqual(PromptLine.directory(fromOSC7: "/srv"), "/srv")
        XCTAssertNil(PromptLine.directory(fromOSC7: "http://example.com/x"))
    }
}

final class AutocompleteTests: XCTestCase {
    func testCommandsStartingWithWhatIsTypedSessionFirst() {
        let suggestions = Autocomplete.commandSuggestions(
            input: "git s",
            session: ["git status", "ls"],
            history: ["git stash pop", "git status", "git show HEAD", "for x in a; do\n echo; done"])
        XCTAssertEqual(suggestions.map(\.text), ["git status", "git stash pop", "git show HEAD"])
        XCTAssertEqual(suggestions.map(\.insertion), ["tatus", "tash pop", "how HEAD"])
        XCTAssertEqual(suggestions.map(\.source), [.session, .history, .history])
    }

    func testNothingForAnEmptyLineOrAnExactMatchAndCaseMatters() {
        XCTAssertTrue(Autocomplete.commandSuggestions(input: "  ", session: ["ls"], history: []).isEmpty)
        XCTAssertTrue(Autocomplete.commandSuggestions(input: "ls", session: ["ls"], history: []).isEmpty)
        XCTAssertTrue(Autocomplete.commandSuggestions(input: "LS", session: ["ls -la"], history: []).isEmpty)
    }

    func testTheLimitHolds() {
        let history = (0..<20).map { "echo \($0)" }
        XCTAssertEqual(Autocomplete.commandSuggestions(input: "echo", session: [], history: history).count, Autocomplete.limit)
    }

    func testCurrentWord() {
        XCTAssertEqual(Autocomplete.currentWord("ls").word, "ls")
        XCTAssertTrue(Autocomplete.currentWord("ls").isFirst)
        XCTAssertEqual(Autocomplete.currentWord("cat My\\ Do").word, "My\\ Do")
        XCTAssertFalse(Autocomplete.currentWord("cat My\\ Do").isFirst)
        XCTAssertEqual(Autocomplete.currentWord("ls ").word, "")
    }

    func testPathRequests() {
        XCTAssertNil(Autocomplete.pathRequest(input: "ls"), "a command's own name is not a path")
        XCTAssertNil(Autocomplete.pathRequest(input: "ls "), "nothing typed of the name yet")
        XCTAssertNil(Autocomplete.pathRequest(input: "echo $HO"))
        XCTAssertNil(Autocomplete.pathRequest(input: "cat \"My"))
        XCTAssertEqual(
            Autocomplete.pathRequest(input: "cat /etc/ng"),
            Autocomplete.PathRequest(directory: "/etc/", typedName: "ng", foldersOnly: false))
        XCTAssertEqual(
            Autocomplete.pathRequest(input: "cd sr"),
            Autocomplete.PathRequest(directory: "", typedName: "sr", foldersOnly: true))
        XCTAssertEqual(
            Autocomplete.pathRequest(input: "./scr"),
            Autocomplete.PathRequest(directory: "./", typedName: "scr", foldersOnly: false))
        XCTAssertEqual(
            Autocomplete.pathRequest(input: "vim ~/.ss"),
            Autocomplete.PathRequest(directory: "~/", typedName: ".ss", foldersOnly: false))
    }

    func testResolvingTheFolder() {
        func resolve(_ input: String, cwd: String?) -> String? {
            Autocomplete.resolve(Autocomplete.pathRequest(input: input)!, cwd: cwd, home: "/home/u")
        }
        XCTAssertEqual(resolve("cat /etc/ng", cwd: nil), "/etc")
        XCTAssertEqual(resolve("cat ~/.ss", cwd: "/tmp"), "/home/u")
        XCTAssertEqual(resolve("cat no", cwd: nil), "/home/u", "an unknown folder falls back to home")
        XCTAssertEqual(resolve("cat no", cwd: "~/src"), "/home/u/src")
        XCTAssertEqual(resolve("cat ../lib/x", cwd: "/srv/app/bin"), "/srv/app/lib")
        XCTAssertEqual(resolve("cat My\\ Docs/a", cwd: "/home/u"), "/home/u/My Docs")
        XCTAssertNil(resolve("cat ~bob/x", cwd: nil))
    }

    func testPathSuggestions() {
        let entries: [(name: String, isDirectory: Bool)] = [
            ("src", true), ("scripts", true), ("setup.py", false), (".secret", false), ("sbin\u{1B}[31m", false),
            ("My Docs", true), ("readme", false),
        ]
        let request = Autocomplete.PathRequest(directory: "", typedName: "s", foldersOnly: false)
        let suggestions = Autocomplete.pathSuggestions(entries, request: request)
        XCTAssertEqual(suggestions.map(\.text), ["scripts/", "src/", "setup.py"], "folders first, no hidden, no control codes")
        XCTAssertEqual(suggestions.map(\.insertion), ["cripts/", "rc/", "etup.py"])

        let folders = Autocomplete.pathSuggestions(
            entries, request: Autocomplete.PathRequest(directory: "", typedName: "s", foldersOnly: true))
        XCTAssertEqual(folders.map(\.text), ["scripts/", "src/"])

        let hidden = Autocomplete.pathSuggestions(
            entries, request: Autocomplete.PathRequest(directory: "", typedName: ".", foldersOnly: false))
        XCTAssertEqual(hidden.map(\.text), [".secret"])

        let spaced = Autocomplete.pathSuggestions(
            entries, request: Autocomplete.PathRequest(directory: "", typedName: "My\\ D", foldersOnly: false))
        XCTAssertEqual(spaced.map(\.insertion), ["ocs/"])
        let unescaped = Autocomplete.pathSuggestions(
            entries, request: Autocomplete.PathRequest(directory: "", typedName: "M", foldersOnly: false))
        XCTAssertEqual(unescaped.map(\.insertion), ["y\\ Docs/"])
    }

    func testEscaping() {
        XCTAssertEqual(Autocomplete.escape("a b(1)&.txt"), "a\\ b\\(1\\)\\&.txt")
        XCTAssertEqual(Autocomplete.escape("ünï-code_1.0"), "ünï-code_1.0")
        XCTAssertEqual(Autocomplete.unescape("a\\ b\\\\c"), "a b\\c")
    }

    func testSessionCommands() {
        var commands = SessionCommands()
        commands.record("  ls -la ")
        commands.record("uptime")
        commands.record("ls -la")
        commands.record("")
        commands.record("bad\u{1B}[0m")
        XCTAssertEqual(commands.commands, ["ls -la", "uptime"])
        for index in 0..<300 { commands.record("echo \(index)") }
        XCTAssertEqual(commands.commands.count, SessionCommands.limit)
        XCTAssertEqual(commands.commands.first, "echo 299")
    }
}

@MainActor
final class PathListingCacheTests: XCTestCase {
    private func entry(_ name: String, _ kind: RemoteEntryKind, unsafe: Bool = false) -> RemoteEntry {
        RemoteEntry(name: name, path: "/x/\(name)", kind: kind, size: nil, permissions: nil, modifiedSecs: nil, unsafeName: unsafe)
    }

    func testListsOnceWhileFreshAndDropsUnsafeNames() async throws {
        var clock = Date(timeIntervalSince1970: 0)
        let cache = PathListingCache(ttl: 10, now: { clock })
        var calls = 0
        let list: (String) async throws -> [RemoteEntry] = { _ in
            calls += 1
            return [self.entry("a", .directory), self.entry("b", .file), self.entry("c/d", .file, unsafe: true)]
        }
        let first = try await cache.entries(in: "/x", list: list)
        XCTAssertEqual(first.map(\.name), ["a", "b"])
        XCTAssertEqual(first.map(\.isDirectory), [true, false])
        _ = try await cache.entries(in: "/x", list: list)
        XCTAssertEqual(calls, 1)
        clock = clock.addingTimeInterval(11)
        _ = try await cache.entries(in: "/x", list: list)
        XCTAssertEqual(calls, 2)

        var homes = 0
        let home = try await cache.home { homes += 1; return "/home/u" }
        _ = try await cache.home { homes += 1; return "/elsewhere" }
        XCTAssertEqual(home, "/home/u")
        XCTAssertEqual(homes, 1)
    }

    func testSettingsAreOffUntilTurnedOn() {
        let defaults = MemoryPreferences()
        let settings = AutocompleteSettings(defaults: defaults)
        XCTAssertFalse(settings.enabled)
        XCTAssertFalse(settings.useAI)
        XCTAssertTrue(settings.useServerHistory)
        settings.enabled = true
        XCTAssertTrue(AutocompleteSettings(defaults: defaults).enabled)
    }
}
