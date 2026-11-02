import XCTest

/// Drives the real app: a local vault, a key, an identity and a host, then a real connection
/// to a private sshd. `scripts/ui-test.sh` starts that sshd and sets the environment.
///
/// It stays off the clipboard, and reads nothing from the checkout. Screenshots are of this
/// app's own windows only.
final class CoreFlowUITests: XCTestCase {
    private var app: XCUIApplication!
    private var directory: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(appearance: String) throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("nk-ui-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchEnvironment["NETKITTY_DATA_DIR"] = directory.path
        app.launchEnvironment["NETKITTY_MEMORY_SECRETS"] = "1"
        app.launchEnvironment["NETKITTY_APPEARANCE"] = appearance
        app.launchEnvironment["NETKITTY_TERMINAL_LOG"] = terminalLog.path
        app.launch()
    }

    private var terminalLog: URL { directory.appendingPathComponent("terminal.log") }

    private func shot(_ name: String) {
        guard let path = ProcessInfo.processInfo.environment["NETKITTY_UI_SHOTS"], !path.isEmpty
        else { return }
        Thread.sleep(forTimeInterval: 0.4)
        let url = URL(fileURLWithPath: path).appendingPathComponent("\(name).png")
        try? app.windows.firstMatch.screenshot().pngRepresentation.write(to: url)
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func click(_ id: String) {
        let target = element(id)
        XCTAssertTrue(target.waitForExistence(timeout: 6), "no \(id)")
        target.click()
    }

    private func fill(_ field: XCUIElement, _ text: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 6), "no field for \(text)")
        field.click()
        field.typeText(text)
    }

    private func fill(_ id: String, _ text: String) {
        fill(element(id), text)
    }

    func testCoreFlowLight() throws {
        try runCoreFlow(appearance: "light")
    }

    func testCoreFlowDark() throws {
        try runCoreFlow(appearance: "dark")
    }

    private func runCoreFlow(appearance: String) throws {
        let environment = ProcessInfo.processInfo.environment
        guard let port = environment["NETKITTY_UI_SSH_PORT"],
            let keyText = environment["NETKITTY_UI_SSH_KEY_TEXT"],
            let user = environment["NETKITTY_UI_SSH_USER"]
        else {
            throw XCTSkip("Run scripts/ui-test.sh.")
        }
        try launch(appearance: appearance)
        addTeardownBlock { [app] in app?.terminate() }
        shot("\(appearance)-01-welcome")

        click("createLocalVault")
        XCTAssertTrue(element("addHost").waitForExistence(timeout: 6))
        shot("\(appearance)-02-empty-vault")

        // An SSH key, typed in. A test has no business touching the clipboard.
        app.staticTexts["SSH Keys"].firstMatch.click()
        click("addKey")
        app.menuItems["Import Key…"].click()
        fill("keyLabel", "Test key")
        fill("keyText", keyText + "\n")
        shot("\(appearance)-03-import-key")
        click("sheetConfirm")
        XCTAssertTrue(app.staticTexts["Test key"].waitForExistence(timeout: 6), "the key was saved")
        shot("\(appearance)-04-keys")

        // An identity that uses it.
        app.staticTexts["Identities"].firstMatch.click()
        click("addIdentity")
        fill("identityLabel", "Me")
        fill("identityUsername", user)
        let keyPicker = element("identityKey")
        XCTAssertTrue(keyPicker.waitForExistence(timeout: 6))
        keyPicker.click()
        app.menuItems["Test key"].click()
        click("sheetConfirm")

        // A host.
        click("sidebarHosts")
        click("addHost")
        fill("hostLabel", "Private sshd")
        fill("hostAddress", "127.0.0.1")
        let portField = element("hostPort")
        portField.click()
        portField.typeKey("a", modifierFlags: .command)
        portField.typeText(port)
        let identityPicker = element("hostIdentity")
        identityPicker.click()
        app.menuItems["Me (\(user))"].click()
        shot("\(appearance)-05-host-editor")
        click("sheetConfirm")
        shot("\(appearance)-06-hosts")

        // Connect, and trust the key on first use.
        let row = app.staticTexts["Private sshd"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        row.doubleClick()
        let trust = element("trustHostKey")
        XCTAssertTrue(trust.waitForExistence(timeout: 10), "the first-use sheet")
        shot("\(appearance)-07-host-key")
        trust.click()

        // See real output come back through the terminal.
        var output = ""
        for _ in 0..<40 where !output.contains("$") && !output.contains("%") {
            Thread.sleep(forTimeInterval: 0.25)
            output = (try? String(contentsOf: terminalLog, encoding: .utf8)) ?? ""
        }
        app.typeText("echo ui-$((6*7))-marker; stty size\r")
        for _ in 0..<40 where !output.contains("ui-42-marker") {
            Thread.sleep(forTimeInterval: 0.25)
            output = (try? String(contentsOf: terminalLog, encoding: .utf8)) ?? ""
        }
        XCTAssertTrue(output.contains("ui-42-marker"), "the shell's output reached the terminal")
        shot("\(appearance)-08-terminal")

        // Files, in a tab on the same connection.
        app.menuBars.menuBarItems["Session"].click()
        app.menuItems["Open Files"].click()
        XCTAssertTrue(element("sftpTable").waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 0.6)
        shot("\(appearance)-09-files")

        // Lock: nothing decrypted may stay on screen.
        app.typeKey("l", modifierFlags: [.command, .control])
        XCTAssertTrue(app.staticTexts["NetKitty is locked"].firstMatch.waitForExistence(timeout: 6))
        shot("\(appearance)-10-locked")
    }
}
