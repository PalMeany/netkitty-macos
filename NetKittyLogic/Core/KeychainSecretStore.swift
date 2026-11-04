import Foundation
import LocalAuthentication
import Security

/// The calls the store makes, so that tests can run it without touching the real Keychain.
protocol KeychainBackend: Sendable {
    func add(_ attributes: [String: Any]) -> OSStatus
    func copyData(_ query: [String: Any]) -> (status: OSStatus, data: Data?)
    func delete(_ query: [String: Any]) -> OSStatus
}

struct SystemKeychain: KeychainBackend {
    func add(_ attributes: [String: Any]) -> OSStatus {
        SecItemAdd(attributes as CFDictionary, nil)
    }

    func copyData(_ query: [String: Any]) -> (status: OSStatus, data: Data?) {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return (status, result as? Data)
    }

    func delete(_ query: [String: Any]) -> OSStatus {
        SecItemDelete(query as CFDictionary)
    }
}

/// `SecretStore` on the Keychain.
///
/// A correctly signed build uses the data protection keychain, with the account key and
/// secret keys behind user presence: Touch ID where available, the login password
/// otherwise. Session tokens are not gated. They only reach ciphertext, and live sync has
/// to rotate them while nobody is at the keyboard.
///
/// That keychain needs an entitlement, and so a real team signature. An ad-hoc build has
/// none, and every write there fails with `errSecMissingEntitlement`. A Debug build then
/// falls back to the login keychain, which is still the Keychain but has no Touch ID, and
/// says so in the UI. A Release build refuses instead, because a shipped build must not
/// quietly lose the biometric gate. There is no fallback to a file or to UserDefaults, in
/// any build.
final class KeychainSecretStore: SecretStore, @unchecked Sendable {
    enum Mode: Equatable, Sendable {
        case dataProtection
        case loginKeychain
    }

    /// Why a read failed when the user dismissed Touch ID. That is their choice, not an error.
    static let cancelledReason = "the request was cancelled"

    private let service: String
    private let backend: KeychainBackend
    private let allowsLoginKeychain: Bool
    private let hasKeychainEntitlement: Bool
    private let makeAccessControl: @Sendable () -> SecAccessControl?
    private let makeAuthenticationContext: @Sendable () -> AnyObject
    private let lock = NSLock()
    private var resolvedMode: Mode?

    init(
        service: String = "dev.netkitty.NetKitty",
        backend: KeychainBackend = SystemKeychain(),
        allowsLoginKeychain: Bool = KeychainSecretStore.buildAllowsLoginKeychain,
        hasKeychainEntitlement: Bool = KeychainSecretStore.signatureHasKeychainEntitlement,
        makeAccessControl: @escaping @Sendable () -> SecAccessControl? = KeychainSecretStore
            .userPresenceControl,
        makeAuthenticationContext: @escaping @Sendable () -> AnyObject = KeychainSecretStore
            .authenticationContext
    ) {
        self.service = service
        self.backend = backend
        self.allowsLoginKeychain = allowsLoginKeychain
        self.hasKeychainEntitlement = hasKeychainEntitlement
        self.makeAccessControl = makeAccessControl
        self.makeAuthenticationContext = makeAuthenticationContext
    }

    @Sendable static func authenticationContext() -> AnyObject {
        let context = LAContext()
        context.localizedReason = "unlock your NetKitty vault"
        return context
    }

    static var buildAllowsLoginKeychain: Bool {
        #if NETKITTY_DEV_KEYCHAIN
            true
        #else
            false
        #endif
    }

    /// Whether this process's signature carries an access group or an application
    /// identifier, without which the data protection keychain refuses every write.
    static var signatureHasKeychainEntitlement: Bool {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return ["keychain-access-groups", "com.apple.application-identifier"].contains {
            SecTaskCopyValueForEntitlement(task, $0 as CFString, nil) != nil
        }
    }

    /// Whether this item needs the user present to read.
    static func isGated(_ key: String) -> Bool {
        key == "account_key" || key.hasPrefix("secret_key.")
    }

    @Sendable static func userPresenceControl() -> SecAccessControl? {
        SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .userPresence, nil
        )
    }

    /// Finds out once which keychain this signature can use, without changing anything.
    /// The entitlements decide first: on macOS 27 an ad-hoc build's lookup of a missing item
    /// answers `errSecItemNotFound`, as if the keychain were usable, and only writes fail.
    /// The lookup then catches a signed build that still has no access.
    func mode() throws -> Mode {
        lock.lock()
        defer { lock.unlock() }
        if let resolvedMode { return resolvedMode }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "__netkitty_probe",
            kSecUseDataProtectionKeychain as String: true,
            kSecReturnData as String: false,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        let status =
            hasKeychainEntitlement ? backend.copyData(query).status : errSecMissingEntitlement
        switch status {
        case errSecMissingEntitlement:
            guard allowsLoginKeychain else {
                throw CoreError.SecretStore(
                    reason: "this build has no team signature, so it cannot use the Keychain"
                )
            }
            resolvedMode = .loginKeychain
        case errSecSuccess, errSecItemNotFound:
            resolvedMode = .dataProtection
        default:
            throw Self.failure("checking the Keychain", status)
        }
        return resolvedMode ?? .loginKeychain
    }

    private func identity(_ key: String, _ mode: Mode) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        if mode == .dataProtection {
            query[kSecUseDataProtectionKeychain as String] = true
        }
        return query
    }

    func get(key: String) throws -> Data? {
        let mode = try mode()
        var query = identity(key, mode)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        if mode == .dataProtection, Self.isGated(key) {
            query[kSecUseAuthenticationContext as String] = makeAuthenticationContext()
        }
        let (status, data) = backend.copyData(query)
        switch status {
        case errSecSuccess:
            return data
        case errSecItemNotFound:
            return nil
        default:
            throw Self.failure("reading from the Keychain", status)
        }
    }

    func set(key: String, value: Data) throws {
        let mode = try mode()
        // Delete and add rather than update: updating a gated item would ask for Touch ID
        // for what is only a write.
        let deleted = backend.delete(identity(key, mode))
        guard deleted == errSecSuccess || deleted == errSecItemNotFound else {
            throw Self.failure("replacing a Keychain item", deleted)
        }
        var attributes = identity(key, mode)
        attributes[kSecValueData as String] = value
        if mode == .dataProtection {
            if Self.isGated(key) {
                guard let control = makeAccessControl() else {
                    throw CoreError.SecretStore(reason: "could not set up Keychain access control")
                }
                attributes[kSecAttrAccessControl as String] = control
            } else {
                attributes[kSecAttrAccessible as String] =
                    kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            }
        }
        let status = backend.add(attributes)
        guard status == errSecSuccess else {
            throw Self.failure("writing to the Keychain", status)
        }
    }

    func delete(key: String) throws {
        let status = backend.delete(identity(key, try mode()))
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Self.failure("deleting from the Keychain", status)
        }
    }

    /// Carries the action and the status, and never a key name's value or any secret.
    private static func failure(_ action: String, _ status: OSStatus) -> CoreError {
        switch status {
        case errSecUserCanceled:
            return .SecretStore(reason: cancelledReason)
        case errSecAuthFailed:
            return .SecretStore(reason: "authentication failed")
        case errSecInteractionNotAllowed:
            return .SecretStore(reason: "the Keychain is not available while the Mac is locked")
        default:
            return .SecretStore(reason: "\(action) failed (\(status))")
        }
    }
}
