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

    func testCoreFlow() throws {
        guard let seed = ProcessInfo.processInfo.environment["NETKITTY_UI_SEED_FILE"] else {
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

        // The seed made a vault, a key, an identity and a host.
        let row = app.staticTexts[Self.hostLabel].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the seeded host")

        // Connect, and trust the key on first use.
        row.doubleClick()
        let trust = element("trustHostKey")
        XCTAssertTrue(trust.waitForExistence(timeout: 10), "the first-use sheet")
        trust.click()

        // The seed's command goes to the shell, and its output has to come back.
        var output = ""
        for _ in 0..<80 where !output.contains("ui-42-marker") {
            Thread.sleep(forTimeInterval: 0.25)
            output = (try? String(contentsOf: terminalLog, encoding: .utf8)) ?? ""
        }
        XCTAssertTrue(output.contains("ui-42-marker"), "the shell's output reached the terminal")

        // Files, in a tab on the same connection.
        app.menuBars.menuBarItems["Session"].click()
        app.menuItems["Open Files"].click()
        XCTAssertTrue(element("sftpTable").waitForExistence(timeout: 10))

        // Lock: nothing decrypted may stay on screen.
        app.menuBars.menuBarItems["File"].click()
        app.menuItems["Lock NetKitty"].click()
        XCTAssertTrue(app.staticTexts["NetKitty is locked"].firstMatch.waitForExistence(timeout: 6))
    }
}
