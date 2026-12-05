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
