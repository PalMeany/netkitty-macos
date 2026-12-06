import Foundation
import XCTest

@testable import NetKittyLogic

/// The security key prompts, driven the way the core drives them, from its own threads.
/// No token is touched.
@MainActor
final class SecurityKeyTests: XCTestCase {
    private let signIn = SecurityKeyRequest(
        purpose: .signIn, host: "bastion.example", port: 2222, username: "deploy", jumpIndex: nil,
        keyFingerprint: "SHA256:abc")

    func testTouchShowsUntilTheCoreSaysItIsDone() async {
        let prompts = SecurityKeyPrompts()
        let bridge: SecurityKeyPrompter = prompts.bridge
        let request = signIn
        Task.detached { bridge.onTouchNeeded(request: request) }
        await waitUntil { prompts.current != nil }
        XCTAssertEqual(prompts.current, .touch(signIn))
        Task.detached { bridge.onTouchFinished() }
        await waitUntil { prompts.current == nil }
        XCTAssertNil(prompts.current)
    }

    func testTouchThenFinishedInOneBurstKeepsOrder() async {
        let prompts = SecurityKeyPrompts()
        let bridge: SecurityKeyPrompter = prompts.bridge
        let request = signIn
        let done = expectation(description: "sent")
        Task.detached {
            bridge.onTouchNeeded(request: request)
            bridge.onTouchFinished()
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 2)
        await waitUntil(0.3) { false }
        XCTAssertNil(prompts.current, "finished came after needed")
    }

    func testPinIsAnsweredOnce() async {
        let prompts = SecurityKeyPrompts()
        let bridge: SecurityKeyPrompter = prompts.bridge
        let request = signIn
        let answer = Task.detached { await bridge.requestPin(request: request, retry: false) }
        await waitUntil { prompts.current != nil }
        XCTAssertEqual(prompts.current, .pin(signIn, retry: false))
        prompts.answerPin("1234")
        let pin = await answer.value
        XCTAssertEqual(pin, "1234")
        XCTAssertNil(prompts.current)
        prompts.answerPin("again")  // nothing waits: no crash, nothing shown
        XCTAssertNil(prompts.current)
    }

    func testCancelAnswersNilAndAnEmptyPinIsACancel() async {
        let prompts = SecurityKeyPrompts()
        let bridge: SecurityKeyPrompter = prompts.bridge
        let request = signIn
        let first = Task.detached { await bridge.requestPin(request: request, retry: true) }
        await waitUntil { prompts.current != nil }
        XCTAssertEqual(prompts.current?.id, "pin-retry")
        prompts.cancel()
        let cancelled = await first.value
        XCTAssertNil(cancelled)

        let second = Task.detached { await bridge.requestPin(request: request, retry: false) }
        await waitUntil { prompts.current != nil }
        prompts.answerPin("")
        let empty = await second.value
        XCTAssertNil(empty)
    }

    func testCancellingTheCoreTaskAnswersTheOpenPrompt() async {
        let prompts = SecurityKeyPrompts()
        let bridge: SecurityKeyPrompter = prompts.bridge
        let request = signIn
        let task = Task.detached { await bridge.requestPin(request: request, retry: false) }
        await waitUntil { prompts.current != nil }
        task.cancel()
        let value = await task.value
        XCTAssertNil(value)
        await waitUntil { prompts.current == nil }
        XCTAssertNil(prompts.current)
    }

    func testCancelDuringATouchStopsSigningIn() {
        let prompts = SecurityKeyPrompts()
        var stopped = 0
        prompts.onCancelTouch = { stopped += 1 }
        prompts.touchNeeded(signIn)
        prompts.cancel()
        XCTAssertEqual(stopped, 1)
        XCTAssertNil(prompts.current)
        prompts.cancel()
        XCTAssertEqual(stopped, 1, "nothing on screen, nothing to stop")
    }

    func testATouchDoesNotHideAnOpenPinPrompt() async {
        let prompts = SecurityKeyPrompts()
        let request = signIn
        let answer = Task { await prompts.askPin(request, retry: false) }
        await waitUntil { prompts.current != nil }
        prompts.touchNeeded(request)
        XCTAssertEqual(prompts.current, .pin(signIn, retry: false))
        prompts.cancel()
        _ = await answer.value
    }

    func testPurposeText() {
        XCTAssertEqual(signIn.purposeText, "To sign in to deploy@bastion.example:2222.")
        var jump = signIn
        jump.jumpIndex = 0
        jump.port = 22
        XCTAssertEqual(jump.purposeText, "To sign in to jump host 1, deploy@bastion.example.")
        let generate = SecurityKeyRequest(
            purpose: .generate, host: nil, port: nil, username: nil, jumpIndex: nil, keyFingerprint: nil)
        XCTAssertEqual(generate.purposeText, "To make a new key on it.")
        var hostile = signIn
        hostile.host = "evil\n\u{1B}[2Jhost"
        XCTAssertFalse(hostile.purposeText.contains("\n"))
        XCTAssertFalse(hostile.purposeText.contains("\u{1B}"))
    }

    func testSecurityKeyCardsSaySo() {
        let sk = SshKeyRecord(
            id: "k", label: "YubiKey", algorithm: "sk-ed25519",
            publicOpenssh: "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tAAAAIA== yubikey",
            privateOpenssh: "", passphrase: nil, fingerprintSha256: "SHA256:x", certificateOpenssh: nil,
            readOnly: false, extraJson: "")
        XCTAssertTrue(KeychainListing.isSecurityKey(sk))
        XCTAssertEqual(KeychainListing.keySubtitle(sk), "Type ED25519-SK · Security key")
        var plain = sk
        plain.algorithm = "ed25519"
        plain.publicOpenssh = Fixtures.fixturePublicKey
        XCTAssertFalse(KeychainListing.isSecurityKey(plain))
        XCTAssertEqual(KeychainListing.keySubtitle(plain), "Type ED25519")
    }

    func testTheAppRegistersItsPrompter() async throws {
        let app = try await makeUnlockedApp()
        XCTAssertNotNil(app.securityKeys.bridge)
        app.securityKeys.touchNeeded(signIn)
        app.securityKeys.cancel()
        XCTAssertNil(app.securityKeys.current)
        // Nothing here makes a key: that would reach for a real USB token.
    }
}
