import Foundation
import XCTest

@testable import NetKittyLogic

/// A folder for one test. `FileManager.temporaryDirectory` ignores `TMPDIR`, so the scripts
/// name a folder of their own here and remove it when they finish. Run any other way, this
/// falls back to the system's temporary folder, and what a test leaves stays there.
func testFolder(_ prefix: String) -> URL {
    let base = ProcessInfo.processInfo.environment["NETKITTY_TEST_TMP"].map {
        URL(fileURLWithPath: $0, isDirectory: true)
    }
    return (base ?? FileManager.default.temporaryDirectory)
        .appendingPathComponent("\(prefix)\(UUID().uuidString)", isDirectory: true)
}

/// An app on a throwaway database with in-memory secrets. The real core, nothing faked.
@MainActor
func makeTestApp(secrets: SecretStore = MemorySecretStore()) throws -> AppModel {
    let directory = testFolder("netkitty-test-")
    let app = AppModel(
        environment: AppEnvironment(
            dataDirectory: directory, secretStore: secrets, defaults: MemoryPreferences(),
            usesKeychain: false
        )
    )
    app.start()
    return app
}

/// Records what the terminal would draw. No test creates a view.
@MainActor
final class RecordingScreen: TerminalScreen {
    private(set) var bytes: [UInt8] = []

    func show(bytes: [UInt8]) {
        self.bytes.append(contentsOf: bytes)
    }

    func show(text: String) {
        bytes.append(contentsOf: text.utf8)
    }
}

/// A secret store that fails the way a dismissed Touch ID prompt does.
final class DismissedSecretStore: SecretStore, @unchecked Sendable {
    private let inner = MemorySecretStore()
    private let lock = NSLock()
    private var dismissing = false

    func dismissReads() {
        lock.withLock { dismissing = true }
    }

    func get(key: String) throws -> Data? {
        if lock.withLock({ dismissing }) {
            throw CoreError.SecretStore(reason: KeychainSecretStore.cancelledReason)
        }
        return try inner.get(key: key)
    }

    func set(key: String, value: Data) throws { try inner.set(key: key, value: value) }
    func delete(key: String) throws { try inner.delete(key: key) }
}
