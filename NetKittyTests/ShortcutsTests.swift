import XCTest

@testable import NetKittyLogic

final class ShortcutsTests: XCTestCase {
    func testEveryActionIsListedOnce() {
        let actions = Shortcuts.all.map(\.action)
        XCTAssertEqual(Set(actions).count, actions.count)
        XCTAssertEqual(Set(actions), Set(ShortcutAction.allCases))
        // The table lists every entry in a group, in the catalog's order.
        XCTAssertEqual(Shortcuts.groups.flatMap { $0.shortcuts.map(\.action) }, actions)
        XCTAssertTrue(Shortcuts.groups.allSatisfy { !$0.shortcuts.isEmpty })
    }

    /// The menu bar holds the app's keys and the system's together, so none may repeat.
    func testMenuKeysAreUnique() {
        let menuKeys = Shortcuts.all.filter { $0.scope != .hostList }.flatMap(\.combos)
        XCTAssertEqual(Set(menuKeys).count, menuKeys.count, duplicates(menuKeys))
    }

    /// A key of the host list is unique there, and the menu never takes it first.
    func testHostListKeysAreUniqueAndFreeOfTheMenu() {
        let listKeys = Shortcuts.all.filter { $0.scope == .hostList }.flatMap(\.combos)
        XCTAssertEqual(Set(listKeys).count, listKeys.count, duplicates(listKeys))
        let menuKeys = Set(Shortcuts.all.filter { $0.scope != .hostList }.flatMap(\.combos))
        XCTAssertTrue(menuKeys.isDisjoint(with: listKeys))
    }

    func testMenuKeysUseCommand() {
        // Without ⌘ or ⌃ a menu key would swallow typing in the terminal.
        for shortcut in Shortcuts.all where shortcut.scope != .hostList {
            for combo in shortcut.combos {
                XCTAssertFalse(
                    combo.modifiers.isDisjoint(with: [.command, .control]), "\(shortcut.title) needs ⌘ or ⌃")
            }
        }
    }

    func testFamilies() {
        let tabs = Shortcuts.shortcut(.selectTab)
        XCTAssertEqual(tabs.combos.count, 9)
        XCTAssertEqual(tabs.familyKey, "1…9")
        XCTAssertEqual(Shortcuts.combo(.selectTab, at: 2), KeyCombo("3"))
        XCTAssertNil(Shortcuts.combo(.selectTab, at: 9))
        XCTAssertEqual(Shortcuts.shortcut(.focusPane).combos.map(\.keyCap), ["←", "→", "↑", "↓"])
    }

    func testDrawnAsMenusDrawThem() {
        XCTAssertEqual(KeyCombo("t", [.shift, .command]).text, "⇧⌘T")
        XCTAssertEqual(KeyCombo("T", [.command, .shift]), KeyCombo("t", [.shift, .command]))
        XCTAssertEqual(KeyCombo("l", [.command, .control]).caps, ["⌃", "⌘", "L"])
        XCTAssertEqual(KeyCombo("0", [.command, .option]).text, "⌥⌘0")
        XCTAssertEqual(KeyCombo("-").text, "⌘−")
        XCTAssertEqual(KeyCombo(.returnKey, []).text, "↩")
        XCTAssertEqual(Shortcuts.help("New Tab", .newTab), "New Tab (⌘T)")
        XCTAssertEqual(Shortcuts.help("Disconnect", .disconnect), "Disconnect")
        XCTAssertNil(Shortcuts.combo(.disconnect))
    }

    /// The keys Termius has for these actions, so that hands used to it keep working.
    func testTermiusKeys() {
        let expected: [(ShortcutAction, String)] = [
            (.newTab, "⌘T"), (.newLocalTerminal, "⌘L"), (.closeTab, "⌘W"), (.nextTab, "⇧⌘]"),
            (.previousTab, "⇧⌘["), (.showPortForwarding, "⌘P"), (.commandPalette, "⌘K"),
            (.jumpTo, "⌘J"), (.find, "⌘F"), (.sidePanel, "⌘."), (.broadcast, "⌘B"),
            (.showSnippets, "⇧⌘S"), (.saveWorkspace, "⌘S"), (.copy, "⌘C"), (.paste, "⌘V"), (.selectAll, "⌘A"),
        ]
        for (action, text) in expected {
            XCTAssertEqual(Shortcuts.combo(action)?.text, text, "\(action)")
        }
        XCTAssertEqual(Shortcuts.combo(.focusPane, at: 0)?.text, "⌥⌘←")
        XCTAssertEqual(Shortcuts.combo(.selectTab, at: 0)?.text, "⌘1")
    }

    private func duplicates(_ combos: [KeyCombo]) -> String {
        var seen: [KeyCombo: Int] = [:]
        combos.forEach { seen[$0, default: 0] += 1 }
        return seen.filter { $0.value > 1 }.map(\.key.text).sorted().joined(separator: ", ")
    }
}

@MainActor
final class TabOrderTests: XCTestCase {
    func testMoveSelectedTabStaysWithinTheSessions() {
        let strip = TabStrip()
        let ids = (0..<3).map { _ in UUID() }
        ids.forEach(strip.add)
        strip.select(.session(ids[0]))
        strip.moveSelected(by: -1)
        XCTAssertEqual(strip.sessions, ids, "The first session does not pass the pinned tabs")
        strip.moveSelected(by: 1)
        XCTAssertEqual(strip.sessions, [ids[1], ids[0], ids[2]])
        strip.moveSelected(by: 1)
        strip.moveSelected(by: 1)
        XCTAssertEqual(strip.sessions, [ids[1], ids[2], ids[0]])
        XCTAssertEqual(strip.selection, .session(ids[0]))

        strip.select(.vaults)
        strip.moveSelected(by: 1)
        XCTAssertEqual(strip.sessions, [ids[1], ids[2], ids[0]], "Pinned tabs do not move")
    }

    func testClosedTabsKeepTheNewestAndOpenLastFirst() {
        var closed = ClosedTabs()
        closed.record(ClosedTab(hostIds: [], sideBySide: true))
        XCTAssertTrue(closed.isEmpty, "A tab with no host is not kept")
        for index in 0..<(ClosedTabs.limit + 2) {
            closed.record(ClosedTab(hostIds: ["h\(index)"], sideBySide: true))
        }
        XCTAssertEqual(closed.tabs.count, ClosedTabs.limit)
        XCTAssertEqual(closed.popLast()?.hostIds, ["h\(ClosedTabs.limit + 1)"])
        XCTAssertEqual(closed.tabs.first?.hostIds, ["h2"])
        closed.forgetAll()
        XCTAssertNil(closed.popLast())
    }
}
