import XCTest

@testable import NetKittyLogic

@MainActor
final class VaultSwitcherTests: XCTestCase {
    private func vault(_ id: String, _ name: String?, role: String) -> VaultRecord {
        VaultRecord(id: id, name: name, role: role, writable: role != "viewer", isDefault: false)
    }

    /// A real vault with two hosts and a key, and a fake vault list that puts one host in
    /// a team vault.
    private func appWithTeams() async throws -> (AppModel, FakeTeamsBackend, personal: String, team: String) {
        let app = try makeTestApp()
        try await app.createLocalVault()
        var personal = HostRecord.draft()
        personal.label = "home"
        personal.address = "192.0.2.1"
        let personalId = try app.vault.save(personal)
        var team = HostRecord.draft()
        team.label = "ops-db"
        team.address = "192.0.2.2"
        let teamId = try app.vault.save(team)
        XCTAssertFalse(app.vault.hasTeamVaults, "one vault: nothing to choose")

        let fake = FakeTeamsBackend()
        fake.vaults = [vault("p", nil, role: "owner"), vault("ops", "Ops", role: "editor"), vault("audit", "Audit", role: "viewer")]
        fake.itemVaults = [personalId: "p", teamId: "ops"]
        app.vault.directory = fake
        app.vault.reloadVaults()
        return (app, fake, personalId, teamId)
    }

    func testOneVaultShowsEverythingAndNeedsNoSwitcher() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        var host = HostRecord.draft()
        host.label = "solo"
        host.address = "192.0.2.9"
        try app.vault.save(host)
        XCTAssertEqual(app.vault.vaults.count, 1, "the real core lists the personal vault")
        XCTAssertFalse(app.vault.hasTeamVaults)
        XCTAssertNil(app.vault.selectedVaultId)
        XCTAssertEqual(app.vault.hosts.map(\.label), ["solo"])
        XCTAssertFalse(app.vault.isViewReadOnly)
    }

    func testSwitchingFiltersTheScreensAndMovesWhereNewItemsGo() async throws {
        let (app, fake, personalId, teamId) = try await appWithTeams()
        XCTAssertTrue(app.vault.hasTeamVaults)
        XCTAssertEqual(app.vault.vaults.map { app.vault.title(of: $0) }, ["Personal", "Audit", "Ops"])
        XCTAssertEqual(app.vault.selectedVaultId, "p", "the personal vault comes first")
        XCTAssertEqual(app.vault.hosts.map(\.itemId), [personalId])

        try app.vault.selectVault("ops")
        XCTAssertEqual(app.vault.hosts.map(\.itemId), [teamId])
        XCTAssertEqual(fake.defaultVault, "ops", "new items go to the vault in view")
        XCTAssertFalse(app.vault.isViewReadOnly)
        // Lookups still reach the other vault, so references and open sessions resolve.
        XCTAssertEqual(app.vault.host(personalId)?.label, "home")

        try app.vault.selectVault("p")
        XCTAssertNil(fake.defaultVault, "the personal vault is the core's own default")
    }

    func testReadOnlyVaultIsMarkedAndKeepsNewItemsPersonal() async throws {
        let (app, fake, _, _) = try await appWithTeams()
        try app.vault.selectVault("ops")
        try app.vault.selectVault("audit")
        XCTAssertTrue(app.vault.isViewReadOnly)
        XCTAssertTrue(app.vault.hosts.isEmpty)
        XCTAssertNil(fake.defaultVault, "a read-only vault can't take new items")
    }

    func testTheChoiceSurvivesAReloadAndALaunch() async throws {
        let (app, fake, _, teamId) = try await appWithTeams()
        try app.vault.selectVault("ops")
        try app.vault.reload()
        XCTAssertEqual(app.vault.hosts.map(\.itemId), [teamId])

        // A new run: the core's default is back to personal, and the preference brings
        // the view and the default back.
        fake.defaultVault = nil
        app.vault.clear()
        let fresh = VaultModel()
        fresh.core = app.core
        fresh.directory = fake
        fresh.preferences = app.environment.defaults
        try fresh.reload()
        XCTAssertEqual(fresh.selectedVaultId, "ops")
        XCTAssertEqual(fake.defaultVault, "ops")
    }

    func testAVaultThatLeftFallsBackToPersonal() async throws {
        let (app, fake, personalId, _) = try await appWithTeams()
        try app.vault.selectVault("ops")
        fake.vaults.removeAll { $0.id == "ops" }
        fake.itemVaults = [personalId: "p"]
        app.vault.reloadVaults()
        XCTAssertEqual(app.vault.selectedVaultId, "p")
        XCTAssertEqual(app.vault.hosts.count, 2, "an item whose vault is unknown shows with personal")
    }

    func testSharedHostsCarryTheirTeamsName() async throws {
        let (app, _, personalId, _) = try await appWithTeams()
        var host = try XCTUnwrap(app.vault.host(personalId))
        XCTAssertNil(app.vault.teamBadge(for: host))
        host.extraJson = #"{"shared_copies":[{"vault_id":"ops","item_id":"x"},{"vault_id":"gone","item_id":"y"}]}"#
        XCTAssertEqual(host.sharedCopies, [SharedCopy(vaultId: "ops", itemId: "x"), SharedCopy(vaultId: "gone", itemId: "y")])
        XCTAssertEqual(app.vault.teamBadge(for: host), "Ops", "a vault no longer here is left out")
        host.extraJson = #"{"shared_copies":[{"vault_id":"ops","item_id":"x"},{"vault_id":"audit","item_id":"y"}]}"#
        XCTAssertEqual(app.vault.teamBadge(for: host), "Ops +1")
        host.extraJson = #"{"shared_copies":"nonsense"}"#
        XCTAssertEqual(host.sharedCopies, [])
    }
}

@MainActor
final class TeamsModelTests: XCTestCase {
    private func model(signedIn: Bool = true) -> (TeamsModel, FakeTeamsBackend) {
        let fake = FakeTeamsBackend()
        let teams = TeamsModel()
        teams.backend = fake
        teams.isSignedIn = { signedIn }
        return (teams, fake)
    }

    private func team(_ id: String, _ name: String?, role: TeamRoleKind, pending: Bool = false) -> TeamRecord {
        TeamRecord(id: id, vaultId: "v-\(id)", name: name, role: role, pending: pending, keyEpoch: 1, rotationDue: false)
    }

    private func member(_ id: String, role: TeamRoleKind, verified: Bool = true, pending: Bool = false) -> TeamMemberRecord {
        TeamMemberRecord(
            accountId: id, email: "\(id)@example.com", role: role, pending: pending, publicKey: "pk", verified: verified)
    }

    func testALocalVaultIsAskedToSignIn() async {
        let (teams, fake) = model(signedIn: false)
        await teams.didUnlock()
        XCTAssertEqual(teams.availability, .signedOut)
        XCTAssertEqual(teams.unavailableMessage?.hasPrefix("Sign in to use teams"), true)
        XCTAssertEqual(fake.calls, [], "nothing goes to a server without an account")
        do {
            _ = try await teams.create(name: "Ops")
            XCTFail("no team without an account")
        } catch {}
    }

    func testAServerWithoutTeamsSaysSoAndStopsSyncingTeams() async {
        let (teams, fake) = model()
        fake.serverError = CoreError.Server(status: 404, code: "not_found", message: "not found", retryAfterSecs: nil)
        await teams.didUnlock()
        XCTAssertEqual(teams.availability, .unsupported)
        XCTAssertEqual(teams.unavailableMessage, TeamsSupport.unsupportedMessage)
        let before = fake.calls.count
        await teams.sync()
        XCTAssertEqual(fake.calls.count, before, "no team sync against a server that has none")
    }

    func testOtherFailuresAreNotMistakenForNoSupport() async {
        let (teams, fake) = model()
        fake.serverError = CoreError.Network(reason: "offline")
        await teams.refresh()
        guard case .failed(let message) = teams.availability else { return XCTFail("\(teams.availability)") }
        XCTAssertTrue(message.contains("offline"))
        XCTAssertFalse(TeamsSupport.isUnsupported(CoreError.NotFound))
        XCTAssertTrue(TeamsSupport.isUnsupported(CoreError.Server(status: 405, code: "x", message: "", retryAfterSecs: nil)))
    }

    func testUnlockSyncsListsAndKeepsRefusalsVisible() async {
        let (teams, fake) = model()
        fake.teams = [team("b", "Backend", role: .member), team("a", "Audit", role: .readOnly)]
        fake.syncSummary.refused = ["b: the key proof did not match", "odd line"]
        var reloads = 0
        teams.onVaultsChanged = { reloads += 1 }
        await teams.didUnlock()
        XCTAssertEqual(teams.availability, .available)
        XCTAssertEqual(fake.calls.prefix(2), ["syncTeams", "listTeams"])
        XCTAssertEqual(teams.teams.map(\.id), ["a", "b"], "sorted by name")
        XCTAssertEqual(teams.refusals.map(\.teamId), ["b", ""])
        XCTAssertEqual(teams.refusals.first?.reason, "the key proof did not match")
        XCTAssertEqual(teams.teamName(for: teams.refusals[0]), "Backend")
        XCTAssertEqual(reloads, 1)

        fake.syncSummary.refused = []
        await teams.sync()
        XCTAssertTrue(teams.refusals.isEmpty, "a clean team sync clears them")
        teams.reset()
    }

    func testRolesDecideWhoManagesWhom() {
        XCTAssertTrue(TeamRoleKind.owner.canManage(.admin))
        XCTAssertFalse(TeamRoleKind.owner.canManage(.owner))
        XCTAssertTrue(TeamRoleKind.admin.canManage(.member))
        XCTAssertTrue(TeamRoleKind.admin.canManage(.readOnly))
        XCTAssertFalse(TeamRoleKind.admin.canManage(.admin))
        XCTAssertFalse(TeamRoleKind.member.canManage(.readOnly))
        XCTAssertFalse(TeamRoleKind.assignable.contains(.owner))
        XCTAssertFalse(TeamRoleKind.readOnly.canWrite)
    }

    func testInviteChecksTheAddressAndRoleAndReturnsTheLink() async throws {
        let (teams, fake) = model()
        fake.teams = [team("t1", "Ops", role: .admin)]
        await teams.refresh()
        let link = try await teams.invite(teamId: "t1", email: "  Ann@Example.com ", role: .member)
        XCTAssertEqual(ShareLink.kind(of: link), .teamInvite)
        XCTAssertEqual(fake.calls.last, "invite t1 Ann@Example.com Member")
        do {
            _ = try await teams.invite(teamId: "t1", email: "nobody", role: .member)
            XCTFail("not an address")
        } catch {}
        do {
            _ = try await teams.invite(teamId: "t1", email: "b@example.com", role: .owner)
            XCTFail("a team has one owner")
        } catch {}
    }

    func testAcceptTakesOnlyAnInviteLinkThenSyncs() async throws {
        let (teams, fake) = model()
        do {
            try await teams.accept(link: "https://sync.example/terminal-share#a.b.c")
            XCTFail("a session link is not an invite")
        } catch {}
        XCTAssertEqual(fake.calls, [])
        try await teams.accept(link: " https://sync.example/team-invite#t.tok.sec\n")
        XCTAssertEqual(fake.calls, ["accept", "syncTeams", "listTeams"])
    }

    func testMemberChangesFollowTheRole() async throws {
        let (teams, fake) = model()
        fake.teams = [team("t1", "Ops", role: .admin), team("t2", "Mine", role: .owner)]
        await teams.refresh()
        let admin = member("x", role: .admin)
        let reader = member("r", role: .readOnly)
        do {
            try await teams.setRole(teamId: "t1", member: admin, to: .member)
            XCTFail("an admin can't change another admin")
        } catch {}
        do {
            try await teams.setRole(teamId: "t1", member: reader, to: .admin)
            XCTFail("an admin can't make admins")
        } catch {}
        try await teams.setRole(teamId: "t1", member: reader, to: .member)
        XCTAssertEqual(fake.calls.last, "role r Member")
        let epoch = try await teams.remove(teamId: "t2", member: admin)
        XCTAssertEqual(epoch, 2)
        do {
            try await teams.leave(teamId: "t2")
            XCTFail("the owner deletes instead")
        } catch {}
        do {
            try await teams.delete(teamId: "t1")
            XCTFail("only the owner deletes")
        } catch {}
        try await teams.leave(teamId: "t1")
        XCTAssertEqual(teams.teams.map(\.id), ["t2"])
        try await teams.delete(teamId: "t2")
        XCTAssertTrue(teams.teams.isEmpty)
    }

    func testShareHostNeedsATeamThatCanWrite() async throws {
        let (teams, fake) = model()
        fake.teams = [
            team("w", "Ops", role: .member), team("r", "Audit", role: .readOnly), team("p", nil, role: .member, pending: true),
        ]
        await teams.refresh()
        XCTAssertEqual(teams.writableTeams.map(\.id), ["w"])
        XCTAssertEqual(teams.displayName(of: fake.teams[2]), "Invited team")
        try await teams.share(hostId: "h1", teamId: "w", withCredentials: false)
        XCTAssertEqual(fake.calls.last, "share h1 w false")
        do {
            try await teams.share(hostId: "h1", teamId: "r", withCredentials: true)
            XCTFail("read-only")
        } catch {}
    }

    func testMembersComeOwnerFirst() async throws {
        let (teams, fake) = model()
        fake.members["t"] = [member("z", role: .member), member("a", role: .readOnly), member("o", role: .owner)]
        let listed = try await teams.members(of: "t")
        XCTAssertEqual(listed.map(\.accountId), ["o", "z", "a"])
        XCTAssertEqual(member("p", role: .member, pending: true).stateLine.hasPrefix("Waiting"), true)
        XCTAssertEqual(member("u", role: .member, verified: false).stateLine, "Key not verified")
    }

    func testStaleKeyFailureAsksForTeamSync() {
        let center = SyncCenter(defaults: MemoryPreferences())
        var asked = 0
        center.onStaleKey = { asked += 1 }
        center.fail(code: "network", message: "offline")
        XCTAssertEqual(asked, 0)
        center.fail(code: TeamsSupport.staleKeyCode, message: "stale")
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(
            SyncFailure.code(of: CoreError.Server(status: 409, code: "stale_key", message: "", retryAfterSecs: nil)),
            "stale_key")
    }

    func testLinksAreRecognisedAndRedacted() {
        XCTAssertEqual(ShareLink.kind(of: "https://a.example/team-invite#t.k.s"), .teamInvite)
        XCTAssertEqual(ShareLink.kind(of: "https://a.example/terminal-share#s.j.k"), .terminalShare)
        XCTAssertNil(ShareLink.kind(of: "https://a.example/terminal-share#"))
        XCTAssertNil(ShareLink.kind(of: "https://a.example/other#x"))
        XCTAssertEqual(ShareLink.redacted("https://a.example/team-invite#secret"), "https://a.example/team-invite#…")
    }
}
