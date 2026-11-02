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

    /// Preferences in memory, so that a test leaves nothing behind in the real ones.
    final class MemoryPreferences: PreferenceStore {
        private var values: [String: Any] = [:]

        func object(forKey key: String) -> Any? { values[key] }
        func string(forKey key: String) -> String? { values[key] as? String }
        func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
        func integer(forKey key: String) -> Int { values[key] as? Int ?? 0 }
        func double(forKey key: String) -> Double { values[key] as? Double ?? 0 }
        func removeObject(forKey key: String) { values[key] = nil }

        func set(_ value: Any?, forKey key: String) {
            values[key] = value
        }
    }
#endif
