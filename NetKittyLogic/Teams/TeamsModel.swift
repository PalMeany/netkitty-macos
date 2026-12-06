import Foundation
import Observation

/// Teams for the signed-in account: the list, team sync, and what the Teams page does. The
/// core does the cryptography; this keeps what the UI shows and when team sync runs.
@MainActor
@Observable
final class TeamsModel {
    enum Availability: Equatable {
        /// Not asked yet, or locked.
        case unknown
        /// A local vault with no account. Teams need one.
        case signedOut
        case checking
        case available
        /// The server has no teams routes, as before teams were added to it.
        case unsupported
        /// The last try failed for another reason, such as no network.
        case failed(String)
    }

    private(set) var availability: Availability = .unknown
    private(set) var teams: [TeamRecord] = []
    /// What the last team sync refused. These can mean the server is misbehaving, so they
    /// stay until a sync comes back clean or the user dismisses them.
    private(set) var refusals: [TeamRefusal] = []
    private(set) var isSyncing = false
    private(set) var lastSyncError: String?

    @ObservationIgnored var backend: TeamsBackend?
    /// True while this device has an account on a server.
    @ObservationIgnored var isSignedIn: () -> Bool = { false }
    /// Team sync changed what vaults or items are here, so the vault reloads.
    @ObservationIgnored var onVaultsChanged: (() -> Void)?
    /// How often team sync runs while signed in and unlocked.
    @ObservationIgnored var interval: Duration = .seconds(180)
    @ObservationIgnored private var ticker: Task<Void, Never>?

    var isAvailable: Bool { availability == .available }

    /// The page's line when teams can't be used, or nil when they can.
    var unavailableMessage: String? {
        switch availability {
        case .signedOut: "Sign in to use teams. Teams share a vault between accounts on the same server."
        case .unsupported: TeamsSupport.unsupportedMessage
        case .failed(let message): message
        case .unknown, .checking, .available: nil
        }
    }

    func team(_ id: String) -> TeamRecord? { teams.first { $0.id == id } }

    /// Teams whose vault this account may write, for Share to Team.
    var writableTeams: [TeamRecord] { teams.filter { $0.role.canWrite && !$0.pending } }

    func displayName(of team: TeamRecord) -> String {
        let name = team.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? (team.pending ? "Invited team" : "Team") : name
    }

    // MARK: Lifecycle

    /// After unlocking: team sync, the list, and the timer. Nothing for a local vault.
    func didUnlock() async {
        guard isSignedIn() else {
            reset()
            availability = .signedOut
            return
        }
        await sync()
        await refresh()
        startTicker()
    }

    /// Locked, signed out or the vault removed: forget what the account had.
    func reset() {
        ticker?.cancel()
        ticker = nil
        availability = .unknown
        teams = []
        isSyncing = false
        lastSyncError = nil
    }

    private func startTicker() {
        ticker?.cancel()
        guard isAvailable else { return }
        let interval = self.interval
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self else { return }
                await self.sync()
            }
        }
    }

    // MARK: Reading

    /// Lists the teams, which is also how a server without teams is noticed.
    func refresh() async {
        guard let backend else { return }
        guard isSignedIn() else {
            availability = .signedOut
            teams = []
            return
        }
        if availability != .available { availability = .checking }
        do {
            teams = try await backend.listTeams().sorted {
                displayName(of: $0).localizedStandardCompare(displayName(of: $1)) == .orderedAscending
            }
            availability = .available
        } catch {
            teams = []
            availability = TeamsSupport.isUnsupported(error) ? .unsupported : .failed(error.displayMessage)
        }
    }

    /// Team sync: new keys, rotations, confirming members. On unlock, on a timer, and when
    /// item sync says a team key is stale. A server without teams is left alone.
    func sync() async {
        guard let backend, isSignedIn(), !isSyncing, availability != .unsupported else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            let summary = try await backend.syncTeams()
            lastSyncError = nil
            record(summary)
            if summary.keysTaken + summary.rekeyed + summary.removedVaults + summary.rotated > 0 {
                await refresh()
            }
            onVaultsChanged?()
        } catch {
            if TeamsSupport.isUnsupported(error) {
                availability = .unsupported
                ticker?.cancel()
                ticker = nil
            } else if !error.isRateLimited {
                lastSyncError = error.displayMessage
            }
        }
    }

    func record(_ summary: TeamSyncSummary) {
        refusals = summary.refused.map(TeamRefusal.init)
    }

    func dismissRefusals() {
        refusals = []
    }

    /// The team a refusal names, as the user knows it.
    func teamName(for refusal: TeamRefusal) -> String {
        team(refusal.teamId).map(displayName(of:)) ?? "A team"
    }

    // MARK: Teams

    @discardableResult
    func create(name: String) async throws -> TeamRecord {
        let backend = try requireBackend()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CoreError.InvalidInput(reason: "a team needs a name") }
        let team = try await backend.createTeam(name: trimmed)
        await refresh()
        onVaultsChanged?()
        return team
    }

    /// Returns the invite link, which the user hands over themselves.
    func invite(teamId: String, email: String, role: TeamRoleKind) async throws -> String {
        let backend = try requireBackend()
        let cleaned = AccountEmail.cleaned(email)
        guard cleaned.contains("@") else { throw CoreError.InvalidInput(reason: "enter an email address") }
        guard role != .owner else { throw CoreError.InvalidInput(reason: "a team has one owner") }
        return try await backend.inviteToTeam(teamId: teamId, email: cleaned, role: role)
    }

    /// Accepts a pasted invite link. The team stays pending until an admin's device hands
    /// over the key, which a later team sync brings.
    @discardableResult
    func accept(link: String) async throws -> String {
        let backend = try requireBackend()
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ShareLink.kind(of: trimmed) == .teamInvite else {
            throw CoreError.InvalidInput(reason: "that is not a team invite link")
        }
        let teamId = try await backend.acceptTeamInvite(link: trimmed)
        await sync()
        await refresh()
        return teamId
    }

    func members(of teamId: String) async throws -> [TeamMemberRecord] {
        try await requireBackend().listTeamMembers(teamId: teamId).sorted(by: TeamsModel.memberOrder)
    }

    func invites(of teamId: String) async throws -> [TeamInviteRecord] {
        try await requireBackend().listTeamInvites(teamId: teamId)
    }

    func revokeInvite(teamId: String, inviteId: String) async throws {
        try await requireBackend().revokeTeamInvite(teamId: teamId, inviteId: inviteId)
    }

    func setRole(teamId: String, member: TeamMemberRecord, to role: TeamRoleKind) async throws {
        guard let mine = team(teamId)?.role, mine.canManage(member.role), mine.canManage(role) else {
            throw CoreError.InvalidInput(reason: "your role can’t make that change")
        }
        try await requireBackend().setTeamRole(teamId: teamId, accountId: member.accountId, role: role)
    }

    /// Removes a member. The team key rotates, so what is written from now on is out of
    /// their reach; what they already synced stays with them.
    @discardableResult
    func remove(teamId: String, member: TeamMemberRecord) async throws -> UInt64 {
        guard let mine = team(teamId)?.role, mine.canManage(member.role) else {
            throw CoreError.InvalidInput(reason: "your role can’t remove that member")
        }
        let epoch = try await requireBackend().removeTeamMember(teamId: teamId, accountId: member.accountId)
        onVaultsChanged?()
        return epoch
    }

    func leave(teamId: String) async throws {
        guard team(teamId)?.role != .owner else {
            throw CoreError.InvalidInput(reason: "the owner can’t leave; delete the team instead")
        }
        try await requireBackend().leaveTeam(teamId: teamId)
        await refresh()
        onVaultsChanged?()
    }

    func delete(teamId: String) async throws {
        guard team(teamId)?.role == .owner else {
            throw CoreError.InvalidInput(reason: "only the owner can delete a team")
        }
        try await requireBackend().deleteTeam(teamId: teamId)
        await refresh()
        onVaultsChanged?()
    }

    /// Copies a host into a team's vault. Without credentials only the username goes.
    @discardableResult
    func share(hostId: String, teamId: String, withCredentials: Bool) async throws -> SharedHostRecord {
        guard let team = team(teamId), team.role.canWrite, !team.pending else {
            throw CoreError.InvalidInput(reason: "you can’t add hosts to that team")
        }
        let shared = try await requireBackend().shareHost(
            hostId: hostId, teamId: teamId, withCredentials: withCredentials)
        onVaultsChanged?()
        return shared
    }

    private func requireBackend() throws -> TeamsBackend {
        guard let backend else { throw CoreError.NotInitialized }
        guard isSignedIn() else { throw CoreError.NotSignedIn }
        return backend
    }

    /// Owner first, then by role, then by email.
    private static func memberOrder(_ a: TeamMemberRecord, _ b: TeamMemberRecord) -> Bool {
        let rank: (TeamRoleKind) -> Int = { TeamRoleKind.allCases.firstIndex(of: $0) ?? 9 }
        if rank(a.role) != rank(b.role) { return rank(a.role) < rank(b.role) }
        return a.email.localizedStandardCompare(b.email) == .orderedAscending
    }
}

/// What the Teams page says about a member, beyond the role.
extension TeamMemberRecord {
    var stateLine: String {
        if pending { return "Waiting for an admin’s device to hand over the key" }
        return verified ? "Key verified" : "Key not verified"
    }
}
