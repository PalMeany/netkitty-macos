import XCTest

@testable import NetKittyLogic

@MainActor
final class KeyDetailsTests: XCTestCase {
    private func facts(
        principals: [String] = [], after: UInt64 = 0, before: UInt64 = .max, user: Bool = true
    ) -> SshCertificateFacts {
        SshCertificateFacts(
            algorithm: "ssh-ed25519-cert-v01@openssh.com", isUserCertificate: user, keyId: "id",
            serial: 1, principals: principals, validAfterSecs: after, validBeforeSecs: before,
            keyFingerprintSha256: "SHA256:key", caFingerprintSha256: "SHA256:ca")
    }

    func testEveryTypeHasAFamilyAndATitle() {
        let all = KeyFamily.allCases.flatMap(\.types)
        XCTAssertEqual(all.count, 7)
        XCTAssertEqual(SshKeyType.default, .ed25519)
        XCTAssertEqual(KeyFamily.rsa.types.first, .rsa4096)
        XCTAssertEqual(all.map(\.title), [
            "Ed25519", "RSA 4096", "RSA 3072", "RSA 2048", "ECDSA P-256", "ECDSA P-384", "ECDSA P-521",
        ])
        for type in all { XCTAssertTrue(type.family.types.contains(type)) }
    }

    func testTypeNamesReadTheAlgorithm() {
        XCTAssertEqual(KeyDescription.typeName(algorithm: "ssh-ed25519", publicOpenssh: ""), "ED25519")
        XCTAssertEqual(KeyDescription.typeName(algorithm: "ecdsa-sha2-nistp384", publicOpenssh: ""), "ECDSA P-384")
        XCTAssertEqual(KeyDescription.typeName(algorithm: "rsa-sha2-512", publicOpenssh: ""), "RSA")
        XCTAssertEqual(KeyDescription.typeName(algorithm: "rsa", publicOpenssh: "ssh-rsa !!!"), "RSA")
        XCTAssertEqual(KeyDescription.typeName(algorithm: "ecdsa", publicOpenssh: ""), "ECDSA")
        XCTAssertEqual(
            KeyDescription.typeName(algorithm: "ed25519", publicOpenssh: Fixtures.fixturePublicKey), "ED25519")
        XCTAssertEqual(KeyDescription.typeName(algorithm: "ssh-dss", publicOpenssh: ""), "DSS")
        XCTAssertEqual(KeyDescription.typeName(algorithm: "", publicOpenssh: ""), "")
    }

    func testPrivateKeyFormats() {
        XCTAssertEqual(PrivateKeyFormat.detect(Fixtures.fixtureKey), .openssh)
        XCTAssertEqual(PrivateKeyFormat.detect("\n" + Fixtures.pemRsaKey), .pkcs1)
        XCTAssertEqual(PrivateKeyFormat.detect("-----BEGIN PRIVATE KEY-----\nAAA"), .pkcs8)
        XCTAssertEqual(PrivateKeyFormat.detect("-----BEGIN ENCRYPTED PRIVATE KEY-----\nAAA"), .pkcs8)
        XCTAssertEqual(PrivateKeyFormat.detect("-----BEGIN EC PRIVATE KEY-----\nAAA"), .sec1)
        XCTAssertEqual(PrivateKeyFormat.detect("PuTTY-User-Key-File-3: ssh-ed25519\n"), .putty)
        XCTAssertEqual(PrivateKeyFormat.detect("hello"), .unknown)
        XCTAssertNil(PrivateKeyFormat.openssh.conversionNote)
        XCTAssertTrue(PrivateKeyFormat.putty.conversionNote?.contains("without its passphrase") == true)
    }

    func testCertificateStates() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(CertificateSummary(facts(), now: now).state, .valid)
        XCTAssertEqual(CertificateSummary(facts(before: 999_999), now: now).state, .expired)
        XCTAssertEqual(CertificateSummary(facts(after: 1_000_001), now: now).state, .notYetValid)
        XCTAssertNil(CertificateSummary(facts(), now: now).warning())
        XCTAssertTrue(
            CertificateSummary(facts(before: 5), now: now).warning(format: { _ in "then" })?
                .hasPrefix("Expired on then.") == true)
        XCTAssertEqual(
            CertificateSummary(facts(user: false), now: now).warning(),
            "This is a host certificate. Only user certificates sign in.")
    }

    func testCertificateWords() {
        let text: (Date) -> String = { "\(Int($0.timeIntervalSince1970))" }
        XCTAssertEqual(CertificateSummary(facts()).principals, "Any user")
        XCTAssertEqual(CertificateSummary(facts(principals: ["deploy", "root"])).principals, "deploy, root")
        XCTAssertEqual(CertificateSummary(facts()).validity(format: text), "Always")
        XCTAssertEqual(CertificateSummary(facts(before: 9)).validity(format: text), "Until 9")
        XCTAssertEqual(CertificateSummary(facts(after: 3)).validity(format: text), "From 3, never expires")
        XCTAssertEqual(CertificateSummary(facts(after: 3, before: 9)).validity(format: text), "From 3 until 9")
        XCTAssertEqual(CertificateSummary(facts()).typeName, "ED25519 user certificate")
    }

    func testGeneratedKeysSayTheirTypeAndSize() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        for type in [SshKeyType.ed25519, .rsa2048, .ecdsaP384, .ecdsaP521] {
            let id = try await app.vault.generateKey(label: type.title, type: type)
            let key = try XCTUnwrap(app.vault.sshKey(id))
            XCTAssertEqual(KeychainListing.keySubtitle(key), "Type " + type.title.uppercased())
        }
        XCTAssertEqual(KeychainListing.keys(app.vault.sshKeys, matching: "rsa 2048").count, 1)
    }

    func testPemKeysAreStoredConverted() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        let id = try app.vault.importKey(label: "old", privateOpenssh: Fixtures.pemRsaKey, passphrase: nil)
        let key = try XCTUnwrap(app.vault.sshKey(id))
        XCTAssertEqual(PrivateKeyFormat.detect(key.privateOpenssh), .openssh)
        XCTAssertNil(key.passphrase)
        XCTAssertEqual(KeychainListing.keyType(key), "Type RSA 2048")
    }

    func testCertificatesAttachReplaceAndComeOff() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        let id = try app.vault.importKey(label: "ci", privateOpenssh: Fixtures.fixtureKey, passphrase: nil)
        let facts = try app.vault.setCertificate(keyId: id, certificateOpenssh: Fixtures.expiredCertificate)
        XCTAssertEqual(facts.principals, ["deploy", "root"])
        XCTAssertEqual(facts.caFingerprintSha256, Fixtures.caFingerprint)
        XCTAssertEqual(CertificateSummary(facts).state, .expired)
        var key = try XCTUnwrap(app.vault.sshKey(id))
        XCTAssertNotNil(key.certificateOpenssh)
        XCTAssertEqual(KeychainListing.keySubtitle(key), "Type ED25519 · Certificate")

        let forever = try app.vault.setCertificate(keyId: id, certificateOpenssh: Fixtures.foreverCertificate)
        XCTAssertEqual(CertificateSummary(forever).validity(), "Always")
        XCTAssertEqual(CertificateSummary(forever).state, .valid)

        XCTAssertThrowsError(
            try app.vault.setCertificate(keyId: id, certificateOpenssh: Fixtures.otherKeyCertificate))
        XCTAssertThrowsError(try inspectSshCertificate(certificateOpenssh: Fixtures.fixturePublicKey))
        XCTAssertEqual(
            try inspectSshCertificate(certificateOpenssh: Fixtures.otherKeyCertificate).keyId, "other")

        _ = try app.vault.setCertificate(keyId: id, certificateOpenssh: nil)
        key = try XCTUnwrap(app.vault.sshKey(id))
        XCTAssertNil(key.certificateOpenssh)
    }

    func testChosenFilesAreReadSmallAndAsText() throws {
        let folder = testFolder("chosen-")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let small = folder.appendingPathComponent("id")
        try Data("key".utf8).write(to: small)
        XCTAssertEqual(try ChosenFile.readNow(small, limit: 10), "key")
        XCTAssertThrowsError(try ChosenFile.readNow(small, limit: 2)) {
            XCTAssertEqual($0 as? ChosenFile.Failure, .tooBig("id"))
        }
        let binary = folder.appendingPathComponent("bin")
        try Data([0xFF, 0xFE, 0x00, 0xC3]).write(to: binary)
        XCTAssertThrowsError(try ChosenFile.readNow(binary, limit: 10)) {
            XCTAssertEqual($0 as? ChosenFile.Failure, .notText("bin"))
        }
        XCTAssertThrowsError(try ChosenFile.readNow(folder.appendingPathComponent("none"), limit: 10)) {
            XCTAssertEqual($0 as? ChosenFile.Failure, .missing("none"))
        }
    }

    func testConfigPathsExpandAsOpenSSHReadsThem() {
        let home = URL(fileURLWithPath: "/Users/me")
        XCTAssertEqual(ChosenFile.expand("~/.ssh/id_ed25519", home: home).path, "/Users/me/.ssh/id_ed25519")
        XCTAssertEqual(ChosenFile.expand("\"~/my keys/a\"", home: home).path, "/Users/me/my keys/a")
        XCTAssertEqual(ChosenFile.expand("%d/.ssh/b", home: home).path, "/Users/me/.ssh/b")
        XCTAssertEqual(ChosenFile.expand("/etc/key", home: home).path, "/etc/key")
        XCTAssertEqual(ChosenFile.expand("id_rsa", home: home).path, "/Users/me/.ssh/id_rsa")
    }
}
