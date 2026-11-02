import XCTest

@testable import NetKittyLogic

/// The rules for what happens when a credential change can't be confirmed, against a real
/// server, with a proxy that loses or refuses exactly one request. What the user saved is
/// the point of each test: it must still work at the end.
@MainActor
final class CredentialRulesTests: XCTestCase {
    private let register = "/v1/auth/register"
    private let changePassword = "/v1/auth/change-password"
    private let recoverComplete = "/v1/auth/recover/complete"
    private let verifyEmail = "/v1/auth/verify-email"
    private let vaults = "/v1/vaults"
    private let newPassword = "a different long passphrase 77"

    private func proxy() throws -> FaultyProxy {
        let url = try XCTUnwrap(URLComponents(string: try TestEnvironment.serverUrl()))
        return try FaultyProxy(upstreamPort: UInt16(try XCTUnwrap(url.port)))
    }

    private func preparedRegistration(
        on device: AppModel, security: AccountSecurity = .password
    ) async throws -> RegisterFlow {
        let flow = RegisterFlow(app: device)
        flow.email = uniqueEmail()
        flow.newPassword = strongPassword
        flow.confirmPassword = strongPassword
        flow.security = security
        await flow.prepare()
        XCTAssertEqual(flow.step, .commit(.saveCredentials))
        flow.savedConfirmed = true
        return flow
    }

    private func preparedPasswordChange(on device: AppModel) async throws -> ChangePasswordFlow {
        let flow = ChangePasswordFlow(app: device)
        flow.currentPassword = strongPassword
        flow.newPassword = newPassword
        flow.confirmPassword = newPassword
        flow.security = .passwordAndSecretKey
        await flow.prepare()
        XCTAssertEqual(flow.step, .commit(.saveCredentials))
        flow.savedConfirmed = true
        return flow
    }

    private func recovery(of email: String, code: String, on device: AppModel) async throws -> RecoveryFlow {
        let flow = RecoveryFlow(app: device)
        flow.email = email
        flow.recoveryCode = code
        await flow.begin()
        XCTAssertEqual(flow.step, .newPassword)
        flow.newPassword = newPassword
        flow.confirmPassword = newPassword
        flow.security = .password
        await flow.prepare()
        XCTAssertEqual(flow.step, .commit(.saveCredentials))
        flow.savedConfirmed = true
        return flow
    }

    // MARK: Rule 2: an answer means nothing changed, so start over

    func testARefusedRegistrationStartsOver() async throws {
        let proxy = try proxy()
        let device = try await makeDevice(server: proxy.url)
        let flow = try await preparedRegistration(on: device)
        proxy.arm(.refuse(status: 400, code: "invalid_request"), on: register)
        await flow.commit()
        XCTAssertEqual(flow.step, .details)
        XCTAssertNil(flow.issued, "what was shown is no use now")
        XCTAssertFalse(flow.savedConfirmed)
        XCTAssertTrue(flow.error?.contains("Nothing changed") == true, flow.error ?? "")
    }

    func testARefusedPasswordChangeLeavesTheOldPassword() async throws {
        let proxy = try proxy()
        let device = try await makeDevice(server: proxy.url)
        let email = uniqueEmail()
        try await device.register(email: email, password: strongPassword, security: .password)
        let flow = try await preparedPasswordChange(on: device)
        proxy.arm(.refuse(status: 400, code: "invalid_request"), on: changePassword)
        await flow.commit()
        XCTAssertEqual(flow.step, .details)
        XCTAssertTrue(flow.error?.contains("has not changed") == true, flow.error ?? "")

        let other = try await makeDevice(server: proxy.url)
        try await other.signIn(email: email, password: strongPassword, secretKey: nil)
    }

    // MARK: Rule 3: unknown, or rate limited: the same object again

    func testARegistrationThatNeverArrivedIsFinishedByTheSameObject() async throws {
        let proxy = try proxy()
        let device = try await makeDevice(server: proxy.url)
        let flow = try await preparedRegistration(on: device)
        let shown = flow.issued?.recoveryCode
        proxy.arm(.loseTheRequest, on: register)

        await flow.commit()
        XCTAssertEqual(flow.step, .commit(.retryCommit))
        XCTAssertTrue(CredentialFlow.register(flow).holdsPendingChange, "quitting still warns")
        XCTAssertEqual(flow.issued?.recoveryCode, shown, "nothing was made again")

        await flow.commit()
        XCTAssertEqual(flow.step, .finished)
        XCTAssertEqual(device.phase, .unlocked)
        let other = try await makeDevice(server: proxy.url)
        try await other.signIn(email: flow.email, password: strongPassword, secretKey: nil)
    }

    /// It landed, and the answer never came back. The repeat is refused, which proves nothing,
    /// and signing in with what the user saved is what settles it.
    func testARegistrationThatLandedIsSettledBySigningIn() async throws {
        let proxy = try proxy()
        let device = try await makeDevice(server: proxy.url)
        let flow = try await preparedRegistration(on: device)
        proxy.arm(.loseTheAnswer, on: register)

        await flow.commit()
        XCTAssertEqual(flow.step, .commit(.retryCommit))
        await flow.commit()
        XCTAssertEqual(flow.step, .commit(.checkBySigningIn))

        try await device.signIn(email: flow.email, password: strongPassword, secretKey: nil)
        XCTAssertEqual(device.phase, .unlocked)
    }

    func testARateLimitedRegistrationWaitsAndGoesAgain() async throws {
        let proxy = try proxy()
        let device = try await makeDevice(server: proxy.url)
        let flow = try await preparedRegistration(on: device)
        proxy.arm(.rateLimit(retryAfter: 7), on: register)

        await flow.commit()
        XCTAssertEqual(flow.step, .commit(.waitAndRetry(retryAfter: 7)))
        XCTAssertNil(flow.error, "a rate limit is not a failure")
        XCTAssertNotNil(flow.issued, "the same credentials stay on screen")

        await flow.commit()
        XCTAssertEqual(flow.step, .finished)
    }

    func testAPasswordChangeThatNeverArrivedIsFinishedByTheSavedKey() async throws {
        let proxy = try proxy()
        let device = try await makeDevice(server: proxy.url)
        let email = uniqueEmail()
        try await device.register(email: email, password: strongPassword, security: .password)
        let flow = try await preparedPasswordChange(on: device)
        let key = try XCTUnwrap(flow.issued?.secretKey)
        proxy.arm(.loseTheRequest, on: changePassword)

        await flow.commit()
        XCTAssertEqual(flow.step, .commit(.retryCommit))
        XCTAssertEqual(flow.issued?.secretKey, key)
        await flow.commit()
        XCTAssertEqual(flow.step, .finished)

        let other = try await makeDevice(server: proxy.url)
        try await other.signIn(email: email, password: newPassword, secretKey: key)
    }

    func testARecoveryThatNeverArrivedIsFinishedByTheSameObject() async throws {
        let proxy = try proxy()
        let original = try await makeDevice(server: proxy.url)
        let email = uniqueEmail()
        let issued = try await original.register(email: email, password: strongPassword, security: .password)
        let device = try await makeDevice(server: proxy.url)
        let flow = try await recovery(of: email, code: try XCTUnwrap(issued.recoveryCode), on: device)
        let shown = flow.issued?.recoveryCode
        proxy.arm(.loseTheRequest, on: recoverComplete)

        await flow.commit()
        XCTAssertEqual(flow.step, .commit(.retryCommit))
        XCTAssertEqual(flow.issued?.recoveryCode, shown)
        await flow.commit()
        XCTAssertEqual(flow.step, .finished)
        XCTAssertEqual(device.phase, .unlocked)
    }

    func testARecoveryThatLandedIsSettledBySigningIn() async throws {
        let proxy = try proxy()
        let original = try await makeDevice(server: proxy.url)
        let email = uniqueEmail()
        let issued = try await original.register(email: email, password: strongPassword, security: .password)
        let device = try await makeDevice(server: proxy.url)
        let flow = try await recovery(of: email, code: try XCTUnwrap(issued.recoveryCode), on: device)
        proxy.arm(.loseTheAnswer, on: recoverComplete)

        await flow.commit()
        XCTAssertEqual(flow.step, .commit(.retryCommit))
        await flow.commit()
        XCTAssertEqual(flow.step, .commit(.checkBySigningIn))

        try await device.signIn(email: email, password: newPassword, secretKey: nil)
        XCTAssertEqual(device.phase, .unlocked)
    }

    // MARK: Rule 4: unknown, and no retry: sign in with what was saved

    func testAPasswordChangeThatLandedIsSettledBySigningIn() async throws {
        let proxy = try proxy()
        let device = try await makeDevice(server: proxy.url)
        let email = uniqueEmail()
        try await device.register(email: email, password: strongPassword, security: .password)
        let flow = try await preparedPasswordChange(on: device)
        let key = try XCTUnwrap(flow.issued?.secretKey)
        proxy.arm(.loseTheAnswer, on: changePassword)
        await flow.commit()
        XCTAssertEqual(flow.step, .commit(.retryCommit))

        await flow.commit()
        XCTAssertEqual(flow.step, .commit(.checkBySigningIn))

        let other = try await makeDevice(server: proxy.url)
        try await other.signIn(email: email, password: newPassword, secretKey: key)
    }

    func testStoppingLeavesOnlySigningIn() async throws {
        let proxy = try proxy()
        let device = try await makeDevice(server: proxy.url)
        let flow = try await preparedRegistration(on: device)
        proxy.arm(.loseTheAnswer, on: register)
        await flow.commit()
        XCTAssertEqual(flow.step, .commit(.retryCommit))

        flow.stopTrying()
        XCTAssertEqual(flow.step, .commit(.checkBySigningIn))
        await flow.commit()
        XCTAssertEqual(flow.step, .commit(.checkBySigningIn), "the object is gone")

        try await device.signIn(email: flow.email, password: strongPassword, secretKey: nil)
        XCTAssertEqual(device.phase, .unlocked)
    }

    // MARK: A lock empties the pending object

    func testALockAfterAnUnknownOutcomeLeavesSigningIn() async throws {
        let proxy = try proxy()
        let device = try await makeDevice(server: proxy.url)
        let email = uniqueEmail()
        try await device.register(email: email, password: strongPassword, security: .password)
        let flow = try await preparedPasswordChange(on: device)
        let key = try XCTUnwrap(flow.issued?.secretKey)
        device.credentialFlow = .changePassword(flow)
        proxy.arm(.loseTheAnswer, on: changePassword)
        await flow.commit()
        XCTAssertEqual(flow.step, .commit(.retryCommit))

        device.lock()
        XCTAssertEqual(flow.step, .commit(.checkBySigningIn), "it can't be sent again")
        XCTAssertEqual(flow.error, LockOutcome.signInMessage)
        await flow.commit()
        XCTAssertEqual(flow.step, .commit(.checkBySigningIn), "and trying does nothing silently")

        await device.unlock()
        let other = try await makeDevice(server: proxy.url)
        try await other.signIn(email: email, password: newPassword, secretKey: key)
    }

    func testAPendingChangeIsGoneAfterALock() async throws {
        let server = try TestEnvironment.serverUrl()
        let device = try await makeDevice(server: server)
        let email = uniqueEmail()
        try await device.register(email: email, password: strongPassword, security: .password)
        let flow = try await preparedPasswordChange(on: device)
        device.credentialFlow = .changePassword(flow)

        device.lock()
        XCTAssertEqual(flow.step, .details)
        XCTAssertEqual(flow.error, LockOutcome.startOverMessage)
        await device.unlock()

        let other = try await makeDevice(server: server)
        try await other.signIn(email: email, password: strongPassword, secretKey: nil)
    }

    func testARecoveryIsNotHeldThroughALock() async throws {
        let server = try TestEnvironment.serverUrl()
        let device = try await makeDevice(server: server)
        let email = uniqueEmail()
        let issued = try await device.register(email: email, password: strongPassword, security: .password)
        let flow = RecoveryFlow(app: device)
        device.credentialFlow = .recover(flow)
        flow.email = email
        flow.recoveryCode = try XCTUnwrap(issued.recoveryCode)
        await flow.begin()
        XCTAssertEqual(flow.step, .newPassword)
        XCTAssertEqual(device.autoLock.holdsIdleLock?(), true, "an idle lock waits for this")

        device.lock()
        XCTAssertEqual(flow.step, .code)
        XCTAssertTrue(flow.error?.contains("start again") == true, flow.error ?? "")
    }

    // MARK: Email verification

    /// This server has verification off, so the proxy gives the answer one with it on would.
    func testVerificationCanResendAndCanMoveToAnotherAddress() async throws {
        let proxy = try proxy()
        let device = try await makeDevice(server: proxy.url)
        let flow = try await preparedRegistration(on: device)
        proxy.arm(.accepted, on: register)
        await flow.commit()
        XCTAssertEqual(flow.step, .verifyEmail)

        await flow.resendVerification()
        XCTAssertNil(flow.error)
        XCTAssertNotNil(flow.resendNotice)
        XCTAssertFalse(
            flow.resendNotice?.contains("sent") == true, "the server doesn't say that it did"
        )

        proxy.arm(.rateLimit(retryAfter: 30), on: "/v1/auth/resend-verification")
        await flow.resendVerification()
        XCTAssertTrue(RateLimit.isMessage(flow.error ?? ""), flow.error ?? "")

        flow.email = uniqueEmail()
        await flow.useDifferentAddress()
        XCTAssertEqual(flow.step, .details)
        await flow.prepare()
        flow.savedConfirmed = true
        await flow.commit()
        XCTAssertEqual(flow.step, .finished)
        XCTAssertEqual(device.phase, .unlocked)
    }

    /// Nothing is stored for an address nobody confirmed, so the key comes from the user, and
    /// the vault from the first sync.
    func testASecretKeyAccountAsksForTheKeyAfterVerifying() async throws {
        let proxy = try proxy()
        let device = try await makeDevice(server: proxy.url)
        let flow = try await preparedRegistration(on: device, security: .passwordAndSecretKey)
        let key = try XCTUnwrap(flow.issued?.secretKey)
        proxy.arm(.accepted, on: register)
        await flow.commit()
        XCTAssertEqual(flow.step, .verifyEmail)
        XCTAssertEqual(device.phase, .welcome)
        XCTAssertEqual(device.status?.hasVault, false)
        XCTAssertEqual(device.status?.signedIn, false)
        XCTAssertNil(device.status?.email)

        proxy.arm(.accepted, on: verifyEmail)
        flow.verificationToken = "token"
        await flow.verify()
        XCTAssertEqual(flow.step, .enterSecretKey)
        XCTAssertNil(flow.error)

        flow.secretKey = "NK1-WRONG"
        XCTAssertFalse(flow.canFinishWithSecretKey)
        flow.secretKey = key
        XCTAssertTrue(flow.canFinishWithSecretKey)
        await flow.finishWithSecretKey()
        XCTAssertNil(flow.error)
        XCTAssertEqual(flow.step, .finished)
        XCTAssertEqual(flow.newPassword, "")
        XCTAssertEqual(flow.secretKey, "")
        XCTAssertEqual(device.phase, .unlocked)
        XCTAssertEqual(device.status?.hasVault, true, "the first sync made one")
        XCTAssertFalse(device.awaitingFirstVault)
    }

    func testAPasswordAccountSignsInRightAfterVerifying() async throws {
        let proxy = try proxy()
        let device = try await makeDevice(server: proxy.url)
        let flow = try await preparedRegistration(on: device)
        proxy.arm(.accepted, on: register)
        await flow.commit()

        proxy.arm(.accepted, on: verifyEmail)
        flow.verificationToken = "token"
        proxy.arm(.loseTheRequest, on: "/v1/auth/prelogin")
        await flow.verify()
        XCTAssertNotNil(flow.error)
        XCTAssertEqual(flow.step, .verifyEmail)

        // The token went through, and the sign-in after it did not. No second token exists.
        proxy.arm(.refuse(status: 400, code: "invalid_token"), on: verifyEmail)
        await flow.verify()
        XCTAssertNil(flow.error)
        XCTAssertEqual(flow.step, .finished)
        XCTAssertEqual(device.phase, .unlocked)
    }

    func testLeavingVerificationOnAFreshDeviceGoesBackToWelcome() async throws {
        let proxy = try proxy()
        let device = try await makeDevice(server: proxy.url)
        let flow = try await preparedRegistration(on: device)
        proxy.arm(.accepted, on: register)
        await flow.commit()
        await flow.leaveVerification()
        XCTAssertEqual(device.phase, .welcome)
        XCTAssertFalse(device.sync.sessionEnded)

        try await device.signIn(email: flow.email, password: strongPassword, secretKey: nil)
        XCTAssertEqual(device.phase, .unlocked)
        XCTAssertEqual(device.status?.hasVault, true)
    }

    /// A vault that was here joins the account at once, so a different address has to leave
    /// it behind. On a fresh device there is nothing to leave, and detaching would be refused.
    func testADifferentAddressKeepsAVaultThatWasAlreadyHere() async throws {
        let proxy = try proxy()
        let device = try await makeDevice(server: proxy.url)
        try await device.createLocalVault()
        var host = HostRecord.draft()
        host.label = "kept"
        host.address = "192.0.2.1"
        try device.vault.save(host)

        let flow = try await preparedRegistration(on: device)
        proxy.arm(.accepted, on: register)
        await flow.commit()
        XCTAssertEqual(flow.step, .verifyEmail)
        XCTAssertEqual(device.status?.signedIn, true)

        await flow.useDifferentAddress()
        XCTAssertNil(flow.error)
        XCTAssertEqual(flow.step, .details)
        XCTAssertEqual(device.status?.signedIn, false)
        XCTAssertEqual(device.vault.hosts.first?.label, "kept")
    }

    // MARK: A vault that hasn't arrived

    private func accountWithNoVault(through proxy: FaultyProxy) async throws -> String {
        let email = uniqueEmail()
        let device = try await makeDevice(server: proxy.url)
        let flow = RegisterFlow(app: device)
        flow.email = email
        flow.newPassword = strongPassword
        flow.confirmPassword = strongPassword
        flow.security = .password
        await flow.prepare()
        flow.savedConfirmed = true
        proxy.arm(.accepted, on: register)
        await flow.commit()
        return email
    }

    func testAFirstSyncThatFailsLeavesAScreenThatDoesNotNeedAVault() async throws {
        let proxy = try proxy()
        let email = try await accountWithNoVault(through: proxy)
        let device = try await makeDevice(server: proxy.url)
        proxy.arm(.refuse(status: 503, code: "unavailable"), on: vaults, count: 1000)
        try await device.signIn(email: email, password: strongPassword, secretKey: nil)
        XCTAssertEqual(device.phase, .unlocked)
        XCTAssertTrue(device.awaitingFirstVault)
        XCTAssertNotNil(device.sync.lastError)

        device.lock()
        XCTAssertEqual(device.phase, .locked, "the account is here, so this isn't a first run")
        await device.unlock()
        XCTAssertTrue(device.awaitingFirstVault)

        proxy.disarm()
        await device.syncNow()
        XCTAssertFalse(device.awaitingFirstVault)
        XCTAssertEqual(device.status?.hasVault, true)
    }

    // MARK: An undecided change blocks a new one of its kind

    func testANewRegistrationWaitsForAnUndecidedOne() async throws {
        let proxy = try proxy()
        let device = try await makeDevice(server: proxy.url)
        let undecided = try await preparedRegistration(on: device)
        proxy.arm(.loseTheAnswer, on: register)
        await undecided.commit()
        XCTAssertEqual(undecided.step, .commit(.retryCommit))

        let second = RegisterFlow(app: device)
        second.email = uniqueEmail()
        second.newPassword = strongPassword
        second.confirmPassword = strongPassword
        second.security = .password
        await second.prepare()
        XCTAssertEqual(second.error, UndecidedChange.message)
        XCTAssertEqual(second.step, .details)

        undecided.stopTrying()
        await second.prepare()
        XCTAssertNil(second.error)
        XCTAssertEqual(second.step, .commit(.saveCredentials))
    }

    func testANewPasswordChangeWaitsForAnUndecidedOne() async throws {
        let proxy = try proxy()
        let device = try await makeDevice(server: proxy.url)
        try await device.register(email: uniqueEmail(), password: strongPassword, security: .password)
        let undecided = try await preparedPasswordChange(on: device)
        device.credentialFlow = .changePassword(undecided)
        proxy.arm(.loseTheAnswer, on: changePassword)
        await undecided.commit()
        XCTAssertEqual(undecided.step, .commit(.retryCommit))

        let second = ChangePasswordFlow(app: device)
        second.currentPassword = strongPassword
        second.newPassword = newPassword
        second.confirmPassword = newPassword
        second.security = .password
        await second.prepare()
        XCTAssertEqual(second.error, UndecidedChange.message)

        device.lock()
        XCTAssertEqual(undecided.step, .commit(.checkBySigningIn), "a lock ends it")
    }

    func testANewRecoveryWaitsForAnUndecidedOne() async throws {
        let proxy = try proxy()
        let original = try await makeDevice(server: proxy.url)
        let email = uniqueEmail()
        let issued = try await original.register(email: email, password: strongPassword, security: .password)
        let code = try XCTUnwrap(issued.recoveryCode)
        let device = try await makeDevice(server: proxy.url)
        let undecided = try await recovery(of: email, code: code, on: device)
        proxy.arm(.loseTheAnswer, on: recoverComplete)
        await undecided.commit()
        XCTAssertEqual(undecided.step, .commit(.retryCommit))

        let second = RecoveryFlow(app: device)
        second.email = email
        second.recoveryCode = code
        await second.begin()
        XCTAssertEqual(second.error, UndecidedChange.message)
        XCTAssertEqual(second.step, .code)
    }

    // MARK: Rule 5: a local store failure is not a failure of the change

    func testAStoreFailureAfterTheCommitIsANoticeNotAFailure() async throws {
        let server = try TestEnvironment.serverUrl()
        let secrets = NoSecretKeyStore()
        let device = try await makeDevice(server: server, secrets: secrets)
        let flow = try await preparedRegistration(on: device, security: .passwordAndSecretKey)
        let key = try XCTUnwrap(flow.issued?.secretKey)

        await flow.commit()
        XCTAssertEqual(flow.step, .finished)
        XCTAssertTrue(flow.notice?.contains("in force") == true, flow.notice ?? "no notice")
        XCTAssertEqual(device.phase, .unlocked)

        let other = try await makeDevice(server: server)
        try await other.signIn(email: flow.email, password: strongPassword, secretKey: key)
    }

    // MARK: Rate limits elsewhere

    func testARateLimitedSyncIsAWaitAndComesBackByItself() async throws {
        let proxy = try proxy()
        let device = try await makeDevice(server: proxy.url)
        try await device.register(email: uniqueEmail(), password: strongPassword, security: .password)
        // The proxy turns the event socket away, so live sync settles on polling and goes
        // quiet for a minute. Anything it had in flight would take the fault instead.
        await eventually("live sync to go quiet") { device.sync.liveState == .polling }
        try await Task.sleep(for: .milliseconds(300))
        try device.vault.save(hostRecord("waiting"))

        proxy.arm(.rateLimit(retryAfter: 1), on: "/v1/")
        await device.syncNow()
        XCTAssertFalse(proxy.isArmed, "the sync has to have met the limit")
        XCTAssertTrue(device.sync.isPostponed)
        XCTAssertEqual(device.sync.lastSummary?.retryAfterSecs, 1)
        XCTAssertNil(device.sync.lastError, "a rate limit never reads as a failure")

        try await Task.sleep(for: .seconds(1))
        await device.syncNow()
        XCTAssertFalse(device.sync.isPostponed)
        XCTAssertEqual(device.status?.pendingItems, 0)
    }

    private func hostRecord(_ label: String) -> HostRecord {
        var record = HostRecord.draft()
        record.label = label
        record.address = "\(label).example.com"
        return record
    }
}

/// A store that can't keep secret keys, as a Keychain refusing the write would be.
private final class NoSecretKeyStore: SecretStore, @unchecked Sendable {
    private let inner = MemorySecretStore()

    func get(key: String) throws -> Data? { try inner.get(key: key) }
    func delete(key: String) throws { try inner.delete(key: key) }

    func set(key: String, value: Data) throws {
        if key.hasPrefix("secret_key.") {
            throw CoreError.SecretStore(reason: "refused for this test")
        }
        try inner.set(key: key, value: value)
    }
}

/// Stands between a device and the real server, and spoils a request a test picks. It speaks
/// just enough HTTP for that: one request per connection, and everything else passes through.
final class FaultyProxy: @unchecked Sendable {
    enum Fault {
        /// The server does the work, and the device never hears about it.
        case loseTheAnswer
        /// The connection drops before the server sees anything.
        case loseTheRequest
        /// The server does the work, and the device gets the 202 of one with verification on.
        case accepted
        case rateLimit(retryAfter: Int)
        case refuse(status: Int, code: String)
    }

    private struct Armed {
        let path: String
        let fault: Fault
        var count: Int
    }

    let port: UInt16
    private let upstreamPort: UInt16
    private let listener: Int32
    private let lock = NSLock()
    private var armed: [Armed] = []

    var url: String { "http://127.0.0.1:\(port)" }

    init(upstreamPort: UInt16) throws {
        self.upstreamPort = upstreamPort
        let listening = socket(AF_INET, SOCK_STREAM, 0)
        var address = loopback(port: 0)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listening, $0, length) }
        }
        listen(listening, 64)
        _ = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(listening, $0, &length)
            }
        }
        listener = listening
        port = UInt16(bigEndian: address.sin_port)
        Thread.detachNewThread { [self] in
            while true {
                let client = accept(listening, nil, nil)
                if client < 0 { return }
                Thread.detachNewThread { [self] in serve(client) }
            }
        }
    }

    deinit {
        close(listener)
    }

    /// Spoils the next `count` requests whose path starts with `path`.
    func arm(_ fault: Fault, on path: String, count: Int = 1) {
        lock.withLock { armed.append(Armed(path: path, fault: fault, count: count)) }
    }

    var isArmed: Bool { lock.withLock { !armed.isEmpty } }

    func disarm() {
        lock.withLock { armed.removeAll() }
    }

    private func take(for path: String) -> Fault? {
        lock.withLock {
            guard let index = armed.firstIndex(where: { path.hasPrefix($0.path) }) else {
                return nil
            }
            let fault = armed[index].fault
            armed[index].count -= 1
            if armed[index].count == 0 { armed.remove(at: index) }
            return fault
        }
    }

    private func serve(_ client: Int32) {
        defer { close(client) }
        guard let request = readRequest(client) else { return }
        let path = request.head.split(separator: " ").dropFirst().first.map(String.init) ?? ""
        // Live sync falls back to polling, which is fine for what these tests look at.
        if path.hasPrefix("/v1/events") { return }
        switch take(for: path) {
        case .rateLimit(let retryAfter):
            respond(client, 429, code: "rate_limited", extra: "Retry-After: \(retryAfter)\r\n")
        case .refuse(let status, let code):
            respond(client, status, code: code, extra: "")
        case .loseTheAnswer:
            _ = forward(request)
        case .loseTheRequest:
            break
        case .accepted:
            _ = forward(request)
            sendAll(
                client,
                Array("HTTP/1.1 202 Accepted\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
            )
        case nil:
            if let answer = forward(request) {
                sendAll(client, answer)
            }
        }
    }

    private func respond(_ client: Int32, _ status: Int, code: String, extra: String) {
        let body = #"{"error":{"code":"\#(code)","message":"from the test proxy"}}"#
        let response = "HTTP/1.1 \(status) Test\r\nContent-Type: application/json\r\n\(extra)"
            + "Content-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        sendAll(client, Array(response.utf8))
    }

    /// Sends the request on, and reads to the end of the answer.
    private func forward(_ request: (head: String, body: [UInt8])) -> [UInt8]? {
        let server = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(server) }
        var address = loopback(port: upstreamPort)
        let length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(server, $0, length) }
        }
        guard connected == 0 else { return nil }
        var lines = request.head.components(separatedBy: "\r\n").filter {
            !$0.lowercased().hasPrefix("connection:")
        }
        lines.insert("Connection: close", at: 1)
        sendAll(server, Array((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8) + request.body)
        var answer: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            let count = read(server, &buffer, buffer.count)
            if count <= 0 { break }
            answer.append(contentsOf: buffer[0..<count])
        }
        return answer
    }

    private func readRequest(_ client: Int32) -> (head: String, body: [UInt8])? {
        var bytes: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        let marker: [UInt8] = [13, 10, 13, 10]
        while true {
            if let end = bytes.firstRange(of: marker) {
                let head = String(decoding: bytes[..<end.lowerBound], as: UTF8.self)
                var body = Array(bytes[end.upperBound...])
                let wanted = contentLength(head)
                while body.count < wanted {
                    let count = read(client, &buffer, buffer.count)
                    if count <= 0 { return nil }
                    body.append(contentsOf: buffer[0..<count])
                }
                return (head, body)
            }
            let count = read(client, &buffer, buffer.count)
            if count <= 0 { return nil }
            bytes.append(contentsOf: buffer[0..<count])
        }
    }

    private func contentLength(_ head: String) -> Int {
        for line in head.components(separatedBy: "\r\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2, parts[0].lowercased() == "content-length" {
                return Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0
            }
        }
        return 0
    }

    private func sendAll(_ socket: Int32, _ bytes: [UInt8]) {
        var sent = 0
        while sent < bytes.count {
            let count = bytes[sent...].withUnsafeBytes { write(socket, $0.baseAddress, $0.count) }
            if count <= 0 { return }
            sent += count
        }
    }
}
