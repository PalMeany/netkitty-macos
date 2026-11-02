import Foundation
import XCTest

@testable import NetKitty

/// The one test that reaches the real Keychain, so it never runs unless asked for with
/// `NETKITTY_TEST_REAL_KEYCHAIN=1`. It uses its own service name and removes what it wrote.
/// It reports which keychain this build's signature can use, and it changes no settings.
final class RealKeychainTests: XCTestCase {
    func testThisBuildsSignatureAgainstTheRealKeychain() throws {
        guard ProcessInfo.processInfo.environment["NETKITTY_TEST_REAL_KEYCHAIN"] == "1" else {
            throw XCTSkip("Set NETKITTY_TEST_REAL_KEYCHAIN=1 to run this.")
        }
        let service = "dev.netkitty.NetKitty.test.\(UUID().uuidString)"
        let store = KeychainSecretStore(service: service, allowsLoginKeychain: true)
        let mode = try store.mode()
        print("real keychain: mode \(mode)")

        let item = "refresh_token"
        defer { try? store.delete(key: item) }
        XCTAssertNil(try store.get(key: item))
        try store.set(key: item, value: Data([1, 2, 3]))
        XCTAssertEqual(try store.get(key: item), Data([1, 2, 3]))
        try store.set(key: item, value: Data([4]))
        XCTAssertEqual(try store.get(key: item), Data([4]))
        try store.delete(key: item)
        XCTAssertNil(try store.get(key: item))

        let refusing = KeychainSecretStore(service: service, allowsLoginKeychain: false)
        if mode == .loginKeychain {
            XCTAssertThrowsError(try refusing.mode(), "a Release build must refuse here")
        }
    }
}
