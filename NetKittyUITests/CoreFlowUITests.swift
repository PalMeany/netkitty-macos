import XCTest

/// Drives the real app from a seeded vault through a real connection to a private sshd.
///
/// Never run this on a Mac someone is using. `scripts/ui-test.sh` says why, and refuses by
/// default.
///
/// It sends no keystrokes at all. Synthetic typing combines with whatever modifier a person
/// is holding, so that a capital Q under Cmd is the macOS logout shortcut, and typing a key
/// file that way raised logout dialogs on a working session. All test data comes in through
/// `NETKITTY_SEED_FILE`, and the command for the shell through the same file. So there is
/// no `typeText` or `typeKey` here, and none may be added.
///
/// It stays off the clipboard, takes no screenshots and records nothing.
final class CoreFlowUITests: XCTestCase {
    private var app: XCUIApplication!
    private var directory: URL!

    private static let hostLabel = "Private sshd"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private var terminalLog: URL { directory.appendingPathComponent("terminal.log") }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func click(_ id: String) {
        let target = element(id)
        XCTAssertTrue(target.waitForExistence(timeout: 6), "no \(id)")
        target.click()
    }

    /// Launches on a fresh vault from the seed `ui-test.sh` wrote; `variable` picks which.
    private func launch(seedVariable variable: String = "NETKITTY_UI_SEED_FILE") throws {
        guard let seed = ProcessInfo.processInfo.environment[variable] else {
            throw XCTSkip("Run scripts/ui-test.sh, and only on a dedicated machine.")
        }
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("nk-ui-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchEnvironment["NETKITTY_DATA_DIR"] = directory.path
        app.launchEnvironment["NETKITTY_MEMORY_SECRETS"] = "1"
        app.launchEnvironment["NETKITTY_SEED_FILE"] = seed
        app.launchEnvironment["NETKITTY_TERMINAL_LOG"] = terminalLog.path
        app.launch()
        addTeardownBlock { [app] in app?.terminate() }
    }

    /// Waits for the seed's first command to come back from the shell.
    private func assertShellAnswered() {
        var output = ""
        for _ in 0..<80 where !output.contains("ui-42-marker") {
            Thread.sleep(forTimeInterval: 0.25)
            output = (try? String(contentsOf: terminalLog, encoding: .utf8)) ?? ""
        }
        XCTAssertTrue(output.contains("ui-42-marker"), "the shell's output reached the terminal")
    }

    func testCoreFlow() throws {
        try launch()

        // The seed made a vault, a key, an identity and a host.
        let row = app.staticTexts[Self.hostLabel].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the seeded host")

        // Connect, and trust the key on first use.
        row.doubleClick()
        let trust = element("trustHostKey")
        XCTAssertTrue(trust.waitForExistence(timeout: 10), "the first-use sheet")
        trust.click()

        // The seed's command goes to the shell, and its output has to come back.
        assertShellAnswered()

        // Files, in a tab on the same connection.
        app.menuBars.menuBarItems["Session"].click()
        app.menuItems["Open Files"].click()
        XCTAssertTrue(element("sftpTable").waitForExistence(timeout: 10))

        // Lock: nothing decrypted may stay on screen.
        app.menuBars.menuBarItems["File"].click()
        app.menuItems["Lock NetKitty"].click()
        XCTAssertTrue(app.staticTexts["NetKitty is locked"].firstMatch.waitForExistence(timeout: 6))
    }

    /// `ssh -i key -p port user@host` in the omnibox connects at once, in a new tab, without
    /// saving a host: the bug was that Return opened the New Host form instead.
    func testQuickConnectFromOmnibox() throws {
        try launch(seedVariable: "NETKITTY_UI_QUICK_SEED_FILE")
        click("omniboxConnect")
        let trust = element("trustHostKey")
        XCTAssertTrue(trust.waitForExistence(timeout: 10), "the first-use sheet")
        trust.click()
        assertShellAnswered()
        XCTAssertTrue(element("sessionTab").exists, "a terminal tab")
        XCTAssertFalse(element("hostAddress").exists, "no New Host form")

        // Nothing was saved: the seeded host is still the only one.
        click("tabVaults")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "hostCard").count, 1)
    }

    /// Save as Host is the separate action: it fills the form from the line, connects nothing.
    func testSaveAsHostFromOmnibox() throws {
        try launch(seedVariable: "NETKITTY_UI_QUICK_SEED_FILE")
        click("omniboxSaveHost")
        let address = element("hostAddress")
        XCTAssertTrue(address.waitForExistence(timeout: 6), "the New Host form")
        XCTAssertEqual(address.value as? String, "127.0.0.1")
        XCTAssertEqual(element("hostPort").value as? String, ProcessInfo.processInfo.environment["NETKITTY_UI_PORT"])
        XCTAssertFalse(element("sessionTab").exists, "no terminal tab")

        // It saves itself, and its card takes the draft's place: two hosts, no placeholder.
        let cards = app.descendants(matching: .any).matching(identifier: "hostCard")
        for _ in 0..<20 where cards.count < 2 { Thread.sleep(forTimeInterval: 0.25) }
        XCTAssertEqual(cards.count, 2)
        XCTAssertFalse(app.staticTexts["Enter IP or Hostname…"].exists, "the draft placeholder")
    }
}
