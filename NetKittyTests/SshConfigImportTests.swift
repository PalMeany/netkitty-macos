import XCTest

@testable import NetKittyLogic

@MainActor
final class SshConfigImportTests: XCTestCase {
    private let config = """
        Host *
          ServerAliveInterval 30
          IdentityFile ~/.ssh/id_shared

        Host bastion
          HostName 192.0.2.1
          User jump
          IdentityFile ~/.ssh/id_bastion

        Host db
          HostName 10.0.0.5
          Port 2222
          User postgres
          ProxyJump bastion
          LocalForward 15432 localhost:5432
          DynamicForward 1080
          SetEnv APP_ENV=prod
          ForwardAgent yes

        Host web web-alias
          HostName 192.0.2.10
          ProxyJump ops@192.0.2.99:2200
          ProxyCommand nc %h %p

        Host existing
          HostName 192.0.2.50
          User root

        Host *.internal
          User x

        Match host foo
          User y
        Include other
        """

    private let home = URL(fileURLWithPath: "/Users/me")

    /// The files the config names, as fixture strings. Nothing on disk is read.
    private var files: [String: String] {
        [
            "/Users/me/.ssh/id_shared": Fixtures.fixtureKey,
            "/Users/me/.ssh/id_shared-cert.pub": Fixtures.foreverCertificate,
            "/Users/me/.ssh/id_bastion": "-----BEGIN OPENSSH PRIVATE KEY-----\nbroken\n-----END OPENSSH PRIVATE KEY-----",
        ]
    }

    private func importer(_ app: AppModel) -> SshConfigImporter {
        let files = self.files
        return SshConfigImporter(vault: app.vault, home: home, localUser: "me") { url in
            guard let text = files[url.path] else { throw ChosenFile.Failure.missing(url.lastPathComponent) }
            return text
        }
    }

    private func vaultWithExistingHost() async throws -> AppModel {
        let app = try makeTestApp()
        try await app.createLocalVault()
        var identity = IdentityRecord.draft()
        identity.label = "root"
        identity.username = "root"
        let root = try app.vault.save(identity)
        var host = HostRecord.draft()
        host.label = "old"
        host.address = "192.0.2.50"
        host.identityId = root
        try app.vault.save(host)
        return app
    }

    func testReviewListsHostsMarksExistingAndPullsInJumps() async throws {
        let app = try await vaultWithExistingHost()
        let parse = parseSshConfig(contents: config)
        var review = SshConfigReview(parse, existing: importer(app).savedHosts(), localUser: "me")
        XCTAssertEqual(review.rows.map(\.id), ["bastion", "db", "web", "web-alias", "existing"])
        XCTAssertEqual(review.rows.filter(\.exists).map(\.id), ["existing"])
        XCTAssertEqual(review.chosen, ["bastion", "db", "web", "web-alias"])
        XCTAssertTrue(review.allChosen)
        XCTAssertGreaterThanOrEqual(review.skipped.count, 3)
        XCTAssertTrue(review.headline.hasPrefix("5 hosts, 1 already in your vault."))

        review.chooseAll(false)
        review.toggle("db")
        XCTAssertEqual(review.neededAsJumps, ["bastion"])
        XCTAssertEqual(review.plan.steps.map(\.id), ["bastion", "db"])

        let db = try XCTUnwrap(review.rows.first { $0.id == "db" }?.suggestion)
        XCTAssertEqual(SshConfigText.target(db), "postgres@10.0.0.5:2222")
        XCTAssertEqual(SshConfigText.jumps(db.jumpHosts), "via bastion")
        XCTAssertEqual(db.forwards.map(SshConfigText.forward), ["Local 15432 → localhost:5432", "SOCKS 1080"])
        XCTAssertEqual(SshConfigText.keys(db.identityFiles), "id_shared")
        let web = try XCTUnwrap(review.rows.first { $0.id == "web" }?.suggestion)
        XCTAssertEqual(SshConfigText.jumps(web.jumpHosts), "via ops@192.0.2.99:2200")
        XCTAssertEqual(SshConfigText.target(user: nil, address: "::1", port: 2200), "[::1]:2200")
    }

    func testJumpHostsComeFirstAndCyclesEnd() {
        func host(_ alias: String, via: [String]) -> SshConfigHostSuggestion {
            SshConfigHostSuggestion(
                alias: alias, line: 1, address: alias, port: 22, user: nil, identityFiles: [],
                jumpHosts: via.map { SshConfigJump(alias: $0, host: $0, port: 22, user: nil) },
                agentForwarding: false, forwards: [], env: [], notes: [])
        }
        let rows = [host("c", via: ["b"]), host("b", via: ["a"]), host("a", via: []), host("x", via: ["y"]), host("y", via: ["x"])]
            .map { SshConfigReview.Row(suggestion: $0, existingHostId: nil) }
        XCTAssertEqual(SshConfigImportPlan(rows: rows, chosen: ["c"]).steps.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(Set(SshConfigImportPlan(rows: rows, chosen: ["x"]).steps.map(\.id)), ["x", "y"])
    }

    func testImportMakesKeysIdentitiesJumpsHostsAndForwards() async throws {
        let app = try await vaultWithExistingHost()
        let importer = importer(app)
        let review = SshConfigReview(parseSshConfig(contents: config), existing: importer.savedHosts(), localUser: "me")
        let report = await importer.run(review.plan)

        XCTAssertEqual(report.hostsCreated, ["bastion", "db", "web"], "\(report)")
        XCTAssertEqual(report.hostsExisting, ["web-alias"])
        XCTAssertEqual(report.jumpHostsCreated, ["ops@192.0.2.99:2200"])
        XCTAssertEqual(report.keysImported, ["id_shared"])
        XCTAssertEqual(report.certificates, ["id_shared-cert.pub"])
        XCTAssertEqual(report.forwards.count, 2)
        XCTAssertEqual(report.problems.count, 1, "\(report.problems)")
        XCTAssertTrue(report.problems[0].hasPrefix("Key id_bastion could not be imported"))
        XCTAssertEqual(report.headline, "Imported 4 hosts.")

        let vault = app.vault
        let bastion = try XCTUnwrap(vault.hosts.first { $0.label == "bastion" })
        let db = try XCTUnwrap(vault.hosts.first { $0.label == "db" })
        XCTAssertEqual(db.address, "10.0.0.5")
        XCTAssertEqual(db.port, 2222)
        XCTAssertEqual(db.jumpHostIds, [bastion.itemId])
        XCTAssertTrue(db.agentForwarding)
        XCTAssertEqual(db.env.map(\.name), ["APP_ENV"])
        XCTAssertEqual(vault.resolvedIdentity(for: db)?.username, "postgres")
        let key = try XCTUnwrap(vault.sshKey(vault.resolvedIdentity(for: db)?.sshKeyId))
        XCTAssertEqual(key.label, "id_shared")
        XCTAssertNotNil(key.certificateOpenssh)
        XCTAssertEqual(vault.sshKeys.count, 1)

        let web = try XCTUnwrap(vault.hosts.first { $0.label == "web" })
        XCTAssertEqual(vault.resolvedIdentity(for: web)?.username, "me")
        XCTAssertTrue(web.notes?.contains("ProxyCommand") == true)
        let ops = try XCTUnwrap(vault.host(web.jumpHostIds.first ?? ""))
        XCTAssertEqual(ops.address, "192.0.2.99")
        XCTAssertEqual(ops.port, 2200)
        XCTAssertEqual(vault.resolvedIdentity(for: ops)?.username, "ops")

        let rules = vault.forwards.filter { $0.hostId == db.itemId }
        XCTAssertEqual(Set(rules.map(\.kind)), ["local", "dynamic"])
        let local = try XCTUnwrap(rules.first { $0.kind == "local" })
        XCTAssertEqual(local.bindPort, 15432)
        XCTAssertEqual(local.destAddress, "localhost")
        XCTAssertEqual(local.destPort, 5432)

        // A second import finds everything already there.
        let again = SshConfigReview(parseSshConfig(contents: config), existing: importer.savedHosts(), localUser: "me")
        XCTAssertTrue(again.chosen.isEmpty)
        var everything = again
        everything.chosen = Set(again.rows.map(\.id))
        let second = await importer.run(everything.plan)
        XCTAssertTrue(second.hostsCreated.isEmpty)
        XCTAssertEqual(second.headline, "Every host was already in your vault.")
        XCTAssertEqual(vault.hosts.count, 5)
    }
}
