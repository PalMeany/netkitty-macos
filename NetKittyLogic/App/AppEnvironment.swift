import Foundation

/// The few preferences the app keeps, which are never secrets. `UserDefaults` in a real run.
/// Tests use an in-memory store, so that they leave nothing in the user's preferences.
protocol PreferenceStore: AnyObject {
    func object(forKey key: String) -> Any?
    func string(forKey key: String) -> String?
    func bool(forKey key: String) -> Bool
    func integer(forKey key: String) -> Int
    func double(forKey key: String) -> Double
    func set(_ value: Any?, forKey key: String)
    func removeObject(forKey key: String)
}

extension UserDefaults: PreferenceStore {}

/// What differs between a real run, a test and a scripted run.
struct AppEnvironment {
    var dataDirectory: URL
    var secretStore: SecretStore
    var defaults: PreferenceStore
    /// False for an in-memory store, which has no Keychain to describe.
    var usesKeychain: Bool
    #if DEBUG
        /// A file of test data to load at launch. See `DebugSeed`.
        var seedPath: String?
    #endif

    static func live() -> AppEnvironment {
        var environment = AppEnvironment(
            dataDirectory: applicationSupportDirectory(),
            secretStore: KeychainSecretStore(),
            defaults: UserDefaults.standard,
            usesKeychain: true
        )
        #if DEBUG
            // Scripted runs only. These switches do not exist in a Release build.
            let process = ProcessInfo.processInfo.environment
            if let directory = process["NETKITTY_DATA_DIR"] {
                environment.dataDirectory = URL(fileURLWithPath: directory, isDirectory: true)
            }
            if process["NETKITTY_MEMORY_SECRETS"] == "1" {
                environment.secretStore = MemorySecretStore()
                environment.usesKeychain = false
            }
            environment.seedPath = process["NETKITTY_SEED_FILE"]
        #endif
        return environment
    }

    private static func applicationSupportDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
        return (base.first ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("NetKitty", isDirectory: true)
    }

    /// The Logs section's file. Hosts, times and results only; no secrets.
    var connectionHistoryURL: URL {
        dataDirectory.appendingPathComponent("connection-history.json")
    }

    var databasePath: String {
        dataDirectory.appendingPathComponent("vault.db").path
    }

    func prepareDataDirectory() throws {
        try FileManager.default.createDirectory(
            at: dataDirectory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    static var deviceName: String {
        Host.current().localizedName ?? "Mac"
    }
}

enum DefaultsKey {
    static let allowInsecureServer = "allowInsecureServer"
    static let autoLockMinutes = "autoLockMinutes"
    static let lockOnSleep = "lockOnSleep"
    static let terminalFontName = "terminalFontName"
    static let terminalFontSize = "terminalFontSize"
    static let terminalTheme = "terminalTheme"
    static let terminalOptionAsMeta = "terminalOptionAsMeta"
    static let terminalScrollback = "terminalScrollback"
    static let appearance = "appearance"
    static let integrityReplays = "integrityReplays"
    static let integrityTampered = "integrityTampered"
    static let integrityUnreadableRows = "integrityUnreadableRows"
    static let integrityVaultsRefused = "integrityVaultsRefused"
    /// The vault the Vaults tab shows, once there are team vaults.
    static let selectedVault = "selectedVault"
}
