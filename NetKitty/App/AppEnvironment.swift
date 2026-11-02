import Foundation

/// What differs between a real run, a test and a scripted run.
struct AppEnvironment {
    var dataDirectory: URL
    var secretStore: SecretStore
    var defaults: UserDefaults
    /// False for an in-memory store, which has no Keychain to describe.
    var usesKeychain: Bool

    /// Unit tests load the app as their host, and it must then stay out of the way.
    static var isHostingTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    static func live() -> AppEnvironment {
        var environment = AppEnvironment(
            dataDirectory: applicationSupportDirectory(),
            secretStore: KeychainSecretStore(),
            defaults: .standard,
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
        #endif
        return environment
    }

    private static func applicationSupportDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
        return (base.first ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("NetKitty", isDirectory: true)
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
    static let integrityReplays = "integrityReplays"
    static let integrityTampered = "integrityTampered"
}
