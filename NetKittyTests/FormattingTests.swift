import XCTest

@testable import NetKittyLogic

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
        let folder = testFolder("nk-dest-")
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
        let folder = testFolder("nk-link-")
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
                modifiedSecs: nil, unsafeName: false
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

final class ConflictWordingTests: XCTestCase {
    func testEachDirectionSaysWhichSideWasKept() {
        XCTAssertTrue(ConflictDirection.localLost.summary.contains("yours is kept"))
        XCTAssertTrue(ConflictDirection.remoteLost.summary.contains("the other one is kept"))
        XCTAssertEqual(ConflictDirection.localLost.restoreTitle, "Restore My Edit")
        XCTAssertEqual(ConflictDirection.remoteLost.keepTitle, "Keep My Edit")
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

    /// The core lets these through `unsafeName`, so nothing here may flag them either.
    func testZeroWidthJoinersAreNotHidden() {
        for name in ["می\u{200C}خواهم.txt", "👩\u{200D}💻.txt"] {
            XCTAssertEqual(UntrustedText.visible(name), name)
            XCTAssertEqual(RemotePath.safeLocalName(name), name)
        }
    }

    func testOtherFormatCharactersStayHidden() {
        for scalar: Unicode.Scalar in ["\u{200B}", "\u{200E}", "\u{2060}", "\u{FEFF}", "\u{E0041}"] {
            let name = "a\(scalar)b"
            XCTAssertTrue(UntrustedText.visible(name).contains("⟦U+"), name)
            XCTAssertNil(RemotePath.safeLocalName(name), name)
        }
    }

    func testHiddenCharactersIncludeLineSeparators() {
        XCTAssertEqual(UntrustedText.visible("a\u{2028}b"), "a⟦U+2028⟧b")
        XCTAssertNil(RemotePath.safeLocalName("a\u{2029}b"))
    }
}

@MainActor
final class SyncCenterTests: XCTestCase {
    private func defaults() -> MemoryPreferences { MemoryPreferences() }

    private func summary(
        replays: UInt64 = 0, tampered: UInt64 = 0, unreadableRows: UInt64 = 0,
        vaultsRefused: UInt64 = 0, rateLimited: Bool = false
    ) -> SyncSummary {
        SyncSummary(
            pulled: 0, pushed: 0, conflictsLocalWon: 0, conflictsRemoteWon: 0,
            replaysRefused: replays, tamperedRefused: tampered, oversized: 0, rejected: 0,
            quotaExceeded: false, resynced: false, reuploaded: 0, reconciled: false,
            unreadableRows: unreadableRows, vaultsRefused: vaultsRefused,
            rateLimited: rateLimited, retryAfterSecs: rateLimited ? 5 : nil
        )
    }

    func testDamagedRowsAndRefusedVaultsRaiseTheWarningWithoutAddingUp() {
        let defaults = defaults()
        let center = SyncCenter(defaults: defaults)
        center.record(summary(unreadableRows: 3))
        center.record(summary(unreadableRows: 3, vaultsRefused: 1))
        XCTAssertEqual(
            center.integrityWarning,
            SyncCenter.IntegrityWarning(
                replays: 0, tampered: 0, unreadableRows: 3, vaultsRefused: 1
            ),
            "these come back on every sync"
        )
        XCTAssertEqual(SyncCenter(defaults: defaults).integrityWarning, center.integrityWarning)
        center.dismissIntegrityWarning()
        XCTAssertNil(SyncCenter(defaults: defaults).integrityWarning)
    }

    func testARateLimitedReportIsAWaitAndAFullOneClearsIt() {
        let center = SyncCenter(defaults: defaults())
        center.record(summary(rateLimited: true))
        XCTAssertTrue(center.isPostponed)
        XCTAssertNil(center.lastError)
        XCTAssertNil(center.integrityWarning)
        center.record(summary())
        XCTAssertFalse(center.isPostponed)
    }

    func testAnEndedSessionOffersAWayOutForAsLongAsSyncSaysSo() {
        let center = SyncCenter(defaults: defaults())
        center.fail(code: "network", message: "offline")
        XCTAssertFalse(center.sessionEnded)
        center.fail(code: SyncFailure.sessionExpired, message: "ended")
        XCTAssertTrue(center.sessionEnded)

        center.record(summary())
        XCTAssertFalse(center.sessionEnded)

        // After a restart, the same session reads differently.
        center.fail(code: SyncFailure.notSignedIn, message: "not signed in")
        XCTAssertTrue(center.sessionEnded)
    }

    func testThrownErrorsMapToTheSameCodes() {
        XCTAssertEqual(SyncFailure.code(of: CoreError.SessionExpired), SyncFailure.sessionExpired)
        XCTAssertEqual(SyncFailure.code(of: CoreError.NotSignedIn), SyncFailure.notSignedIn)
        XCTAssertEqual(SyncFailure.code(of: CoreError.Locked), "")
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
        AutoLock(defaults: MemoryPreferences())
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
