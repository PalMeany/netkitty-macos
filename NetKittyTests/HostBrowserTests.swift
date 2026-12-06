import XCTest

@testable import NetKittyLogic

final class QuickConnectTests: XCTestCase {
    func testParsesTheCommonForms() {
        XCTAssertEqual(QuickConnectTarget.parse("example.com"), .init(username: nil, host: "example.com"))
        XCTAssertEqual(QuickConnectTarget.parse("root@10.0.0.5"), .init(username: "root", host: "10.0.0.5"))
        XCTAssertEqual(
            QuickConnectTarget.parse("deploy@web.example.com:2222"),
            .init(username: "deploy", host: "web.example.com", port: 2222))
        XCTAssertEqual(
            QuickConnectTarget.parse("ssh -p 2200 ubuntu@1.2.3.4"),
            .init(username: "ubuntu", host: "1.2.3.4", port: 2200))
        XCTAssertEqual(
            QuickConnectTarget.parse("ssh -l admin box.lan"),
            .init(username: "admin", host: "box.lan"))
        XCTAssertEqual(
            QuickConnectTarget.parse("me@[2001:db8::1]:22"), .init(username: "me", host: "2001:db8::1"))
        XCTAssertEqual(QuickConnectTarget.parse("localhost"), .init(username: nil, host: "localhost"))
    }

    func testSshCommandsWithKeysPortsAndBareNames() {
        XCTAssertEqual(
            QuickConnectTarget.parse("ssh root@203.0.113.19"), .init(username: "root", host: "203.0.113.19"))
        XCTAssertEqual(
            QuickConnectTarget.parse("ssh -i ~/.ssh/id_ed25519 -p 2222 deploy@box.lan"),
            .init(username: "deploy", host: "box.lan", port: 2222, keyPath: "~/.ssh/id_ed25519"))
        XCTAssertEqual(QuickConnectTarget.parse("ssh nas"), .init(username: nil, host: "nas"))
        XCTAssertEqual(QuickConnectTarget.parse("pi@nas"), nil)
        XCTAssertEqual(QuickConnectTarget.parse("pi@nas", allowsBareName: true), .init(username: "pi", host: "nas"))
        XCTAssertNil(QuickConnectTarget.parse("ssh -i"))
        XCTAssertNil(QuickConnectTarget.parse("ssh -L 80:a:80 host.com"))
        XCTAssertNil(QuickConnectTarget.parse("ssh -- -oProxyCommand=x"))
    }

    func testLabelAndDirectDetails() {
        let target = QuickConnectTarget(username: nil, host: "2001:db8::1", port: 2200)
        XCTAssertEqual(target.label, "[2001:db8::1]:2200")
        let direct = target.direct(defaultUser: "me", privateKey: nil)
        XCTAssertEqual(direct.username, "me")
        XCTAssertEqual(direct.port, 2200)
        XCTAssertNil(direct.password)
    }

    func testPlainSearchWordsAreNotAddresses() {
        XCTAssertNil(QuickConnectTarget.parse("web"))
        XCTAssertNil(QuickConnectTarget.parse("prod servers"))
        XCTAssertNil(QuickConnectTarget.parse("@host.com"))
        XCTAssertNil(QuickConnectTarget.parse("a@b.com:notaport"))
        XCTAssertNil(QuickConnectTarget.parse("ssh -o ProxyCommand=x host.com"))
        XCTAssertNil(QuickConnectTarget.parse("host.com;rm"))
        XCTAssertNil(QuickConnectTarget.parse(""))
    }
}

@MainActor
final class HostListingTests: XCTestCase {
    private var app: AppModel!

    override func setUp() async throws {
        app = try makeTestApp()
        try await app.createLocalVault()
    }

    @discardableResult
    private func host(_ label: String, group: String? = nil, tags: [String] = []) throws -> String {
        var record = HostRecord.draft(groupId: group)
        record.label = label
        record.address = "\(label).example.com"
        record.tags = tags
        return try app.vault.save(record)
    }

    private func group(_ name: String, parent: String? = nil) throws -> String {
        var record = GroupRecord.draft(parentId: parent)
        record.name = name
        return try app.vault.save(record)
    }

    func testTopLevelShowsGroupsAndUngroupedHosts() throws {
        let prod = try group("prod")
        let eu = try group("eu", parent: prod)
        try host("web", group: prod)
        try host("db", group: eu)
        try host("laptop")

        let top = app.vault.listing(in: nil, search: "")
        XCTAssertEqual(top.groups.map(\.name), ["prod"])
        XCTAssertEqual(top.hosts.map(\.label), ["laptop"])

        let inside = app.vault.listing(in: prod, search: "")
        XCTAssertEqual(inside.groups.map(\.name), ["eu"])
        XCTAssertEqual(inside.hosts.map(\.label), ["web"])
        XCTAssertEqual(app.vault.hostCount(inGroup: prod), 2)
        XCTAssertEqual(app.vault.groupPath(to: eu).map(\.name), ["prod", "eu"])
    }

    func testSearchAndTagsLookThroughTheSubtree() throws {
        let prod = try group("prod")
        try host("web-1", group: prod, tags: ["nginx"])
        try host("web-2", tags: ["nginx", "staging"])
        try host("db")

        let found = app.vault.listing(in: nil, search: "web")
        XCTAssertTrue(found.groups.isEmpty)
        XCTAssertEqual(found.hosts.map(\.label), ["web-1", "web-2"])

        let tagged = app.vault.listing(in: nil, search: "", tags: ["staging"])
        XCTAssertEqual(tagged.hosts.map(\.label), ["web-2"])
        XCTAssertEqual(app.vault.allTags, ["nginx", "staging"])

        let reversed = app.vault.listing(in: nil, search: "", sort: .nameDescending)
        XCTAssertEqual(reversed.hosts.map(\.label), ["web-2", "db"])
        XCTAssertEqual(
            app.vault.listing(in: nil, search: "web", sort: .nameDescending).hosts.map(\.label),
            ["web-2", "web-1"])
    }

    func testSubtitleShowsProtocolAndUser() throws {
        var identity = IdentityRecord.draft()
        identity.label = "ops"
        identity.username = "ubuntu"
        let identityId = try app.vault.save(identity)
        var record = HostRecord.draft()
        record.label = "box"
        record.address = "box.example.com"
        record.identityId = identityId
        try app.vault.save(record)
        XCTAssertEqual(app.vault.subtitle(for: app.vault.hosts[0]), "ssh, ubuntu")
    }
}

final class QuickConnectJumpTests: XCTestCase {
    private typealias Jump = QuickConnectTarget.Jump

    func testParsesJumpHostsAndAgentForwarding() {
        let target = QuickConnectTarget.parse("ssh -A -J ops@bastion.example.com:2222,10.0.0.1 deploy@web.lan")
        XCTAssertEqual(target?.host, "web.lan")
        XCTAssertEqual(target?.username, "deploy")
        XCTAssertEqual(target?.agentForwarding, true)
        XCTAssertEqual(
            target?.jumps,
            [Jump(username: "ops", host: "bastion.example.com", port: 2222), Jump(username: nil, host: "10.0.0.1")])
        XCTAssertEqual(QuickConnectTarget.parse("ssh -J bastion web.lan")?.jumps, [Jump(username: nil, host: "bastion")])
        XCTAssertEqual(QuickConnectTarget.parse("-J [2001:db8::1]:22 web.lan")?.jumps.first?.host, "2001:db8::1")
        XCTAssertEqual(QuickConnectTarget.parse("root@web.lan -A")?.agentForwarding, true)
        XCTAssertEqual(QuickConnectTarget.parse("root@web.lan")?.jumps, [])
    }

    func testABadJumpListIsNotATarget() {
        XCTAssertNil(QuickConnectTarget.parse("ssh -J web.lan"), "-J needs a destination after it")
        XCTAssertNil(QuickConnectTarget.parse("ssh -J a,,b web.lan"))
        XCTAssertNil(QuickConnectTarget.parse("ssh -J a:notaport web.lan"))
        XCTAssertNil(QuickConnectTarget.parse("ssh -J @a web.lan"))
        XCTAssertNil(QuickConnectTarget.parse("ssh -J -oProxyCommand=x web.lan"))
        XCTAssertNil(QuickConnectTarget.parse("ssh -J a -J b web.lan"), "one -J only")
        XCTAssertNil(QuickConnectTarget.parse("ssh -J a;rm web.lan"))
    }

    func testCommandKeepsJumpsAndAgentForTheLogs() {
        let target = QuickConnectTarget.parse("ssh -A -J ops@b.example:2222,c.example root@web.lan")!
        XCTAssertEqual(target.command, "ssh -A -J ops@b.example:2222,c.example root@web.lan")
        XCTAssertEqual(QuickConnectTarget.parse(target.command), target)
        XCTAssertEqual(QuickConnectTarget.parse("root@web.lan")?.command, "root@web.lan")
        let direct = target.direct(defaultUser: "me", privateKey: nil, jumpHostIds: ["1", "2"])
        XCTAssertEqual(direct.jumpHostIds, ["1", "2"])
        XCTAssertTrue(direct.agentForwarding)
    }

    private func saved(_ id: String, label: String, address: String, port: UInt16 = 22) -> HostRecord {
        var host = HostRecord.draft()
        host.id = id
        host.label = label
        host.address = address
        host.port = port
        return host
    }

    func testJumpsMatchSavedHostsByAddressUserAndPort() throws {
        let hosts = [
            saved("1", label: "bastion", address: "b.example"),
            saved("2", label: "bastion-alt", address: "b.example", port: 2222),
            saved("3", label: "inner", address: "10.0.0.1"),
            HostRecord.draft(),
        ]
        let users = ["1": "ops", "2": "admin", "3": "root"]
        func ids(_ text: String) -> Result<[String], QuickConnectJumpProblem>? {
            QuickConnectTarget.parse(text)?.jumpHostIds(among: hosts, username: { users[$0.itemId] })
        }
        XCTAssertEqual(try ids("ssh -J ops@b.example,10.0.0.1 web.lan")?.get(), ["1", "3"])
        XCTAssertEqual(try ids("ssh -J b.example:2222 web.lan")?.get(), ["2"])
        XCTAssertEqual(try ids("ssh -J admin@B.EXAMPLE:2222 web.lan")?.get(), ["2"])
        XCTAssertEqual(try ids("ssh -J bastion web.lan")?.get(), ["1"], "a saved host's label counts")
        XCTAssertEqual(
            ids("ssh -J admin@b.example web.lan"),
            .failure(.notSaved(Jump(username: "admin", host: "b.example"))), "the user must match")
        XCTAssertEqual(
            ids("ssh -J 10.0.0.1:2200 web.lan"), .failure(.notSaved(Jump(username: nil, host: "10.0.0.1", port: 2200))))
        XCTAssertEqual(try ids("web.lan")?.get(), [])
    }

    func testTheProblemSaysJumpHostsMustBeSaved() {
        let message = QuickConnectJumpProblem.notSaved(Jump(username: "ops", host: "b.example", port: 2222)).message
        XCTAssertTrue(message.hasPrefix("Jump hosts must be saved hosts"), message)
        XCTAssertTrue(message.contains("ops@b.example:2222"), message)
    }
}
