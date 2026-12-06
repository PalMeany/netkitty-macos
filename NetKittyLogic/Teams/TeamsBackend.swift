import Foundation

/// The vault list and where each item lives. The core in the app; a fake in tests.
protocol VaultDirectory: AnyObject {
    func listVaults() throws -> [VaultRecord]
    func setDefaultVault(vaultId: String?) throws
    func itemVault(itemId: String) throws -> String?
}

/// What teams, shared hosts and shared terminals need from the core. The core in the app;
/// a fake in tests, so that nothing here needs a server.
protocol TeamsBackend: VaultDirectory, Sendable {
    func listTeams() async throws -> [TeamRecord]
    func createTeam(name: String) async throws -> TeamRecord
    func inviteToTeam(teamId: String, email: String, role: TeamRoleKind) async throws -> String
    func acceptTeamInvite(link: String) async throws -> String
    func listTeamMembers(teamId: String) async throws -> [TeamMemberRecord]
    func listTeamInvites(teamId: String) async throws -> [TeamInviteRecord]
    func revokeTeamInvite(teamId: String, inviteId: String) async throws
    func setTeamRole(teamId: String, accountId: String, role: TeamRoleKind) async throws
    func removeTeamMember(teamId: String, accountId: String) async throws -> UInt64
    func leaveTeam(teamId: String) async throws
    func deleteTeam(teamId: String) async throws
    func syncTeams() async throws -> TeamSyncSummary
    func shareHost(hostId: String, teamId: String, withCredentials: Bool) async throws -> SharedHostRecord
    /// `startMultiplayer`, typed as the session protocol so that tests can fake it.
    func startShare(options: TerminalShareOptions, delegate: MultiplayerDelegate) async throws
        -> MultiplayerSessionProtocol
    /// `joinMultiplayerLink`, typed the same way.
    func joinShare(link: String, delegate: MultiplayerDelegate) async throws -> MultiplayerSessionProtocol
    /// `joinMultiplayerShare`: a share a team member offered this account.
    func joinShare(shareId: String, delegate: MultiplayerDelegate) async throws -> MultiplayerSessionProtocol
    /// Shares this account owns or was offered.
    func listTerminalShares() async throws -> [OfferedTerminalShare]
}

extension NetKittyCore: TeamsBackend {
    func startShare(options: TerminalShareOptions, delegate: MultiplayerDelegate) async throws
        -> MultiplayerSessionProtocol
    {
        try await startMultiplayer(options: options, delegate: delegate)
    }

    func joinShare(link: String, delegate: MultiplayerDelegate) async throws -> MultiplayerSessionProtocol {
        try await joinMultiplayerLink(link: link, delegate: delegate)
    }

    func joinShare(shareId: String, delegate: MultiplayerDelegate) async throws -> MultiplayerSessionProtocol {
        try await joinMultiplayerShare(shareId: shareId, delegate: delegate)
    }
}

/// How a server that has no teams answers, and what the app says about it.
enum TeamsSupport {
    static let unsupportedMessage =
        "This server doesn’t support teams yet. Teams, shared hosts and shared sessions need "
        + "a NetKitty server with teams turned on."

    static let sessionsUnsupportedMessage =
        "This server doesn’t support shared sessions yet. They need a NetKitty server with "
        + "teams turned on."

    /// A route the server does not have. A missing team inside a server that has teams says
    /// `not_found` too, so only a probe (listing teams) may read it this way.
    static func isUnsupported(_ error: Error) -> Bool {
        guard case .Server(let status, _, _, _)? = error as? CoreError else { return false }
        return status == 404 || status == 405 || status == 501
    }

    /// A failed sync that `syncTeams` fixes: the server rotated a team key.
    static let staleKeyCode = "stale_key"
}

extension TeamRoleKind: CaseIterable {
    public static var allCases: [TeamRoleKind] { [.owner, .admin, .member, .readOnly] }

    /// Roles an invite or a change may give. Owner is never given: the creator keeps it.
    static var assignable: [TeamRoleKind] { [.admin, .member, .readOnly] }

    var title: String {
        switch self {
        case .owner: "Owner"
        case .admin: "Admin"
        case .member: "Member"
        case .readOnly: "Read only"
        }
    }

    var summary: String {
        switch self {
        case .owner: "Everything, including deleting the team."
        case .admin: "Edit items, invite and remove people."
        case .member: "Edit items in the team vault."
        case .readOnly: "See and connect to items, but not change them."
        }
    }

    var canManageMembers: Bool { self == .owner || self == .admin }
    var canWrite: Bool { self != .readOnly }

    /// Whether someone with this role may change or remove a member who has `other`. An
    /// admin manages members and read-only people; the owner manages everyone but itself.
    func canManage(_ other: TeamRoleKind) -> Bool {
        switch self {
        case .owner: other != .owner
        case .admin: other == .member || other == .readOnly
        case .member, .readOnly: false
        }
    }
}

/// One `team_id: reason` line from `TeamSyncSummary.refused`, as the warning shows it.
struct TeamRefusal: Equatable, Identifiable {
    let teamId: String
    let reason: String
    var id: String { teamId + "|" + reason }

    init(_ line: String) {
        if let colon = line.firstIndex(of: ":") {
            teamId = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            reason = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        } else {
            teamId = ""
            reason = line.trimmingCharacters(in: .whitespaces)
        }
    }
}

/// Links people paste. They hold a secret in the fragment, so nothing here logs them, and
/// the UI never shows more of one than it has to.
enum ShareLink {
    enum Kind: Equatable { case teamInvite, terminalShare }

    /// What a pasted link is, from its path. Only the shape is checked; the core checks
    /// the rest.
    static func kind(of text: String) -> Kind? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let hash = trimmed.firstIndex(of: "#"), trimmed.index(after: hash) < trimmed.endIndex else {
            return nil
        }
        let path = trimmed[..<hash]
        if path.hasSuffix("/team-invite") { return .teamInvite }
        if path.hasSuffix("/terminal-share") { return .terminalShare }
        return nil
    }

    /// The link with its fragment hidden, for a label.
    static func redacted(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let hash = trimmed.firstIndex(of: "#") else { return trimmed }
        return String(trimmed[...hash]) + "…"
    }
}
