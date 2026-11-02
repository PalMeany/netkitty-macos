import XCTest

@testable import NetKittyLogic

/// Accounts and sync, through the real FFI against a real netkitty-server.
@MainActor
final class SyncIntegrationTests: XCTestCase {
    private func host(_ label: String) -> HostRecord {
        var record = HostRecord.draft()
        record.label = label
        record.address = "\(label).example.com"
        return record
    }

    func testValidatesARealServer() async throws {
        let info = try await validateServer(url: try TestEnvironment.serverUrl(), allowInsecure: false)
        XCTAssertEqual(info.registration, "open")
        XCTAssertFalse(info.emailVerification)
    }

    func testRegisterInPasswordModeThenASecondDevicePulls() async throws {
        let server = try TestEnvironment.serverUrl()
        let first = try await makeDevice(server: server)
        let email = uniqueEmail()

        let issued = try await first.register(
            email: email, password: strongPassword, security: .password
        )
        XCTAssertEqual(first.phase, .unlocked)
        XCTAssertTrue(isValidRecoveryCode(text: try XCTUnwrap(issued.recoveryCode)))
        XCTAssertNil(issued.secretKey)
        XCTAssertNil(first.sync.lastError)

        let hostId = try first.vault.save(host("web"))
        await first.syncNow()
        XCTAssertNil(first.sync.lastError)
        XCTAssertEqual(first.status?.pendingItems, 0)

        let second = try await makeDevice(server: server)
        try await second.signIn(email: email, password: strongPassword, secretKey: nil)
        XCTAssertEqual(second.phase, .unlocked)
        XCTAssertEqual(second.vault.host(hostId)?.label, "web")
    }

    func testRegisterWithSecretKeyRequiresItOnANewDevice() async throws {
        let server = try TestEnvironment.serverUrl()
        let first = try await makeDevice(server: server)
        let email = uniqueEmail()

        let issued = try await first.register(
            email: email, password: strongPassword, security: .passwordAndSecretKey
        )
        let secretKey = try XCTUnwrap(issued.secretKey)
        XCTAssertTrue(secretKey.hasPrefix("NK1-"))
        XCTAssertTrue(isValidSecretKey(text: secretKey))

        let hostId = try first.vault.save(host("secret"))
        await first.syncNow()

        let second = try await makeDevice(server: server)
        do {
            try await second.signIn(email: email, password: strongPassword, secretKey: nil)
            XCTFail("a new device must need the secret key")
        } catch CoreError.SecretKeyRequired {
            // Expected: this is the prompt to ask for it.
        } catch CoreError.WrongCredentials {
            // The server's flag is only a hint, so this is acceptable too.
        }
        try await second.signIn(email: email, password: strongPassword, secretKey: secretKey)
        XCTAssertEqual(second.vault.host(hostId)?.label, "secret")
    }

    func testALocalVaultUploadsWhenRegistering() async throws {
        let server = try TestEnvironment.serverUrl()
        let device = try await makeDevice(server: server)
        try await device.createLocalVault()
        let hostId = try device.vault.save(host("offline-first"))

        let email = uniqueEmail()
        try await device.register(
            email: email, password: strongPassword, security: .password
        )
        let other = try await makeDevice(server: server)
        try await other.signIn(email: email, password: strongPassword, secretKey: nil)
        XCTAssertEqual(other.vault.host(hostId)?.label, "offline-first")
    }

    func testConcurrentEditsProduceAConflictThatRestores() async throws {
        let server = try TestEnvironment.serverUrl()
        let first = try await makeDevice(server: server)
        let email = uniqueEmail()
        try await first.register(
            email: email, password: strongPassword, security: .password
        )
        let hostId = try first.vault.save(host("shared"))
        await first.syncNow()

        let second = try await makeDevice(server: server)
        try await second.signIn(email: email, password: strongPassword, secretKey: nil)

        // Live sync would otherwise pick the order, and this test is about that order.
        first.core?.stopLive()
        second.core?.stopLive()
        try await Task.sleep(for: .milliseconds(300))

        var fromFirst = try XCTUnwrap(first.vault.host(hostId))
        fromFirst.label = "first edit"
        try first.vault.save(fromFirst)
        // Two writes in one millisecond are ordered by device ID, not by which came first.
        try await Task.sleep(for: .milliseconds(20))
        var fromSecond = try XCTUnwrap(second.vault.host(hostId))
        fromSecond.label = "second edit"
        try second.vault.save(fromSecond)

        // The newer edit reaches the server first, so the older one loses on its own device.
        await second.syncNow()
        await first.syncNow()
        await second.syncNow()
        XCTAssertNil(first.sync.lastError)
        XCTAssertNil(second.sync.lastError)

        // Live sync may be the one that meets the conflict, and it reloads a moment later.
        await eventually("the older edit to be kept") { !first.vault.conflicts.isEmpty }
        await eventually("both devices to settle on one version") {
            first.vault.host(hostId)?.label == second.vault.host(hostId)?.label
        }
        let loser = first
        let entry = try XCTUnwrap(loser.vault.conflicts.first)
        XCTAssertEqual(entry.itemId, hostId)
        XCTAssertEqual(entry.kind, "host")
        XCTAssertEqual(entry.direction, .localLost, "the kept version is this device's own")
        let settled = try XCTUnwrap(loser.vault.host(hostId)?.label)

        try loser.vault.restoreConflict(entry.conflictId)
        XCTAssertTrue(loser.vault.conflicts.isEmpty)
        XCTAssertNotEqual(loser.vault.host(hostId)?.label, settled, "the kept version is back")
    }

    /// The other direction: the older edit reaches the server first, and the device with the
    /// newer one keeps what it overwrote. The view has to read right for both.
    func testAVersionThatLostToALocalWriteIsKeptToo() async throws {
        let server = try TestEnvironment.serverUrl()
        let first = try await makeDevice(server: server)
        let email = uniqueEmail()
        try await first.register(email: email, password: strongPassword, security: .password)
        let hostId = try first.vault.save(host("shared"))
        await first.syncNow()
        let second = try await makeDevice(server: server)
        try await second.signIn(email: email, password: strongPassword, secretKey: nil)
        first.core?.stopLive()
        second.core?.stopLive()
        try await Task.sleep(for: .milliseconds(300))

        var older = try XCTUnwrap(first.vault.host(hostId))
        older.label = "older edit"
        try first.vault.save(older)
        // Two writes in one millisecond are ordered by device ID, not by which came first.
        try await Task.sleep(for: .milliseconds(20))
        var newer = try XCTUnwrap(second.vault.host(hostId))
        newer.label = "newer edit"
        try second.vault.save(newer)

        await first.syncNow()
        await second.syncNow()
        await eventually("the newer device to keep what it beat") {
            !second.vault.conflicts.isEmpty
        }
        XCTAssertEqual(second.vault.host(hostId)?.label, "newer edit")
        let entry = try XCTUnwrap(second.vault.conflicts.first)
        XCTAssertEqual(entry.itemId, hostId)
        XCTAssertEqual(entry.direction, .remoteLost, "the kept version came from elsewhere")

        try second.vault.restoreConflict(entry.conflictId)
        XCTAssertEqual(
            second.vault.host(hostId)?.label, "older edit",
            "restoring brings back the version that lost, which was not this device's own"
        )
    }

    func testTheModePickerStartsOnTheAccountsOwnMode() async throws {
        let server = try TestEnvironment.serverUrl()
        let plain = try await makeDevice(server: server)
        try await plain.register(email: uniqueEmail(), password: strongPassword, security: .password)
        XCTAssertEqual(ChangePasswordFlow(app: plain).security, .password)

        let keyed = try await makeDevice(server: server)
        let email = uniqueEmail()
        let issued = try await keyed.register(
            email: email, password: strongPassword, security: .passwordAndSecretKey
        )
        XCTAssertEqual(ChangePasswordFlow(app: keyed).security, .passwordAndSecretKey)
        XCTAssertEqual(RecoveryFlow(app: keyed).security, .passwordAndSecretKey)

        let fresh = try await makeDevice(server: server)
        XCTAssertNil(RecoveryFlow(app: fresh).security, "with nothing known, the user picks")
        XCTAssertNotNil(issued.secretKey)
    }

    func testChangedSignInSettingsNeedAnExplicitAnswer() async throws {
        let server = try TestEnvironment.serverUrl()
        let first = try await makeDevice(server: server)
        let email = uniqueEmail()
        try await first.register(email: email, password: strongPassword, security: .password)
        let second = try await makeDevice(server: server)
        try await second.signIn(email: email, password: strongPassword, secretKey: nil)
        let newPassword = "a different long passphrase 77"
        try await second.changePassword(current: strongPassword, new: newPassword, security: .password)

        try? await first.signOut()
        do {
            try await first.signIn(email: email, password: newPassword, secretKey: nil)
            XCTFail("a device must not take changed settings by itself")
        } catch CoreError.KdfChanged {
        }
        XCTAssertEqual(first.status?.signedIn, false)

        try first.acceptKdfChange()
        try await first.signIn(email: email, password: newPassword, secretKey: nil)
        XCTAssertEqual(first.status?.signedIn, true)
    }

    func testDetachingKeepsTheItemsAndAllowsRegisteringButNotSigningIn() async throws {
        let server = try TestEnvironment.serverUrl()
        let device = try await makeDevice(server: server)
        let email = uniqueEmail()
        try await device.register(email: email, password: strongPassword, security: .password)
        let hostId = try device.vault.save(host("stranded"))
        await device.syncNow()

        // The safe way out of the same refusal that removing the vault answers.
        let flow = RegisterFlow(app: device)
        flow.email = uniqueEmail()
        flow.newPassword = strongPassword
        flow.confirmPassword = strongPassword
        flow.security = .password
        await flow.prepare()
        XCTAssertTrue(flow.needsVaultRemoval)

        try await device.detachFromServer()
        XCTAssertEqual(device.status?.signedIn, false)
        XCTAssertEqual(device.vault.host(hostId)?.label, "stranded")

        do {
            try await device.signIn(email: email, password: strongPassword, secretKey: nil)
            XCTFail("detaching does not let a vault into an existing account")
        } catch CoreError.LocalVaultExists {
        }

        await flow.prepare()
        XCTAssertEqual(flow.step, .commit(.saveCredentials))
        flow.savedConfirmed = true
        await flow.commit()
        XCTAssertEqual(flow.step, .finished)
        await device.syncNow()
        let other = try await makeDevice(server: server)
        try await other.signIn(email: flow.email, password: strongPassword, secretKey: nil)
        XCTAssertEqual(other.vault.host(hostId)?.label, "stranded")
    }

    func testAnEndedSessionIsReportedByCode() async throws {
        let server = try TestEnvironment.serverUrl()
        let secrets = MemorySecretStore()
        let directory = testFolder("nk-")
        let device = try await makeDevice(server: server, secrets: secrets, directory: directory)
        try await device.register(email: uniqueEmail(), password: strongPassword, security: .password)
        let core = try XCTUnwrap(device.core)
        let revoked = try await core.devices().first { $0.current }
        try await core.revokeDevice(deviceId: try XCTUnwrap(revoked).id)

        // Live sync may meet the end first, and it is one failure whichever way it comes.
        for _ in 0..<100 where !device.sync.sessionEnded {
            await device.syncNow()
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(device.sync.sessionEnded)
        XCTAssertNotNil(device.sync.lastError)

        // Sync Now again, with the tokens gone.
        await device.syncNow()
        XCTAssertTrue(device.sync.sessionEnded, "signing in or keeping the vault stays on offer")

        // A restart forgets why there are no tokens, and the way out has to survive that.
        let restarted = try await makeDevice(secrets: secrets, directory: directory)
        XCTAssertEqual(restarted.phase, .locked)
        await restarted.unlock()
        XCTAssertTrue(restarted.sync.sessionEnded)

        try await device.detachFromServer()
        XCTAssertFalse(device.sync.sessionEnded)
    }

    func testForgettingAHeldSecretKeyIsExplicit() async throws {
        let server = try TestEnvironment.serverUrl()
        let device = try await makeDevice(server: server)
        let email = uniqueEmail()
        let issued = try await device.register(
            email: email, password: strongPassword, security: .passwordAndSecretKey
        )
        try await device.signOut()
        try await device.signIn(email: email, password: strongPassword, secretKey: nil)
        XCTAssertEqual(device.status?.signedIn, true, "the held key is used by itself")

        try device.clearSecretKey()
        try await device.signOut()
        do {
            try await device.signIn(email: email, password: strongPassword, secretKey: nil)
            XCTFail("the key is gone from this device")
        } catch CoreError.SecretKeyRequired {
        } catch CoreError.WrongCredentials {
        }
        try await device.signIn(
            email: email, password: strongPassword, secretKey: try XCTUnwrap(issued.secretKey)
        )
    }

    func testLiveSyncDeliversAChangeWithoutAskingForIt() async throws {
        let server = try TestEnvironment.serverUrl()
        let first = try await makeDevice(server: server)
        let email = uniqueEmail()
        try await first.register(
            email: email, password: strongPassword, security: .password
        )
        let second = try await makeDevice(server: server)
        try await second.signIn(email: email, password: strongPassword, secretKey: nil)
        await eventually("second device goes live") { second.sync.liveState != nil }

        let hostId = try first.vault.save(host("pushed"))
        await first.syncNow()
        await eventually(timeout: 70, "the change to arrive") {
            second.vault.host(hostId) != nil
        }
    }

    func testWrongPasswordIsTyped() async throws {
        let server = try TestEnvironment.serverUrl()
        let first = try await makeDevice(server: server)
        let email = uniqueEmail()
        try await first.register(
            email: email, password: strongPassword, security: .password
        )
        let second = try await makeDevice(server: server)
        do {
            try await second.signIn(email: email, password: "wrong password entirely 99", secretKey: nil)
            XCTFail("a wrong password must fail")
        } catch CoreError.WrongCredentials {
        }
    }

    func testAnotherAccountsVaultIsTheLocalVaultExistsPath() async throws {
        let server = try TestEnvironment.serverUrl()
        let device = try await makeDevice(server: server)
        let firstEmail = uniqueEmail()
        try await device.register(
            email: firstEmail, password: strongPassword, security: .password
        )

        let other = try await makeDevice(server: server)
        let otherEmail = uniqueEmail()
        try await other.register(
            email: otherEmail, password: strongPassword, security: .password
        )
        let otherHost = try other.vault.save(host("other account"))
        await other.syncNow()

        do {
            try await device.signIn(email: otherEmail, password: strongPassword, secretKey: nil)
            XCTFail("vaults do not merge")
        } catch CoreError.LocalVaultExists {
        }
        do {
            try await device.register(
                email: uniqueEmail(), password: strongPassword, security: .password
            )
            XCTFail("this vault already belongs to an account")
        } catch CoreError.LocalVaultExists {
        }

        try await device.removeVaultFromDevice()
        XCTAssertEqual(device.phase, .welcome)
        try await device.signIn(email: otherEmail, password: strongPassword, secretKey: nil)
        XCTAssertEqual(device.vault.host(otherHost)?.label, "other account")
    }

    func testChangePasswordAndSignInAgain() async throws {
        let server = try TestEnvironment.serverUrl()
        let device = try await makeDevice(server: server)
        let email = uniqueEmail()
        try await device.register(
            email: email, password: strongPassword, security: .password
        )
        let newPassword = "a different long passphrase 77"
        try await device.changePassword(current: strongPassword, new: newPassword, security: .password)

        let other = try await makeDevice(server: server)
        do {
            try await other.signIn(email: email, password: strongPassword, secretKey: nil)
            XCTFail("the old password must stop working")
        } catch CoreError.WrongCredentials {
        }
        try await other.signIn(email: email, password: newPassword, secretKey: nil)
    }

    func testSwitchingToSecretKeyModeIssuesAKeyToSave() async throws {
        let server = try TestEnvironment.serverUrl()
        let device = try await makeDevice(server: server)
        try await device.register(
            email: uniqueEmail(), password: strongPassword, security: .password
        )
        let issued = try await device.changePassword(
            current: strongPassword, new: strongPassword + "!", security: .passwordAndSecretKey
        )
        XCTAssertTrue(try XCTUnwrap(issued?.secretKey).hasPrefix("NK1-"))
    }

    func testRegisterWalksTheScreensInOrder() async throws {
        let device = try await makeDevice(server: try TestEnvironment.serverUrl())
        let flow = RegisterFlow(app: device)
        flow.email = uniqueEmail()
        flow.newPassword = "short"
        flow.confirmPassword = "short"
        XCTAssertFalse(flow.canSubmit, "a weak password stops at the form")
        flow.newPassword = strongPassword
        flow.confirmPassword = strongPassword
        XCTAssertFalse(flow.canSubmit, "the security mode is a choice")
        flow.security = .password
        XCTAssertTrue(flow.canSubmit)

        await flow.prepare()
        XCTAssertEqual(flow.step, .commit(.saveCredentials))
        XCTAssertNotNil(flow.issued?.recoveryCode)
        XCTAssertEqual(device.phase, .welcome, "the app does not move on behind the sheet")
        XCTAssertTrue(CredentialFlow.register(flow).holdsPendingChange, "quitting would warn")

        // Nothing has reached the server, so signing in can't work yet.
        let other = try await makeDevice(server: try TestEnvironment.serverUrl())
        do {
            try await other.signIn(email: flow.email, password: strongPassword, secretKey: nil)
            XCTFail("prepare must send nothing")
        } catch CoreError.WrongCredentials {
        } catch CoreError.SecretKeyRequired {
            // Also fine. An unknown email gets a stable made-up hint, so that accounts
            // can't be enumerated, and that hint may say a secret key is needed.
        }

        await flow.commit()
        XCTAssertEqual(flow.step, .commit(.saveCredentials), "it must wait for the user to confirm")
        flow.savedConfirmed = true
        await flow.commit()
        XCTAssertEqual(flow.step, .finished)
        XCTAssertNil(flow.issued, "the credentials are not kept")
        XCTAssertEqual(flow.newPassword, "", "the password is not kept")
        XCTAssertEqual(device.phase, .unlocked)
        XCTAssertNil(device.sync.lastError, "registering is followed by a sync")
    }

    func testAPasswordChangeNeedsConfirmationBeforeItTakesEffect() async throws {
        let server = try TestEnvironment.serverUrl()
        let device = try await makeDevice(server: server)
        let email = uniqueEmail()
        try await device.register(email: email, password: strongPassword, security: .password)

        let flow = ChangePasswordFlow(app: device)
        flow.currentPassword = strongPassword
        flow.newPassword = "a different long passphrase 88"
        flow.confirmPassword = flow.newPassword
        let newPassword = flow.newPassword
        flow.security = .passwordAndSecretKey
        await flow.prepare()
        XCTAssertEqual(flow.step, .commit(.saveCredentials))
        let secretKey = try XCTUnwrap(flow.issued?.secretKey)

        let early = try await makeDevice(server: server)
        try await early.signIn(email: email, password: strongPassword, secretKey: nil)

        flow.savedConfirmed = true
        await flow.commit()
        XCTAssertEqual(flow.step, .finished)

        let late = try await makeDevice(server: server)
        try await late.signIn(email: email, password: newPassword, secretKey: secretKey)
        XCTAssertEqual(late.phase, .unlocked)
    }

    func testRecoveryRefusesUpFrontOnAnotherAccountsVault() async throws {
        let server = try TestEnvironment.serverUrl()
        let owner = try await makeDevice(server: server)
        let email = uniqueEmail()
        let issued = try await owner.register(email: email, password: strongPassword, security: .password)

        let device = try await makeDevice(server: server)
        try await device.createLocalVault()
        let flow = RecoveryFlow(app: device)
        flow.email = email
        flow.recoveryCode = try XCTUnwrap(issued.recoveryCode)
        await flow.begin()
        XCTAssertTrue(flow.needsVaultRemoval, "a local vault is refused before anything is sent")
        XCTAssertEqual(flow.step, .code)
        flow.recoveryCode = try XCTUnwrap(issued.recoveryCode)
        await flow.removeVaultAndBegin()
        XCTAssertEqual(flow.step, .newPassword)
    }

    func testRecoveryWalksTheScreensInOrder() async throws {
        let server = try TestEnvironment.serverUrl()
        let original = try await makeDevice(server: server)
        let email = uniqueEmail()
        let issued = try await original.register(
            email: email, password: strongPassword, security: .password
        )
        let code = try XCTUnwrap(issued.recoveryCode)
        let hostId = try original.vault.save(host("recovered"))
        await original.syncNow()

        let device = try await makeDevice(server: server)
        let flow = RecoveryFlow(app: device)
        flow.email = email
        flow.recoveryCode = code
        XCTAssertTrue(flow.codeIsValid)
        await flow.begin()
        XCTAssertEqual(flow.step, .newPassword)

        flow.newPassword = "a brand new passphrase 123"
        flow.confirmPassword = flow.newPassword
        flow.security = .password
        await flow.prepare()
        XCTAssertEqual(flow.step, .commit(.saveCredentials))
        XCTAssertTrue(isValidRecoveryCode(text: try XCTUnwrap(flow.issued?.recoveryCode)))

        await flow.commit()
        XCTAssertEqual(flow.step, .commit(.saveCredentials), "it must wait for the user to confirm")
        flow.savedConfirmed = true
        await flow.commit()
        XCTAssertEqual(flow.step, .finished)
        XCTAssertNil(flow.issued, "the credentials are not kept")
        XCTAssertEqual(device.phase, .unlocked)
        await eventually("the vault to arrive") { device.vault.host(hostId) != nil }
    }

    func testDevicesSignOutAndDeleteAccount() async throws {
        let server = try TestEnvironment.serverUrl()
        let first = try await makeDevice(server: server)
        let email = uniqueEmail()
        try await first.register(
            email: email, password: strongPassword, security: .password
        )
        let second = try await makeDevice(server: server)
        try await second.signIn(email: email, password: strongPassword, secretKey: nil)

        let core = try XCTUnwrap(first.core)
        let devices = try await core.devices()
        XCTAssertEqual(devices.count, 2)
        let other = try XCTUnwrap(devices.first { !$0.current })
        try await core.revokeDevice(deviceId: other.id)
        let remaining = try await core.devices()
        XCTAssertEqual(remaining.count, 1)

        let hostId = try second.vault.save(host("kept locally"))
        try? await second.signOut()
        XCTAssertEqual(second.status?.signedIn, false)
        XCTAssertNotNil(second.vault.host(hostId), "signing out keeps the local vault")

        try await first.deleteAccount(password: strongPassword)
        XCTAssertEqual(first.status?.signedIn, false)
        XCTAssertEqual(first.phase, .unlocked, "the vault stays on this Mac")
        let third = try await makeDevice(server: server)
        do {
            try await third.signIn(email: email, password: strongPassword, secretKey: nil)
            XCTFail("the account is gone")
        } catch CoreError.WrongCredentials {
        } catch CoreError.SecretKeyRequired {
            // Also fine. An unknown email gets a stable made-up hint, so that accounts
            // can't be enumerated, and that hint may say a secret key is needed.
        }
    }

    func testAnEditGoesToTheServerWithoutAskingForIt() async throws {
        let server = try TestEnvironment.serverUrl()
        let first = try await makeDevice(server: server)
        let email = uniqueEmail()
        try await first.register(email: email, password: strongPassword, security: .password)
        let second = try await makeDevice(server: server)
        try await second.signIn(email: email, password: strongPassword, secretKey: nil)
        await eventually("second device goes live") { second.sync.liveState != nil }

        // Nothing here calls syncNow: live sync sends a local write when writes stop.
        let hostId = try first.vault.save(host("edited"))
        await eventually("the edit to upload") { first.status?.pendingItems == 0 }
        await eventually(timeout: 70, "the edit to arrive") { second.vault.host(hostId) != nil }
    }

    func testLockAndUnlockKeepsTheSessionAndSyncs() async throws {
        let server = try TestEnvironment.serverUrl()
        let device = try await makeDevice(server: server)
        try await device.register(
            email: uniqueEmail(), password: strongPassword, security: .password
        )
        _ = try device.vault.save(host("a"))
        device.lock()
        XCTAssertEqual(device.phase, .locked)
        await device.unlock()
        XCTAssertEqual(device.phase, .unlocked)
        XCTAssertNil(device.sync.lastError)
        XCTAssertEqual(device.status?.pendingItems, 0, "unlock must sync")
    }
}
