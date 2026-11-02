#if DEBUG
    import Foundation

    /// Secrets in memory, for tests and scripted runs, which must never touch the real
    /// Keychain. It does not exist in a Release build.
    final class MemorySecretStore: SecretStore, @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String: Data] = [:]

        func get(key: String) throws -> Data? {
            lock.lock()
            defer { lock.unlock() }
            return values[key]
        }

        func set(key: String, value: Data) throws {
            lock.lock()
            defer { lock.unlock() }
            values[key] = value
        }

        func delete(key: String) throws {
            lock.lock()
            defer { lock.unlock() }
            values.removeValue(forKey: key)
        }
    }
#endif
