import XCTest

@testable import NetKittyLogic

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
        let file = testFolder("netkitty-test-")
        try Data().write(to: file)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        let app = AppModel(
            environment: AppEnvironment(
                dataDirectory: file, secretStore: MemorySecretStore(),
                defaults: MemoryPreferences(), usesKeychain: false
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
    func testAccountAddressesArePlain() {
        XCTAssertTrue(AccountEmail.isPlain("name@example.com"))
        XCTAssertTrue(AccountEmail.isPlain("  name@example.com\n"), "it trims, as the server does")
        XCTAssertEqual(AccountEmail.cleaned(" name@example.com "), "name@example.com")
        for address in [
            "plain", "@example.com", "name@", "a@b@c", "with space@example.com",
            "\"ceo@corp.example\"<attacker@evil.example>", "name@[192.0.2.1]", "a,b@example.com",
            "a\u{0}b@example.com", String(repeating: "a", count: 250) + "@example.com",
        ] {
            XCTAssertFalse(AccountEmail.isPlain(address), address)
        }
        XCTAssertNil(AccountEmail.problem(with: ""), "an empty field is not an error yet")
        XCTAssertNotNil(AccountEmail.problem(with: "not an address"))
    }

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
        let limited = CommitFailure(
            CoreError.Server(status: 429, code: "rate_limited", message: "", retryAfterSecs: 5)
        )
        XCTAssertEqual(limited, .busy(retryAfter: 5))
        XCTAssertTrue(limited.keepsPending, "a 429 sends the same object again")
        XCTAssertEqual(limited.step, .waitAndRetry(retryAfter: 5))
        XCTAssertEqual(CommitFailure(CoreError.CredentialChangeUnknown(mayRetry: true)).step, .retryCommit)
        XCTAssertEqual(
            CommitFailure(CoreError.CredentialChangeUnknown(mayRetry: false)), .signInToCheck
        )
        XCTAssertFalse(CommitFailure.signInToCheck.keepsPending)
        XCTAssertEqual(CommitFailure.signInToCheck.step, .checkBySigningIn)
        XCTAssertEqual(
            CommitFailure(CoreError.WrongCredentials),
            .startOver(CoreError.WrongCredentials.displayMessage), "anything else changed nothing"
        )
        XCTAssertNil(CommitFailure(CoreError.WrongCredentials).step)
    }

    func testARateLimitReadsAsTryAgainShortly() {
        let plain = CoreError.Server(status: 429, code: "rate_limited", message: "x", retryAfterSecs: nil)
        XCTAssertEqual(plain.displayMessage, "The server is busy. Try again shortly.")
        XCTAssertTrue(plain.isRateLimited)
        XCTAssertTrue(RateLimit.isMessage(plain.displayMessage))

        let timed = CoreError.Server(status: 429, code: "rate_limited", message: "x", retryAfterSecs: 20)
        XCTAssertEqual(timed.displayMessage, "The server is busy. Try again in about 20 seconds.")
        let long = CoreError.Server(status: 429, code: "rate_limited", message: "x", retryAfterSecs: 150)
        XCTAssertEqual(long.displayMessage, "The server is busy. Try again in about 3 minutes.")

        XCTAssertFalse(CoreError.WrongCredentials.isRateLimited)
        XCTAssertFalse(RateLimit.isMessage(CoreError.WrongCredentials.displayMessage))
    }

    func testSyncFailuresKeepTheirMessage() {
        let sync = SyncCenter(defaults: MemoryPreferences())
        sync.postpone()
        XCTAssertTrue(sync.isPostponed)
        XCTAssertNil(sync.lastError)

        sync.fail(code: "network", message: "network error: refused")
        XCTAssertEqual(sync.lastError, "network error: refused")
        XCTAssertFalse(sync.isPostponed)
        sync.reset()
        XCTAssertNil(sync.lastError)
    }

    func testACredentialChangeHoldsOffAnIdleLockButNotForever() throws {
        let lock = AutoLock(defaults: MemoryPreferences())
        var locks = 0
        lock.onLock = { locks += 1 }
        lock.holdsIdleLock = { true }
        lock.minutes = 5
        lock.markActive()

        lock.tick(at: Date().addingTimeInterval(6 * 60))
        XCTAssertEqual(locks, 0, "the pending object survives an idle lock")
        lock.tick(at: Date().addingTimeInterval(5 * 60 + AutoLock.maxHold + 60))
        XCTAssertEqual(locks, 1, "what is on screen may be a secret")

        lock.machineWentAway()
        XCTAssertEqual(locks, 2, "sleep and the screen lock are never held off")
    }

    func testTheLockHoldFollowsTheFlowOnScreen() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        XCTAssertEqual(app.autoLock.holdsIdleLock?(), false)
        let flow = RegisterFlow(app: app)
        flow.email = "someone@example.com"
        flow.newPassword = "correct horse battery staple 42"
        flow.confirmPassword = flow.newPassword
        flow.security = .password
        app.credentialFlow = .register(flow)
        XCTAssertEqual(app.autoLock.holdsIdleLock?(), false, "nothing to lose on the form")
        await flow.prepare()
        XCTAssertEqual(app.autoLock.holdsIdleLock?(), true)
    }

    /// The core empties pending objects on lock. Coming back must say so, not fail silently.
    func testLockingDuringASaveStepStartsOverAndSaysSo() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        let flow = RegisterFlow(app: app)
        flow.email = "someone@example.com"
        flow.newPassword = "correct horse battery staple 42"
        flow.confirmPassword = flow.newPassword
        flow.security = .password
        app.credentialFlow = .register(flow)
        await flow.prepare()
        XCTAssertEqual(flow.step, .commit(.saveCredentials))

        app.lock()
        XCTAssertEqual(flow.step, .details)
        XCTAssertNil(flow.issued, "what was shown can never work now")
        XCTAssertFalse(flow.savedConfirmed)
        XCTAssertEqual(flow.error, LockOutcome.startOverMessage)
        XCTAssertFalse(CredentialFlow.register(flow).holdsPendingChange)
    }

    /// Settings is another window, so it can ask for a flow over one that is still open.
    func testAFlowHoldingAChangeIsNotReplaced() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        let flow = RegisterFlow(app: app)
        flow.email = "someone@example.com"
        flow.newPassword = "correct horse battery staple 42"
        flow.confirmPassword = flow.newPassword
        flow.security = .password
        app.present(.register(flow))
        app.present(.signIn)
        XCTAssertEqual(app.credentialFlow?.id, "signIn", "nothing to lose on the form")

        app.present(.register(flow))
        await flow.prepare()
        app.present(.signIn)
        XCTAssertEqual(app.credentialFlow?.id, "register")
    }

    func testALockSortsEveryStep() {
        XCTAssertEqual(LockOutcome(nil), .untouched)
        XCTAssertEqual(LockOutcome(.checkBySigningIn), .untouched)
        XCTAssertEqual(LockOutcome(.saveCredentials), .startOver)
        XCTAssertEqual(LockOutcome(.retryCommit), .signInToCheck)
        XCTAssertEqual(LockOutcome(.waitAndRetry(retryAfter: 5)), .signInToCheck)
    }

    func testARefusalAfterAnUnknownOutcomeProvesNothing() {
        var tracker = CommitTracker()
        XCTAssertEqual(tracker.judge(CoreError.CredentialChangeUnknown(mayRetry: true)), .retry)
        XCTAssertEqual(
            tracker.judge(CoreError.InvalidInput(reason: "this has already been used")),
            .signInToCheck
        )
    }

    func testALockMidCommitEndsRetrying() {
        var tracker = CommitTracker()
        tracker.noteLock()
        XCTAssertEqual(
            tracker.judge(CoreError.CredentialChangeUnknown(mayRetry: true)), .signInToCheck,
            "the object it would send again has been emptied"
        )
    }

    func testAutoLockFollowsTheSettings() throws {
        let lock = AutoLock(defaults: MemoryPreferences())
        var locks = 0
        lock.onLock = { locks += 1 }

        lock.minutes = 5
        lock.markActive()
        lock.tick(at: Date().addingTimeInterval(4 * 60))
        XCTAssertEqual(locks, 0)
        lock.tick(at: Date().addingTimeInterval(6 * 60))
        XCTAssertEqual(locks, 1)

        lock.minutes = 0
        lock.tick(at: Date().addingTimeInterval(24 * 60 * 60))
        XCTAssertEqual(locks, 1, "Never means never")

        lock.machineWentAway()
        XCTAssertEqual(locks, 2)
        lock.lockOnSleep = false
        lock.machineWentAway()
        XCTAssertEqual(locks, 2)
    }

    func testAutoLockReachesTheVault() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        app.autoLock.lockOnSleep = true
        app.autoLock.machineWentAway()
        XCTAssertEqual(app.phase, .locked)
    }

    func testDismissingTouchIDIsNotAnError() async throws {
        let secrets = DismissedSecretStore()
        let app = try makeTestApp(secrets: secrets)
        try await app.createLocalVault()
        app.lock()
        secrets.dismissReads()
        await app.unlock()
        XCTAssertEqual(app.phase, .locked)
        XCTAssertNil(app.unlockError)
        XCTAssertFalse(app.keyIsMissing)
    }

    func testAnAccountSecurityModeHasToBeChosen() throws {
        let app = try makeTestApp()
        let strong = "correct horse battery staple 42"

        let register = RegisterFlow(app: app)
        register.email = "someone@example.com"
        register.newPassword = strong
        register.confirmPassword = strong
        XCTAssertFalse(register.canSubmit)
        register.security = .passwordAndSecretKey
        XCTAssertTrue(register.canSubmit)

        let change = ChangePasswordFlow(app: app)
        change.currentPassword = "old"
        change.newPassword = strong
        change.confirmPassword = strong
        XCTAssertFalse(change.canSubmit, "with nothing known, the user has to say")
        change.security = .password
        XCTAssertTrue(change.canSubmit)

        let recovery = RecoveryFlow(app: app)
        recovery.newPassword = strong
        recovery.confirmPassword = strong
        XCTAssertFalse(recovery.canChoosePassword)
        recovery.security = .password
        XCTAssertTrue(recovery.canChoosePassword)
    }

    func testWalkingAwayFromARegistrationLeavesNoVaultInTheWay() async throws {
        let app = try makeTestApp()
        let flow = RegisterFlow(app: app)
        flow.email = "someone@example.com"
        flow.newPassword = "correct horse battery staple 42"
        flow.confirmPassword = flow.newPassword
        flow.security = .password
        await flow.prepare()
        XCTAssertEqual(flow.step, .commit(.saveCredentials), "preparing needs no server")
        XCTAssertEqual(try app.core?.status().hasVault, false, "dropping the object is enough")
        XCTAssertEqual(app.phase, .welcome)
    }

    func testWalkingAwayKeepsAVaultThatWasAlreadyThere() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        var host = HostRecord.draft()
        host.label = "keep me"
        host.address = "192.0.2.1"
        try app.vault.save(host)

        let flow = RegisterFlow(app: app)
        flow.email = "someone@example.com"
        flow.newPassword = "correct horse battery staple 42"
        flow.confirmPassword = flow.newPassword
        flow.security = .password
        await flow.prepare()
        XCTAssertEqual(app.vault.hosts.first?.label, "keep me")
        XCTAssertEqual(app.phase, .unlocked)
    }

    func testRemovingTheVaultEndsWhatRanOnIt() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        var ended = false
        app.onVaultRemoved = { ended = true }
        try await app.removeVaultFromDevice()
        XCTAssertTrue(ended)
        XCTAssertEqual(app.phase, .welcome)
    }

    func testTheSeedFillsAVaultWithNothingTyped() async throws {
        let directory = testFolder("netkitty-seed-")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }

        let keyHolder = try makeTestApp()
        try await keyHolder.createLocalVault()
        try keyHolder.vault.generateKey(label: "fixture")
        let key = directory.appendingPathComponent("key")
        try XCTUnwrap(keyHolder.vault.sshKeys.first?.privateOpenssh)
            .write(to: key, atomically: true, encoding: .utf8)

        let seed = directory.appendingPathComponent("seed.json")
        let fields: [String: Any] = [
            "keyLabel": "Test key", "privateKeyPath": key.path, "identityLabel": "Me",
            "username": "tester", "hostLabel": "Private sshd", "address": "127.0.0.1",
            "port": 2222, "firstCommand": "echo hello\r",
        ]
        try JSONSerialization.data(withJSONObject: fields).write(to: seed)

        let app = try makeTestApp()
        try await DebugSeed.load(path: seed.path).apply(to: app)
        XCTAssertEqual(app.phase, .unlocked)
        let host = try XCTUnwrap(app.vault.hosts.first)
        XCTAssertEqual(host.label, "Private sshd")
        XCTAssertEqual(host.port, 2222)
        let identity = try XCTUnwrap(app.vault.resolvedIdentity(for: host))
        XCTAssertEqual(identity.username, "tester")
        XCTAssertEqual(app.vault.sshKey(identity.sshKeyId)?.label, "Test key")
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
