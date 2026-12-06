import Foundation

/// Where a personal host was shared to. The core records each copy under `shared_copies`
/// in the host's extra fields when it shares it.
struct SharedCopy: Equatable {
    let vaultId: String
    let itemId: String
}

extension HostRecord {
    static let sharedCopiesKey = "shared_copies"

    /// The team copies of this host, oldest first.
    var sharedCopies: [SharedCopy] {
        guard let data = extraJson.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let copies = object[Self.sharedCopiesKey] as? [[String: Any]]
        else { return [] }
        return copies.compactMap { copy in
            guard let vault = copy["vault_id"] as? String, let item = copy["item_id"] as? String,
                !vault.isEmpty, !item.isEmpty
            else { return nil }
            return SharedCopy(vaultId: vault, itemId: item)
        }
    }
}

extension VaultModel {
    /// What the team badge on a host card says, or nil for a host shared with no team.
    /// It names the teams a personal host was shared to, as long as their vaults are on
    /// this device. Hosts in a team vault need none: the switcher already says whose they are.
    func teamBadge(for host: HostRecord) -> String? {
        guard hasTeamVaults else { return nil }
        var seen = Set<String>()
        let teams = host.sharedCopies.compactMap { copy in
            vaults.first { $0.id == copy.vaultId && $0.role != "owner" }.map(title(of:))
        }
        .filter { seen.insert($0).inserted }
        guard let first = teams.first else { return nil }
        return teams.count == 1 ? first : "\(first) +\(teams.count - 1)"
    }
}
