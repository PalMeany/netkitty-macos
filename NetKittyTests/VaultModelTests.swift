import XCTest

@testable import NetKitty

@MainActor
final class AppModelTests: XCTestCase {
    func testFirstRunOffersWelcome() throws {
        let app = try makeTestApp()
        XCTAssertEqual(app.phase, .welcome)
        XCTAssertTrue(app.isLocked)
    }

    func testLocalVaultWorksWithNoAccountAndNeverSyncs() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        XCTAssertEqual(app.phase, .unlocked)
        XCTAssertEqual(app.status?.signedIn, false)
        XCTAssertNil(app.sync.lastError, "a local vault must not even try to sync")
    }

    func testLockDropsEveryDecryptedItem() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        var host = HostRecord.draft()
        host.label = "web"
        host.address = "192.0.2.1"
        try app.vault.save(host)
        var identity = IdentityRecord.draft()
        identity.label = "me"
        identity.username = "root"
        identity.password = "not for the screen"
        try app.vault.save(identity)
        XCTAssertEqual(app.vault.hosts.count, 1)

        app.lock()
        XCTAssertEqual(app.phase, .locked)
        XCTAssertTrue(app.vault.hosts.isEmpty)
        XCTAssertTrue(app.vault.identities.isEmpty)
        XCTAssertThrowsError(try app.core?.listHosts()) { error in
            guard case CoreError.Locked = error else { return XCTFail("\(error)") }
        }

        await app.unlock()
        XCTAssertEqual(app.phase, .unlocked)
        XCTAssertEqual(app.vault.hosts.first?.label, "web")
    }

    func testMissingKeyOffersAWayOutInsteadOfALoop() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        app.lock()
        try app.environment.secretStore.delete(key: "account_key")
        await app.unlock()
        XCTAssertEqual(app.phase, .locked)
        XCTAssertTrue(app.keyIsMissing)
        try await app.removeVaultFromDevice()
        XCTAssertEqual(app.phase, .welcome)
        XCTAssertFalse(app.keyIsMissing)
    }

    func testAnUnusableDataDirectoryIsAFailureScreenNotACrash() throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("netkitty-test-\(UUID().uuidString)")
        try Data().write(to: file)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        let app = AppModel(
            environment: AppEnvironment(
                dataDirectory: file, secretStore: MemorySecretStore(), defaults: .standard,
                usesKeychain: false
            )
        )
        app.start()
        guard case .unavailable = app.phase else {
            return XCTFail("wanted a failure screen, got \(app.phase)")
        }
    }
}

@MainActor
final class VaultModelTests: XCTestCase {
    private var app: AppModel!

    override func setUp() async throws {
        app = try makeTestApp()
        try await app.createLocalVault()
    }

    private func host(_ label: String, group: String? = nil, identity: String? = nil) throws -> String {
        var record = HostRecord.draft(groupId: group)
        record.label = label
        record.address = "\(label).example.com"
        record.identityId = identity
        return try app.vault.save(record)
    }

    private func identity(_ label: String, user: String = "root") throws -> String {
        var record = IdentityRecord.draft()
        record.label = label
        record.username = user
        return try app.vault.save(record)
    }

    private func group(_ name: String, parent: String? = nil, defaultIdentity: String? = nil) throws -> String {
        var record = GroupRecord.draft(parentId: parent)
        record.name = name
        record.defaultIdentityId = defaultIdentity
        return try app.vault.save(record)
    }

    func testUnknownFieldsSurviveAnEdit() throws {
        var record = HostRecord.draft()
        record.label = "web"
        record.address = "192.0.2.1"
        record.extraJson = #"{"from_the_future":{"a":1}}"#
        record.jumpHostIds = [UUID().uuidString.lowercased()]
        record.agentForwarding = true
        let id = try app.vault.save(record)

        var edited = try XCTUnwrap(app.vault.host(id))
        edited.label = "renamed"
        try app.vault.save(edited)

        let saved = try XCTUnwrap(app.vault.host(id))
        XCTAssertEqual(saved.label, "renamed")
        XCTAssertEqual(saved.extraJson, #"{"from_the_future":{"a":1}}"#)
        XCTAssertEqual(saved.jumpHostIds, record.jumpHostIds)
        XCTAssertTrue(saved.agentForwarding)
    }

    func testIdentityComesFromTheNearestGroupDefault() throws {
        let outer = try identity("outer")
        let inner = try identity("inner")
        let top = try group("top", defaultIdentity: outer)
        let middle = try group("middle", parent: top)
        let leaf = try group("leaf", parent: middle, defaultIdentity: inner)

        let inMiddle = try XCTUnwrap(app.vault.host(try host("a", group: middle)))
        XCTAssertEqual(app.vault.resolvedIdentity(for: inMiddle)?.label, "outer")
        let inLeaf = try XCTUnwrap(app.vault.host(try host("b", group: leaf)))
        XCTAssertEqual(app.vault.resolvedIdentity(for: inLeaf)?.label, "inner")
        let own = try XCTUnwrap(app.vault.host(try host("c", group: leaf, identity: outer)))
        XCTAssertEqual(app.vault.resolvedIdentity(for: own)?.label, "outer")
    }

    func testDanglingReferencesCountAsUnset() throws {
        let gone = UUID().uuidString.lowercased()
        var record = HostRecord.draft(groupId: gone)
        record.label = "orphan"
        record.address = "192.0.2.9"
        record.identityId = UUID().uuidString.lowercased()
        let id = try app.vault.save(record)
        let saved = try XCTUnwrap(app.vault.host(id))
        XCTAssertNil(app.vault.resolvedIdentity(for: saved))
        XCTAssertEqual(app.vault.hosts(inGroup: nil, matching: "").count, 1)
    }

    func testGroupCycleDoesNotHang() throws {
        let first = try group("a")
        let second = try group("b", parent: first)
        var looped = try XCTUnwrap(app.vault.group(first))
        looped.parentId = second
        try app.vault.save(looped)
        let hostId = try host("in-cycle", group: first)
        XCTAssertNil(app.vault.resolvedIdentity(for: try XCTUnwrap(app.vault.host(hostId))))
    }

    func testGroupFilterIncludesSubgroups() throws {
        let top = try group("top")
        let child = try group("child", parent: top)
        _ = try host("a", group: top)
        _ = try host("b", group: child)
        _ = try host("c")
        XCTAssertEqual(app.vault.hosts(inGroup: top, matching: "").map(\.label), ["a", "b"])
        XCTAssertEqual(app.vault.hosts(inGroup: child, matching: "").map(\.label), ["b"])
        XCTAssertEqual(app.vault.hosts(inGroup: nil, matching: "").count, 3)
    }

    func testSearchMatchesEveryTermAcrossFields() throws {
        let deploy = try identity("deploy", user: "deployer")
        var record = HostRecord.draft()
        record.label = "Web Server"
        record.address = "10.0.0.1"
        record.tags = ["production"]
        record.identityId = deploy
        try app.vault.save(record)
        _ = try host("other")

        func matches(_ text: String) -> [String] {
            app.vault.hosts(inGroup: nil, matching: text).map(\.label)
        }
        XCTAssertEqual(matches("web"), ["Web Server"])
        XCTAssertEqual(matches("10.0"), ["Web Server"])
        XCTAssertEqual(matches("prod deployer"), ["Web Server"])
        XCTAssertEqual(matches("prod other"), [])
    }

    func testDeletingHostsAndGeneratingKeys() throws {
        let id = try host("a")
        try app.vault.delete(id)
        XCTAssertTrue(app.vault.hosts.isEmpty)

        try app.vault.generateKey(label: "mine")
        let key = try XCTUnwrap(app.vault.sshKeys.first)
        XCTAssertEqual(key.algorithm, "ed25519")
        XCTAssertTrue(key.fingerprintSha256.hasPrefix("SHA256:"))
        let facts = try inspectSshKey(privateOpenssh: key.privateOpenssh, passphrase: nil)
        XCTAssertEqual(facts.fingerprintSha256, key.fingerprintSha256)
    }

    func testImportRejectsGarbage() {
        XCTAssertThrowsError(
            try app.vault.importKey(label: "bad", privateOpenssh: "not a key", passphrase: nil)
        )
    }
}

@MainActor
final class AccountRulesTests: XCTestCase {
    func testPasswordStrength() {
        XCTAssertNotNil(PasswordRules.problem(with: "short"))
        XCTAssertNil(PasswordRules.problem(with: ""), "an empty field is not an error yet")
        XCTAssertNil(PasswordRules.problem(with: "correct horse battery staple 42"))
    }

    func testServerFormRefusesPlainHTTP() async throws {
        let form = ServerForm(url: "http://example.com", allowInsecure: false)
        await form.check()
        XCTAssertNil(form.info)
        XCTAssertNotNil(form.error)
    }

    func testServerFormApplyKeepsTheOldServerWhenTheNewOneIsBad() async throws {
        let app = try makeTestApp()
        let before = app.status?.serverUrl
        let form = ServerForm(url: "http://127.0.0.1:9", allowInsecure: false)
        let applied = await form.apply(to: app)
        XCTAssertFalse(applied)
        XCTAssertEqual(app.status?.serverUrl, before)
        XCTAssertNotNil(form.error)
    }

    func testCommitFailuresFollowTheRule() {
        XCTAssertEqual(CommitFailure(CoreError.CredentialChangeUnknown(mayRetry: true)), .retry)
        XCTAssertEqual(
            CommitFailure(CoreError.Server(status: 429, code: "rate_limited", message: "", retryAfterSecs: 5)),
            .retry, "a 429 sends the same object again"
        )
        XCTAssertEqual(
            CommitFailure(CoreError.CredentialChangeUnknown(mayRetry: false)), .signInToCheck
        )
        XCTAssertEqual(
            CommitFailure(CoreError.WrongCredentials),
            .startOver(CoreError.WrongCredentials.displayMessage), "anything else changed nothing"
        )
    }

    func testAStoreFailureIsNotPresentedAsAFailure() {
        XCTAssertNil(secretStoreNotice(nil))
        let notice = secretStoreNotice("the request was cancelled")
        XCTAssertTrue(notice?.contains("in force") == true)
        XCTAssertFalse(notice?.contains("cancelled") == true, "the raw reason is not the point")
    }

    func testOnlyAPendingStepWarnsBeforeQuitting() throws {
        let app = try makeTestApp()
        XCTAssertFalse(CredentialFlow.signIn.holdsPendingChange)
        XCTAssertFalse(CredentialFlow.register(RegisterFlow(app: app)).holdsPendingChange)
        XCTAssertFalse(CredentialFlow.recover(RecoveryFlow(app: app)).holdsPendingChange)
    }

    func testRecoveryCodeIsCheckedBeforeAnyCall() throws {
        let flow = RecoveryFlow(app: try makeTestApp())
        flow.recoveryCode = "not a code"
        XCTAssertFalse(flow.codeIsValid)
    }

    func testRecoveryPasswordRules() throws {
        let flow = RecoveryFlow(app: try makeTestApp())
        flow.newPassword = "correct horse battery staple 42"
        flow.confirmPassword = "something else"
        XCTAssertFalse(flow.canSetPassword)
        XCTAssertEqual(flow.passwordProblem, "The passwords do not match.")
        flow.confirmPassword = flow.newPassword
        XCTAssertTrue(flow.canSetPassword)
    }
}
