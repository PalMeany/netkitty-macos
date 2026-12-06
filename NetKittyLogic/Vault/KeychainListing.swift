import Foundation

/// The Keychain section's cards: keys and identities that match a search, and the line
/// under each.
@MainActor
enum KeychainListing {
    static func keys(
        _ keys: [SshKeyRecord], matching query: String, sort: HostSort = .nameAscending
    ) -> [SshKeyRecord] {
        VaultListing.sorted(
            keys.filter { matches(query, [$0.label, $0.algorithm, keyType($0), $0.fingerprintSha256]) },
            by: sort, name: \.label, tiebreak: \.itemId)
    }

    static func identities(
        _ identities: [IdentityRecord], matching query: String, sort: HostSort = .nameAscending
    ) -> [IdentityRecord] {
        VaultListing.sorted(
            identities.filter { matches(query, [$0.label, $0.username]) },
            by: sort, name: \.label, tiebreak: \.itemId)
    }

    /// "Type ED25519", as Termius writes it, with the RSA size or the ECDSA curve.
    static func keyType(_ key: SshKeyRecord) -> String {
        let type = KeyDescription.typeName(algorithm: key.algorithm, publicOpenssh: key.publicOpenssh)
        return type.isEmpty ? "Type unknown" : "Type \(type)"
    }

    /// The card's line: the type, and whether it lives on a security key or has a
    /// certificate attached.
    static func keySubtitle(_ key: SshKeyRecord) -> String {
        var parts = [keyType(key)]
        if isSecurityKey(key) { parts.append("Security key") }
        if key.certificateOpenssh != nil { parts.append("Certificate") }
        return parts.joined(separator: " · ")
    }

    /// A FIDO2 key: the vault holds only a handle, and the token signs.
    static func isSecurityKey(_ key: SshKeyRecord) -> Bool {
        key.algorithm.hasPrefix("sk-") || key.publicOpenssh.hasPrefix("sk-")
    }

    /// The username, then what signs in: a key, a saved password, or a prompt.
    static func identitySubtitle(_ identity: IdentityRecord, keyLabel: String?) -> String {
        var parts = [identity.username]
        if let keyLabel { parts.append("key \(keyLabel)") }
        if identity.password != nil { parts.append("password") }
        if keyLabel == nil && identity.password == nil { parts.append("asks when connecting") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// "SHA256:q3Xc2pVu9k1L…", short enough for the right of a list row.
    static func shortFingerprint(_ fingerprint: String) -> String {
        fingerprint.count > 20 ? String(fingerprint.prefix(19)) + "…" : fingerprint
    }

    /// "No hosts", "1 host", "3 hosts".
    static func hostCountText(_ count: Int) -> String {
        switch count {
        case 0: "No hosts"
        case 1: "1 host"
        default: "\(count) hosts"
        }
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
