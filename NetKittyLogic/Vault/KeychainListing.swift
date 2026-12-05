import Foundation

/// The Keychain section's cards: keys and identities that match a search, and the line
/// under each.
@MainActor
enum KeychainListing {
    static func keys(_ keys: [SshKeyRecord], matching query: String) -> [SshKeyRecord] {
        keys.filter { matches(query, [$0.label, $0.algorithm, $0.fingerprintSha256]) }
    }

    static func identities(_ identities: [IdentityRecord], matching query: String) -> [IdentityRecord] {
        identities.filter { matches(query, [$0.label, $0.username]) }
    }

    /// "Type ED25519", as Termius writes it.
    static func keySubtitle(_ key: SshKeyRecord) -> String {
        let type = key.algorithm.replacingOccurrences(of: "ssh-", with: "").uppercased()
        return type.isEmpty ? "Type unknown" : "Type \(type)"
    }

    /// The username, then what signs in: a key, a saved password, or a prompt.
    static func identitySubtitle(_ identity: IdentityRecord, keyLabel: String?) -> String {
        var parts = [identity.username]
        if let keyLabel { parts.append("key \(keyLabel)") }
        if identity.password != nil { parts.append("password") }
        if keyLabel == nil && identity.password == nil { parts.append("asks when connecting") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The hosts that sign in with this identity, directly or through their group.
    static func hostCount(using identityId: String, in vault: VaultModel) -> Int {
        vault.hosts.filter { vault.resolvedIdentity(for: $0)?.id == identityId }.count
    }

    private static func matches(_ query: String, _ fields: [String]) -> Bool {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let haystack = fields.joined(separator: " ").lowercased()
        return words.allSatisfy { haystack.contains($0) }
    }
}
