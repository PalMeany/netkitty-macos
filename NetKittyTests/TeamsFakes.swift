import Foundation
import XCTest

@testable import NetKittyLogic

/// A server's worth of teams in memory, for the models' tests. Nothing reaches a network.
final class FakeTeamsBackend: TeamsBackend, @unchecked Sendable {
    private let lock = NSLock()
    var teams: [TeamRecord] = []
    var members: [String: [TeamMemberRecord]] = [:]
    var vaults: [VaultRecord] = []
    var itemVaults: [String: String] = [:]
    var defaultVault: String?
    var syncSummary = TeamSyncSummary(
        confirmed: 0, keysTaken: 0, rekeyed: 0, rotated: 0, removedVaults: 0, refused: [])
    /// Thrown by every call that reaches the server, when set.
    var serverError: Error?
    var calls: [String] = []
    var session = FakeMultiplayerSession()
    var delegate: MultiplayerDelegate?
    var lastOptions: TerminalShareOptions?

    private func note(_ call: String) throws {
        lock.withLock { calls.append(call) }
        if let serverError { throw serverError }
    }

    func listVaults() throws -> [VaultRecord] {
        vaults.map { vault in
            var vault = vault
            vault.isDefault = vault.id == (defaultVault ?? vaults.first { $0.role == "owner" }?.id)
            return vault
        }
    }

    func setDefaultVault(vaultId: String?) throws {
        if let vaultId, vaults.first(where: { $0.id == vaultId })?.writable == false {
            throw CoreError.ReadOnly
        }
        defaultVault = vaultId
    }

    func itemVault(itemId: String) throws -> String? { itemVaults[itemId] }

    func listTeams() async throws -> [TeamRecord] {
        try note("listTeams")
        return teams
    }

    func createTeam(name: String) async throws -> TeamRecord {
        try note("createTeam \(name)")
        let team = TeamRecord(
            id: "t\(teams.count + 1)", vaultId: "v\(teams.count + 1)", name: name, role: .owner,
            pending: false, keyEpoch: 1, rotationDue: false)
        teams.append(team)
        return team
    }

    func inviteToTeam(teamId: String, email: String, role: TeamRoleKind) async throws -> String {
        try note("invite \(teamId) \(email) \(role.title)")
        return "https://sync.example/team-invite#\(teamId).token.secret"
    }

    func acceptTeamInvite(link: String) async throws -> String {
        try note("accept")
        return "t9"
    }

    func listTeamMembers(teamId: String) async throws -> [TeamMemberRecord] {
        try note("members \(teamId)")
        return members[teamId] ?? []
    }

    func listTeamInvites(teamId: String) async throws -> [TeamInviteRecord] {
        try note("invites \(teamId)")
        return []
    }

    func revokeTeamInvite(teamId: String, inviteId: String) async throws {
        try note("revoke \(inviteId)")
    }

    func setTeamRole(teamId: String, accountId: String, role: TeamRoleKind) async throws {
        try note("role \(accountId) \(role.title)")
    }

    func removeTeamMember(teamId: String, accountId: String) async throws -> UInt64 {
        try note("remove \(accountId)")
        return 2
    }

    func leaveTeam(teamId: String) async throws {
        try note("leave \(teamId)")
        teams.removeAll { $0.id == teamId }
    }

    func deleteTeam(teamId: String) async throws {
        try note("delete \(teamId)")
        teams.removeAll { $0.id == teamId }
    }

    func syncTeams() async throws -> TeamSyncSummary {
        try note("syncTeams")
        return syncSummary
    }

    func shareHost(hostId: String, teamId: String, withCredentials: Bool) async throws -> SharedHostRecord {
        try note("share \(hostId) \(teamId) \(withCredentials)")
        return SharedHostRecord(hostId: "copy", identityId: nil, sshKeyId: nil)
    }

    func startShare(options: TerminalShareOptions, delegate: MultiplayerDelegate) async throws
        -> MultiplayerSessionProtocol
    {
        try note("startShare")
        lastOptions = options
        self.delegate = delegate
        return session
    }

    func joinShare(link: String, delegate: MultiplayerDelegate) async throws -> MultiplayerSessionProtocol {
        try note("joinShare")
        self.delegate = delegate
        return session
    }

    var offered: [OfferedTerminalShare] = []

    func joinShare(shareId: String, delegate: MultiplayerDelegate) async throws -> MultiplayerSessionProtocol {
        try note("joinShare \(shareId)")
        self.delegate = delegate
        return session
    }

    func listTerminalShares() async throws -> [OfferedTerminalShare] {
        try note("listTerminalShares")
        return offered
    }
}

/// Records what a shared terminal was told.
final class FakeMultiplayerSession: MultiplayerSessionProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var output: [Data] = []
    private(set) var input: [Data] = []
    private(set) var sizes: [String] = []
    private(set) var canType: [String: Bool] = [:]
    private(set) var kicked: [String] = []
    private(set) var allowed: [Bool] = []
    private(set) var stopped = false
    var shareLink: String? = "https://sync.example/terminal-share#s1.join.key"

    func allowInput(allow: Bool) { lock.withLock { allowed.append(allow) } }
    func isOwner() -> Bool { true }
    func kick(participantId: String) { lock.withLock { kicked.append(participantId) } }
    func link() -> String? { shareLink }
    func resize(cols: UInt16, rows: UInt16) { lock.withLock { sizes.append("\(cols)x\(rows)") } }
    func sendInput(bytes: Data) { lock.withLock { input.append(bytes) } }
    func sendOutput(bytes: Data) { lock.withLock { output.append(bytes) } }
    func setCanType(participantId: String, canType: Bool) {
        lock.withLock { self.canType[participantId] = canType }
    }
    func shareId() -> String { "s1" }
    func stop() { lock.withLock { stopped = true } }
}

func participant(_ id: String, canType: Bool = false, owner: Bool = false) -> ParticipantRecord {
    ParticipantRecord(
        id: id, isOwner: owner, accountId: "a-\(id)", email: "\(id)@example.com", canType: canType)
}

/// Lets queued main-actor work run until `condition` holds, or fails after a second.
@MainActor
func settle(
    _ condition: @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line
) async {
    for _ in 0..<200 {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
    XCTFail("timed out", file: file, line: line)
}
