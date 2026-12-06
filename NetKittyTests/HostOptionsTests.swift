import XCTest

@testable import NetKittyLogic

final class HostOptionsTests: XCTestCase {
    // MARK: Backspace

    func testBackspaceReadsAndWritesTheCoreValues() {
        XCTAssertEqual(BackspaceMode(stored: nil), .del)
        XCTAssertEqual(BackspaceMode(stored: "del"), .del)
        XCTAssertEqual(BackspaceMode(stored: "ctrl_h"), .controlH)
        XCTAssertNil(BackspaceMode.del.stored, "the default is stored as nothing")
        XCTAssertEqual(BackspaceMode.controlH.stored, "ctrl_h")
        XCTAssertTrue(BackspaceMode.controlH.sendsControlH)
        XCTAssertFalse(BackspaceMode.del.sendsControlH)
    }

    func testAnUnknownBackspaceModeIsKept() {
        let mode = BackspaceMode(stored: "vt220")
        XCTAssertEqual(mode, .other("vt220"))
        XCTAssertEqual(mode.stored, "vt220")
        XCTAssertFalse(mode.sendsControlH)
    }

    // MARK: Proxy

    func testNoProxyIsNil() {
        let form = ProxyForm(nil)
        XCTAssertEqual(form.kind, .none)
        XCTAssertNil(form.record)
        XCTAssertTrue(form.isComplete)
    }

    func testChoosingAKindFillsItsPortUntilOneIsTyped() {
        var form = ProxyForm()
        form.choose(.socks5)
        XCTAssertEqual(form.port, "1080")
        form.choose(.http)
        XCTAssertEqual(form.port, "8080")
        form.port = "3128"
        form.choose(.socks5)
        XCTAssertEqual(form.port, "3128", "a port someone typed stays")
    }

    func testAProxyIsSavedOnlyWhenComplete() {
        var form = ProxyForm()
        form.choose(.socks5)
        XCTAssertEqual(form.problem, "Enter the proxy’s address.")
        XCTAssertNil(form.record)
        let saved = HostProxyRecord(kind: "http", host: "old", port: 1, username: nil, password: nil)
        XCTAssertEqual(form.resolved(saved: saved), saved, "a half-typed proxy keeps the saved one")
        form.host = " proxy.lan "
        form.port = "0"
        XCTAssertNotNil(form.problem)
        form.port = "1080"
        form.username = "  "
        form.password = "secret"
        let record = form.record
        XCTAssertEqual(record?.kind, "socks5")
        XCTAssertEqual(record?.host, "proxy.lan")
        XCTAssertEqual(record?.port, 1080)
        XCTAssertNil(record?.username, "a blank username is no username")
        XCTAssertEqual(record?.password, "secret")
        XCTAssertEqual(form.resolved(saved: saved), record)
        form.choose(.none)
        XCTAssertNil(form.resolved(saved: saved), "choosing no proxy removes it")
    }

    func testAProxyKindFromANewerVersionIsKeptWhole() {
        let newer = HostProxyRecord(
            kind: "socks4", host: "p", port: 9, username: "u", password: "pw", extraJson: "{\"x\":1}")
        let form = ProxyForm(newer)
        XCTAssertEqual(form.kind, .other("socks4"))
        XCTAssertEqual(form.record, newer)
    }

    func testAnEditedProxyKeepsItsExtraFields() {
        let saved = HostProxyRecord(kind: "http", host: "p", port: 8080, username: nil, password: nil, extraJson: "{\"x\":1}")
        var form = ProxyForm(saved)
        form.host = "q"
        XCTAssertEqual(form.record?.extraJson, "{\"x\":1}")
    }

    // MARK: Environment

    func testEnvNamesFollowTheCoreRule() {
        for name in ["LANG", "_x", "a1", "LC_ALL", "_"] {
            XCTAssertTrue(EnvVarRow.isValidName(name), name)
        }
        for name in ["", "1A", "A-B", "A B", "ÄB", "A=B", "$X", "a;b"] {
            XCTAssertFalse(EnvVarRow.isValidName(name), name)
        }
    }

    func testOnlyRowsThatCanBeSavedAreSaved() {
        let rows = [
            EnvVarRow(name: " LANG ", value: "en_US.UTF-8"),
            EnvVarRow(name: "", value: ""),
            EnvVarRow(name: "9LIVES", value: "x"),
            EnvVarRow(name: "", value: "orphan"),
            EnvVarRow(name: "EMPTY", value: "", extraJson: "{\"k\":true}"),
        ]
        XCTAssertNil(rows[0].problem)
        XCTAssertNil(rows[1].problem, "an empty row is not an error")
        XCTAssertNotNil(rows[2].problem)
        XCTAssertEqual(rows[3].problem, "Give this value a name.")
        XCTAssertEqual(
            EnvVarRow.records(rows),
            [
                HostEnvVar(name: "LANG", value: "en_US.UTF-8"),
                HostEnvVar(name: "EMPTY", value: "", extraJson: "{\"k\":true}"),
            ])
    }

    func testMovingARowStaysInBounds() {
        var list = ["a", "b", "c"]
        list.move(at: 0, by: 1)
        XCTAssertEqual(list, ["b", "a", "c"])
        list.move(at: 2, by: 1)
        list.move(at: 0, by: -1)
        XCTAssertEqual(list, ["b", "a", "c"])
    }
}

final class HostRouteTests: XCTestCase {
    private func host(_ id: String, jumps: [String] = [], proxy: HostProxyRecord? = nil) -> HostRecord {
        var record = HostRecord.draft()
        record.id = id
        record.label = id
        record.address = "\(id).example"
        record.jumpHostIds = jumps
        record.proxy = proxy
        return record
    }

    private func resolve(
        _ jumps: [String], destination: String? = "dest", proxy: HostProxyRecord? = nil,
        hosts: [HostRecord], noIdentity: Set<String> = []
    ) -> HostRoute {
        let byId = Dictionary(uniqueKeysWithValues: hosts.map { ($0.itemId, $0) })
        return HostRoute.resolve(
            jumpIds: jumps, destinationId: destination, proxy: proxy, host: { byId[$0] },
            hasIdentity: { !noIdentity.contains($0.itemId) })
    }

    func testNoJumpsIsDirect() {
        let route = resolve([], hosts: [])
        XCTAssertTrue(route.isDirect)
        XCTAssertNil(route.problem)
    }

    func testJumpsGoInOrderAndTheFirstOnesOwnGoInFront() {
        let hosts = [host("a", jumps: ["z"]), host("b", jumps: ["y"]), host("z"), host("y")]
        let route = resolve(["a", "b"], hosts: hosts)
        XCTAssertNil(route.problem)
        // b's own jump host does not count: b is reached from a, as with ProxyJump.
        XCTAssertEqual(route.hops.map(\.hostId), ["z", "a", "b"])
        XCTAssertEqual(route.hops.first?.address, "z.example")
    }

    func testALoopMissingHostOrTooManyHopsIsAProblem() {
        XCTAssertEqual(
            resolve(["a"], hosts: [host("a", jumps: ["dest"]), host("dest")]).problem,
            "The route goes through “dest” twice, so it loops.", "a route back to the host loops")
        XCTAssertEqual(resolve(["gone"], hosts: []).problem, "Jump host 1 no longer exists.")
        XCTAssertEqual(
            resolve(["a", "a"], hosts: [host("a")]).problem, "The route goes through “a” twice, so it loops.")
        let many = (0..<9).map { host("h\($0)") }
        let route = resolve(many.map(\.itemId), hosts: many)
        XCTAssertEqual(route.problem, "A route can have at most 8 jump hosts.")
        XCTAssertEqual(route.hops.count, 8)
    }

    func testAJumpHostWithNoIdentityIsAProblem() {
        let route = resolve(["a"], hosts: [host("a")], noIdentity: ["a"])
        XCTAssertEqual(route.problem, "Jump host “a” has no username. Give it credentials first.")
    }

    func testTheFirstHopsProxyIsUsedWhenTheHostHasNone() {
        let first = HostProxyRecord(kind: "socks5", host: "p1", port: 1080, username: nil, password: nil)
        let own = HostProxyRecord(kind: "http", host: "p2", port: 8080, username: nil, password: nil)
        let hosts = [host("a", proxy: first), host("b")]
        XCTAssertEqual(resolve(["a", "b"], hosts: hosts).proxy, first)
        XCTAssertEqual(resolve(["a", "b"], proxy: own, hosts: hosts).proxy, own)
        XCTAssertEqual(resolve(["b", "a"], hosts: hosts).proxy, nil, "only the first hop's proxy counts")
    }

    func testHopNames() {
        let route = resolve(["a", "b"], hosts: [host("a"), host("b")])
        XCTAssertEqual(route.name(forJumpIndex: nil, destination: "web"), "web")
        XCTAssertEqual(route.name(forJumpIndex: 0, destination: "web"), "Jump host 1 · a")
        XCTAssertEqual(route.name(forJumpIndex: 1, destination: "web"), "Jump host 2 · b")
        XCTAssertEqual(route.name(forJumpIndex: 5, destination: "web"), "Jump host 6")
    }

    func testFailuresPointAtTheirHop() {
        XCTAssertEqual(
            HostRoute.point(of: CoreError.JumpHostFailed(hopIndex: 1, host: "b", port: 22, reason: "refused")),
            .jump(1))
        XCTAssertEqual(HostRoute.point(of: CoreError.ProxyFailed(reason: "x")), .proxy)
        let key = PresentedHostKey(
            host: "a", port: 22, algorithm: "ssh-ed25519", publicKey: "", fingerprintSha256: "SHA256:x", jumpIndex: 0)
        XCTAssertEqual(
            HostRoute.point(of: CoreError.HostKeyChanged(host: "a", port: 22, trustedFingerprints: [], presented: key)),
            .jump(0))
        XCTAssertNil(HostRoute.point(of: CoreError.Cancelled))
    }

    func testCandidatesLeaveOutTheHostAndThoseChosen() {
        let hosts = [host("web"), host("Bastion"), host("a"), HostRecord.draft()]
        XCTAssertEqual(
            HostRoute.candidates(for: "web", chosen: ["a"], among: hosts).map(\.itemId), ["Bastion"])
        XCTAssertEqual(HostRoute.candidates(for: nil, chosen: [], among: hosts).map(\.itemId), ["a", "Bastion", "web"])
    }
}
