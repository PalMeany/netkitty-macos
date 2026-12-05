import XCTest

@testable import NetKittyLogic

@MainActor
private final class FakeShell: LocalShell {
    var failure: String?
    private(set) var written: [UInt8] = []
    private(set) var sizes: [String] = []
    private(set) var terminated = 0
    private(set) var starts = 0
    var output: (([UInt8]) -> Void)?
    var exited: ((Int32?) -> Void)?

    func start(
        cols: Int, rows: Int, output: @escaping ([UInt8]) -> Void,
        exited: @escaping (Int32?) -> Void
    ) -> String? {
        starts += 1
        sizes.append("\(cols)x\(rows)")
        self.output = output
        self.exited = exited
        return failure
    }

    func write(_ bytes: [UInt8]) { written += bytes }
    func resize(cols: Int, rows: Int) { sizes.append("\(cols)x\(rows)") }
    func terminate() { terminated += 1 }
}

@MainActor
final class LocalTerminalTests: XCTestCase {
    private func make(_ shell: FakeShell, _ screen: RecordingScreen) -> TerminalSessionModel {
        TerminalSessionModel(local: shell, label: "Local", pool: ConnectionPool(), screen: screen)
    }

    func testRunsWithoutAHostOrAConnection() async {
        let shell = FakeShell()
        let screen = RecordingScreen()
        let model = make(shell, screen)
        await model.start()
        XCTAssertTrue(model.isLocal)
        XCTAssertEqual(model.hostId, TerminalSessionModel.localHostId)
        XCTAssertEqual(model.phase, .running)
        XCTAssertNil(model.connection)
        XCTAssertEqual(shell.sizes, ["80x25"])

        shell.output?(Array("hi".utf8))
        XCTAssertEqual(screen.bytes, Array("hi".utf8))
        model.send(Array("ls\r".utf8))
        XCTAssertEqual(shell.written, Array("ls\r".utf8))
        model.sizeChanged(cols: 120, rows: 40)
        XCTAssertEqual(shell.sizes.last, "120x40")
    }

    func testExitEndsTheTabAndRestartStartsANewShell() async {
        let shell = FakeShell()
        let screen = RecordingScreen()
        let model = make(shell, screen)
        await model.start()
        shell.exited?(0)
        XCTAssertEqual(model.phase, .ended(exitStatus: 0))
        model.send(Array("x".utf8))
        XCTAssertTrue(shell.written.isEmpty, "nothing goes to a shell that has gone")
        let oldExit = shell.exited
        await model.start()
        XCTAssertEqual(shell.starts, 2)
        oldExit?(1)
        XCTAssertEqual(model.phase, .running, "the first shell's late exit doesn't end the second")
    }

    func testStartupInputIsTypedOnceWhenTheShellIsUp() async {
        let shell = FakeShell()
        let model = make(shell, RecordingScreen())
        model.startupInput = Array("uptime\r".utf8)
        await model.start()
        XCTAssertEqual(shell.written, Array("uptime\r".utf8))
        shell.exited?(0)
        await model.start()
        XCTAssertEqual(shell.written, Array("uptime\r".utf8), "a restart does not run it again")
    }

    func testAFailedStartIsShown() async {
        let shell = FakeShell()
        shell.failure = "No shell"
        let model = make(shell, RecordingScreen())
        await model.start()
        XCTAssertEqual(model.phase, .failed("No shell"))
    }

    func testCloseTerminatesTheShell() async {
        let shell = FakeShell()
        let model = make(shell, RecordingScreen())
        await model.start()
        model.close()
        XCTAssertEqual(shell.terminated, 1)
        XCTAssertEqual(model.phase, .ended(exitStatus: nil))
    }
}
