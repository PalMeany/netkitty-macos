import XCTest

@testable import NetKitty

final class RemotePathTests: XCTestCase {
    func testJoinAndParent() {
        XCTAssertEqual(RemotePath.join("/a", "b"), "/a/b")
        XCTAssertEqual(RemotePath.join("/", "b"), "/b")
        XCTAssertEqual(RemotePath.parent(of: "/a/b"), "/a")
        XCTAssertEqual(RemotePath.parent(of: "/a"), "/")
        XCTAssertEqual(RemotePath.parent(of: "/"), "/")
        XCTAssertEqual(RemotePath.parent(of: "/a/b/"), "/a")
    }

    func testCrumbs() {
        let crumbs = RemotePath.crumbs(of: "/usr/local")
        XCTAssertEqual(crumbs.map(\.name), ["/", "usr", "local"])
        XCTAssertEqual(crumbs.map(\.path), ["/", "/usr", "/usr/local"])
    }

    func testHostileNamesNeverBecomeLocalNames() {
        for name in [
            "", ".", "..", "../../.ssh/authorized_keys", "/etc/passwd", "a/b", "a\\b", "evil\u{0}",
            "line\nbreak", String(repeating: "x", count: 300),
        ] {
            XCTAssertNil(RemotePath.safeLocalName(name), "accepted \(name.debugDescription)")
        }
        XCTAssertEqual(RemotePath.safeLocalName("report 2026.txt"), "report 2026.txt")
        XCTAssertEqual(RemotePath.safeLocalName(".bashrc"), ".bashrc")
    }

    func testLocalDestinationStaysInsideTheFolder() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("nk-dest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }

        for name in [
            "../../../.ssh/authorized_keys", "sub/dir/x", "..\\..\\evil.exe", "..", ".",
            "/etc/passwd", "evil\u{1B}[2J", "\u{202E}exe.txt", "",
        ] {
            XCTAssertNil(RemotePath.localDestination(for: name, in: folder), name.debugDescription)
        }
        let plain = try XCTUnwrap(RemotePath.localDestination(for: "report.txt", in: folder))
        XCTAssertEqual(plain.lastPathComponent, "report.txt")
        XCTAssertEqual(
            plain.deletingLastPathComponent().path,
            folder.standardizedFileURL.resolvingSymlinksInPath().path
        )
    }

    func testALinkAlreadyInTheFolderCannotRedirectAWrite() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("nk-link-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("innocent.txt"),
            withDestinationURL: URL(fileURLWithPath: "/tmp/elsewhere")
        )
        XCTAssertNil(RemotePath.localDestination(for: "innocent.txt", in: folder))
    }

    func testModeString() {
        XCTAssertEqual(RemotePath.modeString(0o755), "rwxr-xr-x")
        XCTAssertEqual(RemotePath.modeString(0o640), "rw-r-----")
        XCTAssertEqual(RemotePath.modeString(0o100644), "rw-r--r--", "type bits do not show")
    }

    @MainActor
    func testSortingPutsFoldersFirstAndDropsDotEntries() {
        func entry(_ name: String, _ kind: RemoteEntryKind) -> RemoteEntry {
            RemoteEntry(
                name: name, path: "/\(name)", kind: kind, size: nil, permissions: nil,
                modifiedSecs: nil
            )
        }
        let sorted = SftpBrowserModel.sorted([
            entry("b.txt", .file), entry(".", .directory), entry("..", .directory),
            entry("z", .directory), entry("a.txt", .file), entry("file10", .file),
            entry("file9", .file),
        ])
        XCTAssertEqual(sorted.map(\.name), ["z", "a.txt", "b.txt", "file9", "file10"])
    }
}

final class UntrustedTextTests: XCTestCase {
    func testStripsEscapesAndBidiOverrides() {
        let text = "\u{1B}[31mred\u{07} \u{202E}desrever\u{202C}\tkept\nlines"
        XCTAssertEqual(UntrustedText.cleaned(text), "[31mred desrever\tkept\nlines")
    }

    func testVisibleShowsWhatCleaningWouldHide() {
        XCTAssertEqual(
            UntrustedText.visible("a\u{202E}b\u{1B}[0m"), "a⟦U+202E⟧b⟦U+001B⟧[0m"
        )
        XCTAssertEqual(UntrustedText.visible("plain name.txt"), "plain name.txt")
        XCTAssertEqual(UntrustedText.visible("имя файла 日本語"), "имя файла 日本語")
    }

    func testCapsLength() {
        XCTAssertEqual(UntrustedText.cleaned(String(repeating: "a", count: 9000)).count, 4000)
    }

    func testSingleLine() {
        XCTAssertEqual(UntrustedText.singleLine(" a\nb\tc ", limit: 50), "a b c")
    }
}

final class ErrorDisplayTests: XCTestCase {
    func testEmptyAttemptedSaysTheIdentityHasNothingToOffer() {
        let message = authFailureMessage(attempted: [], offered: [.publicKey], keyUnusable: false)
        XCTAssertEqual(message, "The server accepts only SSH key, and this identity has nothing for that.")
    }

    func testNothingOfferedAtAll() {
        let message = authFailureMessage(attempted: [], offered: [], keyUnusable: false)
        XCTAssertEqual(message, "The server offered no sign-in method that NetKitty supports.")
    }

    func testRejectionNamesWhatWasTriedAndWhatRemains() {
        let message = authFailureMessage(
            attempted: [.publicKey], offered: [.publicKey, .password], keyUnusable: false
        )
        XCTAssertTrue(message.contains("rejected the SSH key"), message)
        XCTAssertTrue(message.contains("also accept password"), message)
    }

    func testUnusableKeyIsMentioned() {
        let message = authFailureMessage(attempted: [], offered: [.publicKey], keyUnusable: true)
        XCTAssertTrue(message.contains("passphrase"), message)
    }

    func testUserChoicesAreNotFailures() {
        XCTAssertTrue(CoreError.AuthCancelled.isUserChoice)
        XCTAssertTrue(CoreError.Cancelled.isUserChoice)
        XCTAssertFalse(CoreError.Locked.isUserChoice)
        XCTAssertFalse(CoreError.Ssh(reason: "x").isUserChoice)
    }

    func testRateLimitedSaysWhen() {
        let error = CoreError.Server(
            status: 429, code: "rate_limited", message: "slow", retryAfterSecs: 30
        )
        XCTAssertEqual(error.displayMessage, "Too many attempts. Try again in 30 seconds.")
    }
}

@MainActor
final class SyncCenterTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        return defaults
    }

    private func summary(replays: UInt64 = 0, tampered: UInt64 = 0) -> SyncSummary {
        SyncSummary(
            pulled: 0, pushed: 0, conflictsLocalWon: 0, conflictsRemoteWon: 0,
            replaysRefused: replays, tamperedRefused: tampered, oversized: 0, rejected: 0,
            quotaExceeded: false, resynced: false, reuploaded: 0
        )
    }

    func testCleanReportRaisesNoWarning() {
        let center = SyncCenter(defaults: defaults())
        center.record(summary())
        XCTAssertNil(center.integrityWarning)
    }

    func testReplayOrTamperingRaisesAWarningThatOutlivesCleanSyncs() {
        let defaults = defaults()
        let center = SyncCenter(defaults: defaults)
        center.record(summary(replays: 2))
        center.record(summary(tampered: 1))
        center.record(summary())
        center.reset()
        XCTAssertEqual(
            center.integrityWarning, SyncCenter.IntegrityWarning(replays: 2, tampered: 1)
        )
        let restarted = SyncCenter(defaults: defaults)
        XCTAssertEqual(restarted.integrityWarning, center.integrityWarning)
        restarted.dismissIntegrityWarning()
        XCTAssertNil(SyncCenter(defaults: defaults).integrityWarning)
    }
}

@MainActor
final class AutoLockTests: XCTestCase {
    private func autoLock() -> AutoLock {
        let name = "test.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        return AutoLock(defaults: UserDefaults(suiteName: name)!)
    }

    func testLocksOnlyAfterTheChosenIdlePeriod() {
        let lock = autoLock()
        lock.minutes = 5
        lock.markActive()
        XCTAssertFalse(lock.isIdle(at: Date().addingTimeInterval(4 * 60)))
        XCTAssertTrue(lock.isIdle(at: Date().addingTimeInterval(5 * 60 + 1)))
    }

    func testNeverMeansNever() {
        let lock = autoLock()
        lock.minutes = 0
        XCTAssertFalse(lock.isIdle(at: Date().addingTimeInterval(1_000_000)))
    }
}
