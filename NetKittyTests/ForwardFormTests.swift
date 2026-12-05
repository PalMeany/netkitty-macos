import XCTest

@testable import NetKittyLogic

final class ForwardFormTests: XCTestCase {
    private func problem(
        _ kind: ForwardForm.Kind, label: String = "db", host: String = "h", bind: String = "127.0.0.1",
        port: String = "5432", dest: String = "localhost", destPort: String = "5432"
    ) -> String? {
        ForwardForm.problem(
            kind: kind, label: label, hostId: host, bindAddress: bind, bindPort: port,
            destAddress: dest, destPort: destPort)
    }

    func testACompleteLocalRuleIsFine() {
        XCTAssertNil(problem(.local))
        XCTAssertNil(problem(.remote, bind: "0.0.0.0"))
    }

    func testEachMissingPieceIsNamed() {
        XCTAssertEqual(problem(.local, label: " "), "Give the rule a label.")
        XCTAssertEqual(problem(.local, host: ""), "Pick the host to forward through.")
        XCTAssertNotNil(problem(.local, port: "0"))
        XCTAssertNotNil(problem(.local, port: "70000"))
        XCTAssertNotNil(problem(.local, port: "http"))
        XCTAssertEqual(problem(.local, dest: ""), "Enter the destination address.")
        XCTAssertNotNil(problem(.local, destPort: ""))
    }

    func testDynamicNeedsNoDestinationButStaysOnLoopback() {
        XCTAssertNil(problem(.dynamic, dest: "", destPort: ""))
        XCTAssertNil(problem(.dynamic, bind: "::1", dest: "", destPort: ""))
        XCTAssertNotNil(problem(.dynamic, bind: "0.0.0.0", dest: "", destPort: ""))
    }

    func testRouteReadsLikeTheRule() {
        var record = PortForwardRecord.draft(hostId: "h")
        record.bindPort = 8080
        record.destAddress = "db"
        record.destPort = 5432
        XCTAssertEqual(ForwardForm.route(record), "127.0.0.1:8080 → db:5432")
        record.kind = "dynamic"
        XCTAssertEqual(ForwardForm.route(record), "SOCKS on 127.0.0.1:8080")
        record.kind = "weird"
        XCTAssertEqual(ForwardForm.kind(of: record), .local)
        XCTAssertEqual(ForwardForm.Kind.remote.letter, "R")
    }

    func testKnownHostCards() {
        let known = KnownHostRecord(
            id: "1", host: "example.org", port: 2222, algorithm: "ssh-ed25519", publicKey: "",
            fingerprintSha256: "SHA256:abcdefghijklmnopqrstuvwxyz", firstSeenAt: "2026-12-01T10:00:00Z",
            readOnly: false, extraJson: "")
        XCTAssertEqual(KnownHostListing.title(known), "example.org:2222")
        XCTAssertEqual(KnownHostListing.subtitle(known), "ED25519 · SHA256:abcdefghijkl…")
        XCTAssertEqual(KnownHostListing.filter([known], query: "ED25519 example").count, 1)
        XCTAssertTrue(KnownHostListing.filter([known], query: "nope").isEmpty)
        XCTAssertNotEqual(KnownHostListing.firstSeen(known), known.firstSeenAt)
    }
}

final class ForwardWizardTests: XCTestCase {
    func testEveryFieldGetsItsOwnMessage() {
        let found = ForwardForm.problems(
            kind: .local, label: "", hostId: "", bindAddress: "", bindPort: "x", destAddress: " ", destPort: "0")
        XCTAssertEqual(Set(found.keys), Set(ForwardForm.Field.allCases))
        XCTAssertEqual(found[.host], "Pick the host to forward through.")
        XCTAssertEqual(
            ForwardForm.problem(
                kind: .local, label: "", hostId: "", bindAddress: "", bindPort: "x", destAddress: "", destPort: ""),
            "Give the rule a label.")
        XCTAssertTrue(
            ForwardForm.problems(
                kind: .remote, label: "r", hostId: "h", bindAddress: "0.0.0.0", bindPort: "80",
                destAddress: "localhost", destPort: "8080"
            ).isEmpty)
    }

    func testDynamicAsksForNoDestinationAndFlagsTheBindAddress() {
        let found = ForwardForm.problems(
            kind: .dynamic, label: "s", hostId: "h", bindAddress: "0.0.0.0", bindPort: "1080",
            destAddress: "", destPort: "")
        XCTAssertEqual(Array(found.keys), [.bindAddress])
        XCTAssertEqual(found[.bindAddress], "A SOCKS proxy has no password, so keep it on 127.0.0.1.")
    }

    func testThePictureFollowsTheKind() {
        let local = ForwardWizard.diagram(
            kind: .local, hostLabel: "db", bindAddress: "127.0.0.1", bindPort: "15432",
            destAddress: "localhost", destPort: "5432")
        XCTAssertEqual(local.nodes.map(\.role), [.mac, .host, .destination])
        XCTAssertTrue(local.flowsRight)
        XCTAssertEqual(local.nodes[0].caption, "Listens on 127.0.0.1:15432")
        XCTAssertEqual(local.nodes[1].title, "db")
        XCTAssertEqual(local.nodes[2].caption, "localhost:5432")
        XCTAssertEqual(local.links.map(\.isTunnel), [true, false])

        let remote = ForwardWizard.diagram(
            kind: .remote, hostLabel: nil, bindAddress: "0.0.0.0", bindPort: "8080", destAddress: "", destPort: "")
        XCTAssertEqual(remote.nodes.map(\.role), [.destination, .mac, .host])
        XCTAssertFalse(remote.flowsRight)
        XCTAssertEqual(remote.nodes[2].title, "SSH host")
        XCTAssertEqual(remote.nodes[2].caption, "Listens on 0.0.0.0:8080")
        XCTAssertTrue(remote.nodes[2].listens)
        XCTAssertEqual(remote.nodes[0].caption, "an address")
        XCTAssertEqual(remote.links.map(\.isTunnel), [false, true])

        let dynamic = ForwardWizard.diagram(
            kind: .dynamic, hostLabel: "  ", bindAddress: "::1", bindPort: "1080", destAddress: "", destPort: "")
        XCTAssertEqual(dynamic.nodes.map(\.role), [.mac, .host, .anywhere])
        XCTAssertEqual(dynamic.nodes[0].caption, "SOCKS on [::1]:1080")
        XCTAssertEqual(dynamic.nodes[1].title, "SSH host")
        XCTAssertNotEqual(ForwardWizard.summary(.local), ForwardWizard.summary(.remote))
        XCTAssertEqual(ForwardWizard.Step.details.number, ForwardWizard.Step.count)
    }
}

extension ForwardWizardTests {
    func testAPortNotTypedYetIsSaidSo() {
        let diagram = ForwardWizard.diagram(
            kind: .local, hostLabel: "db", bindAddress: "127.0.0.1", bindPort: "", destAddress: "", destPort: "")
        XCTAssertEqual(diagram.nodes[0].caption, "Listens on a port on 127.0.0.1")
        XCTAssertEqual(diagram.links.first?.label, "SSH")
    }
}
