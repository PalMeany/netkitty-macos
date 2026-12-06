import XCTest

@testable import NetKittyLogic

@MainActor
final class KnownHostsImportTests: XCTestCase {
    func testReviewMarksNewTrustedAndConflictingKeys() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        // Trust two hosts first, the way an earlier import would.
        let first = try app.vault.parseKnownHosts(contents: """
            192.0.2.1 \(Fixtures.hostKeyA)
            192.0.2.2 \(Fixtures.hostKeyA)
            """)
        XCTAssertEqual(try app.vault.importKnownHosts(first.entries).imported.count, 2)

        let file = """
            # a comment
            192.0.2.1 \(Fixtures.hostKeyA)
            192.0.2.1 \(Fixtures.hostKeyB)
            [192.0.2.1]:2222 \(Fixtures.hostKeyA)
            192.0.2.2 \(Fixtures.fixturePublicKey)
            @cert-authority *.example.com \(Fixtures.hostKeyA)
            not a key line
            """
        let parse = try app.vault.parseKnownHosts(contents: file)
        var review = KnownHostsReview(parse, trusted: app.vault.knownHosts)
        XCTAssertEqual(review.rows.map(\.title), ["192.0.2.1", "192.0.2.1", "[192.0.2.1]:2222", "192.0.2.2"])
        XCTAssertEqual(review.rows[0].status, .trusted)
        XCTAssertEqual(review.rows[1].status, .new)
        XCTAssertEqual(review.rows[1].typeName, "ECDSA P-256")
        XCTAssertEqual(review.rows[2].status, .new)
        guard case .conflict(let trusted) = review.rows[3].status else { return XCTFail("no conflict") }
        XCTAssertEqual(trusted, first.entries[1].fingerprintSha256)
        XCTAssertEqual(review.skipped.count, 2)
        XCTAssertEqual(review.headline, "4 keys for 3 hosts. 2 lines left out.")

        // New keys start ticked.
        XCTAssertEqual(review.chosenEntries.map(\.line), [3, 4])
        review.toggle(review.rows[2].id)
        XCTAssertEqual(review.chosenEntries.map(\.line), [3])
        review.chooseAll(true)
        XCTAssertTrue(review.allChosen)

        let result = try app.vault.importKnownHosts(review.chosenEntries)
        XCTAssertEqual(result.imported.count, 2)
        XCTAssertEqual(result.alreadyTrusted, 1)
        XCTAssertEqual(result.conflicts.count, 1)
        XCTAssertEqual(result.conflicts.first?.trustedFingerprint, trusted)
        XCTAssertEqual(result.conflicts.first?.fileFingerprint, review.rows[3].entry.fingerprintSha256)
        let summary = KnownHostsImportSummary(result)
        XCTAssertEqual(summary.headline, "Imported 2 keys. NetKitty now trusts them on all your devices.")
        XCTAssertEqual(summary.details, [
            "1 key already trusted.", "1 host already trusts a different key, kept as it is.",
        ])
        XCTAssertEqual(app.vault.knownHosts.count, 4)
    }

    func testEmptyFileSaysSo() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        let review = KnownHostsReview(try app.vault.parseKnownHosts(contents: "\n# nothing\n"), trusted: [])
        XCTAssertTrue(review.rows.isEmpty)
        XCTAssertFalse(review.allChosen)
        XCTAssertEqual(review.headline, "No host keys in this file.")
        XCTAssertEqual(
            KnownHostsImportSummary(KnownHostsImport(imported: [], alreadyTrusted: 0, conflicts: [], invalid: []))
                .headline,
            "No new keys were imported.")
    }
}
