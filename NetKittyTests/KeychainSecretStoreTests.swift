import Foundation
import Security
import XCTest

@testable import NetKittyLogic

/// Runs the store against a recording fake, so that no test touches the real Keychain.
private final class FakeKeychain: KeychainBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: Data] = [:]
    private(set) var added: [[String: Any]] = []
    private(set) var reads: [[String: Any]] = []
    var probeStatus: OSStatus = errSecItemNotFound
    var readStatus: OSStatus?

    private func key(_ query: [String: Any]) -> String {
        "\(query[kSecAttrService as String] ?? "")/\(query[kSecAttrAccount as String] ?? "")"
    }

    func add(_ attributes: [String: Any]) -> OSStatus {
        lock.lock()
        defer { lock.unlock() }
        added.append(attributes)
        items[key(attributes)] = attributes[kSecValueData as String] as? Data
        return errSecSuccess
    }

    func copyData(_ query: [String: Any]) -> (status: OSStatus, data: Data?) {
        lock.lock()
        defer { lock.unlock() }
        if query[kSecAttrAccount as String] as? String == "__netkitty_probe" {
            return (probeStatus, nil)
        }
        reads.append(query)
        if let readStatus { return (readStatus, nil) }
        guard let data = items[key(query)] else { return (errSecItemNotFound, nil) }
        return (errSecSuccess, data)
    }

    func delete(_ query: [String: Any]) -> OSStatus {
        lock.lock()
        defer { lock.unlock() }
        return items.removeValue(forKey: key(query)) == nil ? errSecItemNotFound : errSecSuccess
    }
}

private final class PromptLog: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Bool] = []

    func record(_ mayPrompt: Bool) {
        lock.withLock { values.append(mayPrompt) }
    }

    var last: Bool? { lock.withLock { values.last } }
}

final class KeychainSecretStoreTests: XCTestCase {
    private let prompts = PromptLog()

    private func store(
        _ backend: FakeKeychain, allowsLoginKeychain: Bool = false
    ) -> KeychainSecretStore {
        KeychainSecretStore(
            service: "test.service", backend: backend, allowsLoginKeychain: allowsLoginKeychain,
            makeAccessControl: { KeychainSecretStore.userPresenceControl() },
            // A stand-in, so that no test goes near LocalAuthentication.
            makeAuthenticationContext: { [prompts] mayPrompt in
                prompts.record(mayPrompt)
                return NSObject()
            }
        )
    }

    func testRoundTripAndDelete() throws {
        let backend = FakeKeychain()
        let store = store(backend)
        XCTAssertNil(try store.get(key: "account_key"))
        try store.set(key: "account_key", value: Data([1, 2, 3]))
        XCTAssertEqual(try store.get(key: "account_key"), Data([1, 2, 3]))
        try store.delete(key: "account_key")
        XCTAssertNil(try store.get(key: "account_key"))
        XCTAssertNoThrow(try store.delete(key: "account_key"), "deleting nothing is not an error")
    }

    func testOverwriteReplacesTheValue() throws {
        let backend = FakeKeychain()
        let store = store(backend)
        try store.set(key: "refresh_token", value: Data([1]))
        try store.set(key: "refresh_token", value: Data([2]))
        XCTAssertEqual(try store.get(key: "refresh_token"), Data([2]))
    }

    func testKeysAreGatedAndTokensAreNot() {
        XCTAssertTrue(KeychainSecretStore.isGated("account_key"))
        XCTAssertTrue(KeychainSecretStore.isGated("secret_key.a@example.com"))
        XCTAssertFalse(KeychainSecretStore.isGated("access_token"))
        XCTAssertFalse(KeychainSecretStore.isGated("refresh_token"))
    }

    func testSignedBuildUsesDataProtectionWithUserPresence() throws {
        let backend = FakeKeychain()
        let store = store(backend)
        XCTAssertEqual(try store.mode(), .dataProtection)

        try store.set(key: "account_key", value: Data([1]))
        let gated = try XCTUnwrap(backend.added.last)
        XCTAssertEqual(gated[kSecUseDataProtectionKeychain as String] as? Bool, true)
        XCTAssertNotNil(gated[kSecAttrAccessControl as String], "the key needs user presence")
        XCTAssertNil(gated[kSecAttrAccessible as String])

        try store.set(key: "refresh_token", value: Data([2]))
        let plain = try XCTUnwrap(backend.added.last)
        XCTAssertEqual(plain[kSecUseDataProtectionKeychain as String] as? Bool, true)
        XCTAssertNil(plain[kSecAttrAccessControl as String], "tokens rotate unattended")
        XCTAssertEqual(
            plain[kSecAttrAccessible as String] as? String,
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String
        )
    }

    func testItemsNeverSyncToICloud() throws {
        let backend = FakeKeychain()
        let store = store(backend)
        try store.set(key: "account_key", value: Data([1]))
        XCTAssertNil(backend.added.last?[kSecAttrSynchronizable as String])
    }

    func testReadingAGatedItemCarriesAnAuthenticationContext() throws {
        let backend = FakeKeychain()
        let store = store(backend)
        try store.set(key: "account_key", value: Data([1]))
        try store.set(key: "access_token", value: Data([2]))
        _ = try store.get(key: "account_key")
        XCTAssertNotNil(backend.reads.last?[kSecUseAuthenticationContext as String])
        _ = try store.get(key: "access_token")
        XCTAssertNil(backend.reads.last?[kSecUseAuthenticationContext as String])
    }

    /// `status()` reads the held secret key on the caller's thread, which is the main thread
    /// here. Touch ID there would block the UI on every refresh.
    func testAGatedReadOnTheMainThreadCanNeverPrompt() throws {
        let backend = FakeKeychain()
        let store = store(backend)
        try store.set(key: "secret_key.a@example.com", value: Data([1]))
        XCTAssertTrue(Thread.isMainThread)

        _ = try store.get(key: "secret_key.a@example.com")
        XCTAssertEqual(prompts.last, false)

        let done = expectation(description: "read on a core thread")
        DispatchQueue.global().async {
            _ = try? store.get(key: "secret_key.a@example.com")
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(prompts.last, true, "unlocking does prompt, away from the main thread")
    }

    func testAdHocDevBuildFallsBackToTheLoginKeychain() throws {
        let backend = FakeKeychain()
        backend.probeStatus = errSecMissingEntitlement
        let store = store(backend, allowsLoginKeychain: true)
        XCTAssertEqual(try store.mode(), .loginKeychain)
        try store.set(key: "account_key", value: Data([1]))
        let attributes = try XCTUnwrap(backend.added.last)
        XCTAssertNil(attributes[kSecUseDataProtectionKeychain as String])
        XCTAssertNil(attributes[kSecAttrAccessControl as String])
        XCTAssertEqual(try store.get(key: "account_key"), Data([1]))
    }

    func testReleaseBuildRefusesRatherThanLosingTheGate() {
        let backend = FakeKeychain()
        backend.probeStatus = errSecMissingEntitlement
        let store = store(backend, allowsLoginKeychain: false)
        XCTAssertThrowsError(try store.set(key: "account_key", value: Data([1]))) { error in
            guard case CoreError.SecretStore = error else {
                return XCTFail("wanted SecretStore, got \(error)")
            }
        }
        XCTAssertTrue(backend.added.isEmpty, "nothing may be written anywhere else")
    }

    func testCancelledAuthenticationIsATypedError() throws {
        let backend = FakeKeychain()
        let store = store(backend)
        try store.set(key: "account_key", value: Data([1]))
        backend.readStatus = errSecUserCanceled
        XCTAssertThrowsError(try store.get(key: "account_key")) { error in
            guard case CoreError.SecretStore(let reason) = error else {
                return XCTFail("wanted SecretStore, got \(error)")
            }
            XCTAssertEqual(reason, "the request was cancelled")
        }
    }

    func testErrorsDoNotCarryTheKeyName() throws {
        let backend = FakeKeychain()
        let store = store(backend)
        backend.readStatus = errSecDecode
        XCTAssertThrowsError(try store.get(key: "secret_key.private@example.com")) { error in
            XCTAssertFalse(error.displayMessage.contains("private@example.com"))
        }
    }
}
