import XCTest

@testable import NetKittyLogic

@MainActor
final class KeychainListingTests: XCTestCase {
    private func key(_ label: String, _ algorithm: String) -> SshKeyRecord {
        SshKeyRecord(
            id: label, label: label, algorithm: algorithm, publicOpenssh: "", privateOpenssh: "",
            passphrase: nil, fingerprintSha256: "SHA256:\(label)", readOnly: false, extraJson: "")
    }

    func testKeySubtitleNamesTheType() {
        XCTAssertEqual(KeychainListing.keySubtitle(key("a", "ssh-ed25519")), "Type ED25519")
        XCTAssertEqual(KeychainListing.keySubtitle(key("a", "rsa-sha2-512")), "Type RSA-SHA2-512")
        XCTAssertEqual(KeychainListing.keySubtitle(key("a", "")), "Type unknown")
    }

    func testSearchMatchesLabelTypeAndFingerprint() {
        let keys = [key("laptop", "ssh-ed25519"), key("ci", "ssh-rsa")]
        XCTAssertEqual(KeychainListing.keys(keys, matching: "RSA").map(\.label), ["ci"])
        XCTAssertEqual(KeychainListing.keys(keys, matching: "sha256:lap").map(\.label), ["laptop"])
        XCTAssertEqual(KeychainListing.keys(keys, matching: " ").count, 2)
    }

    func testIdentitySubtitleSaysHowItSignsIn() {
        var identity = IdentityRecord.draft()
        identity.username = "deploy"
        XCTAssertEqual(KeychainListing.identitySubtitle(identity, keyLabel: nil), "deploy · asks when connecting")
        identity.password = "x"
        XCTAssertEqual(KeychainListing.identitySubtitle(identity, keyLabel: "ci"), "deploy · key ci · password")
        XCTAssertEqual(
            KeychainListing.identities([identity], matching: "DEP").count, 1)
    }

    func testHostCountFollowsGroupDefaults() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        var identity = IdentityRecord.draft()
        identity.label = "deploy"
        identity.username = "deploy"
        let id = try app.vault.save(identity)
        var group = GroupRecord.draft()
        group.name = "prod"
        group.defaultIdentityId = id
        let groupId = try app.vault.save(group)
        var host = HostRecord.draft(groupId: groupId)
        host.label = "a"
        host.address = "192.0.2.1"
        try app.vault.save(host)
        host.groupId = nil
        host.label = "b"
        try app.vault.save(host)
        XCTAssertEqual(KeychainListing.hostCount(using: id, in: app.vault), 1)
    }
}
