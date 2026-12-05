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
