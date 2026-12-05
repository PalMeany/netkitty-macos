#if DEBUG
    import Foundation

    /// Test data for a scripted run, which comes in through a file named by
    /// `NETKITTY_SEED_FILE`. A UI test must never type text into the app: synthetic keystrokes
    /// combine with whatever modifier a person is holding, and typing a key file that way
    /// raised macOS logout dialogs. It does not exist in a Release build.
    struct DebugSeed: Decodable {
        var keyLabel: String
        /// A private key file, read here so that no key passes through the environment.
        var privateKeyPath: String
        var identityLabel: String
        var username: String
        var hostLabel: String
        var address: String
        var port: UInt16
        /// Sent to the first shell, in place of typing it.
        var firstCommand: String?
        /// Put in the hosts omnibox at launch, in place of typing it, to test quick connect.
        var omnibox: String?

        static func load(path: String) throws -> DebugSeed {
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            return try JSONDecoder().decode(DebugSeed.self, from: data)
        }

        @MainActor
        func apply(to app: AppModel) async throws {
            try await app.createLocalVault()
            let privateKey = try String(
                contentsOf: URL(fileURLWithPath: privateKeyPath), encoding: .utf8
            )
            let keyId = try app.vault.importKey(
                label: keyLabel, privateOpenssh: privateKey, passphrase: nil
            )
            var identity = IdentityRecord.draft()
            identity.label = identityLabel
            identity.username = username
            identity.sshKeyId = keyId
            var host = HostRecord.draft()
            host.label = hostLabel
            host.address = address
            host.port = port
            host.identityId = try app.vault.save(identity)
            try app.vault.save(host)
        }
    }
#endif
