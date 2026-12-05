import XCTest

@testable import NetKittyLogic

/// Grid, List, Sort and tags, the same in every Vaults section.
@MainActor
final class VaultListingTests: XCTestCase {
    func testSortsNamesAsFinderDoesBothWays() {
        let names = ["web-10", "Alpha", "web-2", "beta"]
        XCTAssertEqual(VaultListing.sorted(names, by: .nameAscending, name: { $0 }), ["Alpha", "beta", "web-2", "web-10"])
        XCTAssertEqual(VaultListing.sorted(names, by: .nameDescending, name: { $0 }), ["web-10", "web-2", "beta", "Alpha"])
    }

    func testEqualNamesKeepAStableOrder() {
        let items = [("same", "b"), ("same", "a"), ("other", "c")]
        let sorted = VaultListing.sorted(items, by: .nameAscending, name: \.0, tiebreak: \.1)
        XCTAssertEqual(sorted.map(\.1), ["c", "a", "b"])
        let reversed = VaultListing.sorted(items, by: .nameDescending, name: \.0, tiebreak: \.1)
        XCTAssertEqual(reversed.map(\.1), ["b", "a", "c"])
    }

    func testTagFilterKeepsItemsWithAnyChosenTag() {
        let items = [("a", ["web", "ops"]), ("b", ["db"]), ("c", [String]())]
        XCTAssertEqual(VaultListing.tagged(items, with: [], tags: \.1).map(\.0), ["a", "b", "c"])
        XCTAssertEqual(VaultListing.tagged(items, with: ["ops", "db"], tags: \.1).map(\.0), ["a", "b"])
        XCTAssertEqual(VaultListing.tagged(items, with: ["none"], tags: \.1).map(\.0), [])
        XCTAssertEqual(VaultListing.allTags(items + [("d", ["ops", ""])], tags: \.1), ["db", "ops", "web"])
    }

    func testEachSectionKeepsItsOwnChoice() {
        let layoutKeys = VaultViewSection.allCases.map(\.layoutKey)
        let sortKeys = VaultViewSection.allCases.map(\.sortKey)
        XCTAssertEqual(Set(layoutKeys).count, VaultViewSection.allCases.count)
        XCTAssertEqual(Set(sortKeys).count, VaultViewSection.allCases.count)
        XCTAssertTrue(Set(layoutKeys).isDisjoint(with: sortKeys))
        // What Hosts stored before keeps working.
        XCTAssertEqual(VaultViewSection.hosts.layoutKey, "hostsLayout")
        XCTAssertEqual(VaultViewSection.hosts.sortKey, "hostsSort")
        XCTAssertEqual(VaultLayout(rawValue: "list"), .list)
        XCTAssertEqual(HostSort(rawValue: "nameDescending"), .nameDescending)
    }

    func testSnippetsSortInsideAndAcrossPackages() {
        func make(_ label: String, _ package: String?, script: String = "true") -> SnippetRecord {
            var snippet = SnippetRecord.draft()
            snippet.label = label
            snippet.script = script
            snippet.package = package
            return snippet
        }
        let snippets = [
            make("b", "ops"), make("", nil, script: "uptime"), make("a", "ops"), make("z", nil),
            make("c", "Deploy"),
        ]
        let up = SnippetText.grouped(snippets, sort: .nameAscending)
        XCTAssertEqual(up.map(\.package), [nil, "Deploy", "ops"])
        XCTAssertEqual(up.first?.snippets.map(SnippetText.title), ["uptime", "z"])
        XCTAssertEqual(up.last?.snippets.map(\.label), ["a", "b"])
        let down = SnippetText.grouped(snippets, sort: .nameDescending)
        // The loose snippets stay first; the packages turn round.
        XCTAssertEqual(down.map(\.package), [nil, "ops", "Deploy"])
        XCTAssertEqual(down.first?.snippets.map(SnippetText.title), ["z", "uptime"])
        XCTAssertEqual(down.last?.snippets.map(\.label), ["c"])
    }

    func testKeychainSortsKeysAndIdentities() {
        func key(_ label: String) -> SshKeyRecord {
            SshKeyRecord(
                id: label, label: label, algorithm: "ssh-ed25519", publicOpenssh: "", privateOpenssh: "",
                passphrase: nil, fingerprintSha256: "SHA256:\(label)", readOnly: false, extraJson: "")
        }
        let keys = [key("MacBook"), key("ci"), key("Backup")]
        XCTAssertEqual(KeychainListing.keys(keys, matching: "").map(\.label), ["Backup", "ci", "MacBook"])
        XCTAssertEqual(
            KeychainListing.keys(keys, matching: "", sort: .nameDescending).map(\.label), ["MacBook", "ci", "Backup"])
        XCTAssertEqual(KeychainListing.keys(keys, matching: "mac").map(\.label), ["MacBook"])
        var identity = IdentityRecord.draft()
        identity.label = "root"
        var other = IdentityRecord.draft()
        other.label = "deploy"
        XCTAssertEqual(
            KeychainListing.identities([identity, other], matching: "", sort: .nameAscending).map(\.label),
            ["deploy", "root"])
    }

    func testForwardsAndKnownHostsSortAndSearch() {
        func rule(_ label: String, host: String) -> PortForwardRecord {
            var record = PortForwardRecord.draft(hostId: host)
            record.id = label
            record.label = label
            record.bindPort = 8080
            return record
        }
        let rules = [rule("Postgres", host: "db"), rule("admin", host: "web"), rule("Redis", host: "db")]
        let names = ["db": "database", "web": "web-1"]
        XCTAssertEqual(
            ForwardForm.filter(rules, query: "", hostLabel: { names[$0] ?? "" }).map(\.label),
            ["admin", "Postgres", "Redis"])
        XCTAssertEqual(
            ForwardForm.filter(rules, query: "database", sort: .nameDescending, hostLabel: { names[$0] ?? "" })
                .map(\.label),
            ["Redis", "Postgres"])

        func known(_ host: String, port: UInt16 = 22) -> KnownHostRecord {
            KnownHostRecord(
                id: host, host: host, port: port, algorithm: "ssh-ed25519", publicKey: "",
                fingerprintSha256: "SHA256:x", firstSeenAt: "2026-01-01T00:00:00Z", readOnly: false, extraJson: "")
        }
        let hosts = [known("b.example"), known("a.example", port: 2222), known("10.0.0.2")]
        XCTAssertEqual(
            KnownHostListing.filter(hosts, query: "").map(KnownHostListing.title),
            ["10.0.0.2", "a.example:2222", "b.example"])
        XCTAssertEqual(
            KnownHostListing.filter(hosts, query: "example", sort: .nameDescending).map(KnownHostListing.title),
            ["b.example", "a.example:2222"])
    }

    func testListRowDetails() {
        XCTAssertEqual(KeychainListing.shortFingerprint("SHA256:short"), "SHA256:short")
        XCTAssertEqual(
            KeychainListing.shortFingerprint("SHA256:q3Xc2pVu9k1Lr7mN0bT4yH6sDfG8aZeW5"), "SHA256:q3Xc2pVu9k1L…")
        XCTAssertEqual(KeychainListing.hostCountText(0), "No hosts")
        XCTAssertEqual(KeychainListing.hostCountText(1), "1 host")
        XCTAssertEqual(KeychainListing.hostCountText(4), "4 hosts")
    }
}
