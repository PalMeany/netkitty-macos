import XCTest

@testable import NetKittyLogic

@MainActor
final class MultiplayerShareTests: XCTestCase {
    private func liveShare(
        _ settings: ShareSettings = ShareSettings(), size: (Int, Int) = (120, 40)
    ) async -> (MultiplayerShare, FakeTeamsBackend, Box) {
        let fake = FakeTeamsBackend()
        let center = MultiplayerCenter()
        center.backend = fake
        let share = center.makeShare(paneId: UUID(), title: "web-1")
        let written = Box()
        share.writeToShell = { written.bytes.append(contentsOf: $0) }
        share.currentSize = { (cols: size.0, rows: size.1) }
        await share.start(backend: fake, settings: settings)
        return (share, fake, written)
    }

    final class Box { var bytes: [UInt8] = [] }

    func testStartingSendsTheOptionsAndTheSizeAndShowsTheLink() async {
        var settings = ShareSettings()
        settings.expiry = .fourHours
        settings.grants = [TerminalShareGrant(accountId: "m1", canType: true)]
        let (share, fake, _) = await liveShare(settings)
        XCTAssertEqual(share.state, .live)
        XCTAssertEqual(share.link, fake.session.shareLink)
        XCTAssertEqual(fake.lastOptions?.expiresInSecs, 14400)
        XCTAssertEqual(fake.lastOptions?.allowLink, true)
        XCTAssertEqual(fake.lastOptions?.grants.first?.canType, false, "Only me: nobody types, grant or not")
        XCTAssertEqual(fake.session.allowed, [false])
        XCTAssertEqual(fake.session.sizes, ["120x40"])
        XCTAssertFalse(share.inputAllowed)
    }

    func testOutputIsForwardedInFramesTheServerTakes() async {
        let (share, fake, _) = await liveShare()
        share.terminalOutput(Array(repeating: 0x41, count: MultiplayerShare.chunkSize * 2 + 10))
        share.terminalOutput([])
        XCTAssertEqual(fake.session.output.map(\.count), [MultiplayerShare.chunkSize, MultiplayerShare.chunkSize, 10])
        share.terminalResized(cols: 120, rows: 40)
        share.terminalResized(cols: 100, rows: 30)
        XCTAssertEqual(fake.session.sizes, ["120x40", "100x30"], "the same size twice is sent once")
    }

    func testViewerKeysReachTheShellOnlyWhenBothSwitchesAreOn() async {
        var settings = ShareSettings()
        settings.typing = .chosen
        let (share, fake, written) = await liveShare(settings)
        XCTAssertEqual(fake.session.allowed, [true])
        let delegate = try! XCTUnwrap(fake.delegate)
        delegate.onPresence(participants: [participant("owner", owner: true), participant("p1"), participant("p2")])
        await settle { share.participants.count == 2 }
        XCTAssertEqual(share.participants.map(\.id), ["p1", "p2"], "the owner is not a viewer")

        delegate.onInput(participantId: "p1", bytes: Data("ls\r".utf8))
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(written.bytes, [], "p1 was not let type")

        share.setCanType("p1", true)
        XCTAssertEqual(fake.session.canType["p1"], true)
        delegate.onInput(participantId: "p1", bytes: Data("ls\r".utf8))
        await settle { !written.bytes.isEmpty }
        XCTAssertEqual(written.bytes, Array("ls\r".utf8))

        share.setInputAllowed(false)
        XCTAssertEqual(fake.session.allowed, [true, false])
        delegate.onInput(participantId: "p1", bytes: Data("rm\r".utf8))
        delegate.onInput(participantId: "p2", bytes: Data("x".utf8))
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(written.bytes, Array("ls\r".utf8), "the owner's switch drops everything")
    }

    func testEveryoneWhoJoinsMayTypeUntilTurnedOff() async {
        var settings = ShareSettings()
        settings.typing = .everyone
        let (share, fake, _) = await liveShare(settings)
        let delegate = try! XCTUnwrap(fake.delegate)
        delegate.onPresence(participants: [participant("p1")])
        await settle { share.participants.first?.canType == true }
        XCTAssertEqual(fake.session.canType["p1"], true)
        share.setCanType("p1", false)
        delegate.onPresence(participants: [participant("p1", canType: false)])
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(fake.session.canType["p1"], false, "a choice made by hand stays")
    }

    func testKickStopAndTheServerEndingIt() async {
        let (share, fake, _) = await liveShare()
        fake.delegate?.onPresence(participants: [participant("p1"), participant("p2")])
        await settle { share.participants.count == 2 }
        share.kick("p1")
        XCTAssertEqual(fake.session.kicked, ["p1"])
        XCTAssertEqual(share.participants.map(\.id), ["p2"])
        share.kick("owner")
        XCTAssertEqual(fake.session.kicked, ["p1"])

        fake.delegate?.onEnded(reason: "expired")
        await settle { share.isOver }
        XCTAssertEqual(share.state, .ended("expired"))
        XCTAssertNil(share.link)
        share.terminalOutput([1, 2, 3])
        XCTAssertTrue(fake.session.output.isEmpty, "nothing goes out after the end")
    }

    func testAServerWithoutSharesSaysSo() async {
        let fake = FakeTeamsBackend()
        fake.serverError = CoreError.Server(status: 404, code: "not_found", message: "", retryAfterSecs: nil)
        let share = MultiplayerShare(paneId: UUID(), title: "x")
        await share.start(backend: fake, settings: ShareSettings())
        XCTAssertEqual(share.state, .failed(TeamsSupport.sessionsUnsupportedMessage))
    }

    func testTheCenterKeepsOneSharePerPaneAndEndsThemAll() async {
        let fake = FakeTeamsBackend()
        let center = MultiplayerCenter()
        center.backend = fake
        let pane = UUID()
        let share = center.makeShare(paneId: pane, title: "a")
        XCTAssertTrue(center.makeShare(paneId: pane, title: "a") === share)
        center.discard(share)
        XCTAssertNil(center.share(for: pane))

        let first = center.makeShare(paneId: pane, title: "a")
        await first.start(backend: fake, settings: ShareSettings())
        first.stop()
        XCTAssertTrue(center.share(for: pane) === first, "an ended share stays to say why")
        center.forget(paneId: pane)
        XCTAssertNil(center.share(for: pane))
        let live = center.makeShare(paneId: pane, title: "a")
        await live.start(backend: fake, settings: ShareSettings())
        XCTAssertTrue(center.isSharing([UUID(), pane]))
        let viewer = try! center.makeViewer(.link("https://sync.example/terminal-share#s.j.k"))
        XCTAssertEqual(center.viewerCount, 1)
        _ = viewer
        center.stopAll(reason: "NetKitty was locked.")
        XCTAssertEqual(live.state, .ended("NetKitty was locked."))
        XCTAssertFalse(center.isSharing([pane]))
        XCTAssertTrue(fake.session.stopped)
        XCTAssertNil(center.share(for: pane))
        XCTAssertEqual(center.viewerCount, 0)
    }

    func testSettingsNeedSomeoneToReachThem() {
        var settings = ShareSettings()
        XCTAssertTrue(settings.canStart)
        settings.allowLink = false
        XCTAssertFalse(settings.canStart)
        settings.grants = [TerminalShareGrant(accountId: "a", canType: true)]
        settings.typing = .chosen
        XCTAssertTrue(settings.canStart)
        XCTAssertEqual(settings.options.grants.first?.canType, true)
    }
}

@MainActor
final class MultiplayerViewerTests: XCTestCase {
    private func joined(link: String = "https://sync.example/terminal-share#s.j.k") async
        -> (MultiplayerViewer, FakeTeamsBackend, RecordingScreen, Exit)
    {
        let fake = FakeTeamsBackend()
        let viewer = MultiplayerViewer(link: link, backend: fake)
        let screen = RecordingScreen()
        let exit = Exit()
        let failure = viewer.start(cols: 80, rows: 24, output: { screen.show(bytes: $0) }, exited: { _ in exit.done = true })
        XCTAssertNil(failure)
        await settle { viewer.isJoined }
        return (viewer, fake, screen, exit)
    }

    final class Exit { var done = false }

    func testAViewerWatchesAndCannotTypeUntilLet() async {
        let (viewer, fake, screen, _) = await joined()
        let delegate = try! XCTUnwrap(fake.delegate)
        delegate.onReady(participantId: "p1", canType: false)
        delegate.onOutput(bytes: Data("hello".utf8))
        await settle { String(decoding: screen.bytes, as: UTF8.self).contains("hello") }
        XCTAssertTrue(String(decoding: screen.bytes, as: UTF8.self).contains("you can’t type"))

        viewer.write(Array("ls".utf8))
        XCTAssertTrue(fake.session.input.isEmpty)

        delegate.onPresence(participants: [participant("owner", owner: true), participant("p1", canType: true)])
        await settle { viewer.canType }
        viewer.write(Array("ls".utf8))
        XCTAssertEqual(fake.session.input, [Data("ls".utf8)])
    }

    func testTheOwnersSizeReachesTheView() async {
        let (viewer, fake, _, _) = await joined()
        var size: (Int, Int)?
        viewer.onRemoteResize = { size = ($0, $1) }
        fake.delegate?.onResize(cols: 132, rows: 50)
        await settle { size != nil }
        XCTAssertEqual(size?.0, 132)
        XCTAssertEqual(size?.1, 50)
        viewer.resize(cols: 10, rows: 10)
        XCTAssertTrue(fake.session.sizes.isEmpty, "a viewer never resizes the owner's terminal")
    }

    func testTheEndIsShownAndEndsTheTab() async {
        let (viewer, fake, screen, exit) = await joined()
        fake.delegate?.onEnded(reason: "the owner left")
        await settle { exit.done }
        XCTAssertTrue(String(decoding: screen.bytes, as: UTF8.self).contains("the owner left"))
        viewer.write([1])
        XCTAssertTrue(fake.session.input.isEmpty)
    }

    func testClosingTheTabLeavesTheSession() async {
        let (viewer, fake, _, _) = await joined()
        viewer.terminate()
        XCTAssertTrue(fake.session.stopped)
        XCTAssertFalse(viewer.isJoined)
    }

    func testALockEndsTheViewersTabAndSaysWhy() async {
        let fake = FakeTeamsBackend()
        let center = MultiplayerCenter()
        center.backend = fake
        let viewer = try! center.makeViewer(.link("https://sync.example/terminal-share#s.j.k"))
        let screen = RecordingScreen()
        let exit = Exit()
        _ = viewer.start(cols: 80, rows: 24, output: { screen.show(bytes: $0) }, exited: { _ in exit.done = true })
        await settle { viewer.isJoined }
        center.stopAll(reason: "NetKitty was locked.")
        XCTAssertTrue(exit.done)
        XCTAssertTrue(fake.session.stopped)
        XCTAssertTrue(String(decoding: screen.bytes, as: UTF8.self).contains("NetKitty was locked."))
        XCTAssertEqual(center.viewerCount, 0)
    }

    func testAWrongLinkOrAFailedJoinSaysWhy() async {
        let fake = FakeTeamsBackend()
        let wrong = MultiplayerViewer(link: "https://sync.example/team-invite#a.b.c", backend: fake)
        XCTAssertNotNil(wrong.start(cols: 80, rows: 24, output: { _ in }, exited: { _ in }))
        XCTAssertEqual(fake.calls, [])

        fake.serverError = CoreError.NotSignedIn
        let viewer = MultiplayerViewer(link: "https://sync.example/terminal-share#s.j.k", backend: fake)
        let screen = RecordingScreen()
        let exit = Exit()
        _ = viewer.start(cols: 80, rows: 24, output: { screen.show(bytes: $0) }, exited: { _ in exit.done = true })
        await settle { exit.done }
        XCTAssertTrue(String(decoding: screen.bytes, as: UTF8.self).contains("Could not join: You are not signed in."))
    }

    func testOfferedSharesAreJoinedByIdAndListedWhenTheOwnerIsOnline() async throws {
        let fake = FakeTeamsBackend()
        fake.offered = [
            OfferedTerminalShare(id: "mine", ownerAccountId: "me", isOwner: true, canType: true, ownerOnline: true, expiresAt: ""),
            OfferedTerminalShare(id: "away", ownerAccountId: "o", isOwner: false, canType: false, ownerOnline: false, expiresAt: ""),
            OfferedTerminalShare(id: "live", ownerAccountId: "o", isOwner: false, canType: true, ownerOnline: true, expiresAt: ""),
        ]
        let center = MultiplayerCenter()
        center.backend = fake
        let offered = try await center.offeredShares()
        XCTAssertEqual(offered.map(\.id), ["live"])
        let viewer = try center.makeViewer(.offered(shareId: "live"))
        XCTAssertNil(viewer.start(cols: 80, rows: 24, output: { _ in }, exited: { _ in }))
        await settle { viewer.isJoined }
        XCTAssertEqual(fake.calls.last, "joinShare live")
    }

    func testAViewerIsATerminalTab() async {
        let fake = FakeTeamsBackend()
        let viewer = MultiplayerViewer(link: "https://sync.example/terminal-share#s.j.k", backend: fake)
        let screen = RecordingScreen()
        let model = TerminalSessionModel(local: viewer, label: "Shared session", pool: ConnectionPool(), screen: screen)
        await model.start()
        XCTAssertEqual(model.phase, .running)
        await settle { viewer.isJoined }
        fake.delegate?.onReady(participantId: "p1", canType: true)
        await settle { viewer.canType }
        model.send(Array("q".utf8))
        XCTAssertEqual(fake.session.input, [Data("q".utf8)])
        fake.delegate?.onEnded(reason: "")
        await settle { model.phase != .running }
        XCTAssertEqual(model.phase, .ended(exitStatus: nil))
    }
}
