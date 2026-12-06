import Foundation
import XCTest

@testable import NetKittyLogic

@MainActor
private final class EchoShell: LocalShell {
    var output: (([UInt8]) -> Void)?
    private(set) var written: [UInt8] = []

    func start(
        cols: Int, rows: Int, output: @escaping ([UInt8]) -> Void, exited: @escaping (Int32?) -> Void
    ) -> String? {
        self.output = output
        return nil
    }

    func write(_ bytes: [UInt8]) { written += bytes }
    func resize(cols: Int, rows: Int) {}
    func terminate() {}
}

final class AnsiStripperTests: XCTestCase {
    private func strip(_ chunks: [String], finish: Bool = true) -> String {
        var stripper = AnsiStripper()
        var out: [UInt8] = []
        for chunk in chunks { out += stripper.feed(Array(chunk.utf8)) }
        if finish { out += stripper.finish() }
        return String(decoding: out, as: UTF8.self)
    }

    func testColorsAndCursorMovesGo() {
        XCTAssertEqual(strip(["\u{1B}[1;32mok\u{1B}[0m done\r\n"]), "ok done\n")
        XCTAssertEqual(strip(["a\u{1B}[2K\u{1B}[10;4Hb\n"]), "ab\n")
        XCTAssertEqual(strip(["\u{1B}(Bplain\u{1B}=\u{1B}>\n"]), "plain\n")
    }

    func testTitlesAndOtherStringsGoWithEitherEnding() {
        XCTAssertEqual(strip(["\u{1B}]0;user@host: ~\u{07}$ ls\n"]), "$ ls\n")
        XCTAssertEqual(strip(["\u{1B}]7;file://host/tmp\u{1B}\\$ pwd\n"]), "$ pwd\n")
        XCTAssertEqual(strip(["\u{1B}P+q544e\u{1B}\\x\n"]), "x\n")
    }

    func testASequenceSplitAcrossReadsStillGoes() {
        XCTAssertEqual(strip(["red: \u{1B}[3", "1mR\u{1B}", "[0m\n"]), "red: R\n")
        XCTAssertEqual(strip(["\u{1B}]0;ti", "tle\u{07}x\n"]), "x\n")
    }

    func testBackspaceAndReturnEditTheLine() {
        // Echoed typing with a correction, as a shell redraws it.
        XCTAssertEqual(strip(["lss\u{08} \u{08}\u{08}s -l\r\n"]), "ls -l\n")
        // A progress bar redrawn on the same line keeps its last state.
        XCTAssertEqual(strip(["10%\r50%\r100%\n"]), "100%\n")
        // Backspace removes a whole character, not one byte of it.
        XCTAssertEqual(strip(["añ\u{08}b\n"]), "ab\n")
    }

    func testOnlyWholeLinesComeOutUntilTheEnd() {
        var stripper = AnsiStripper()
        XCTAssertEqual(stripper.feed(Array("one\ntw".utf8)), Array("one\n".utf8))
        XCTAssertEqual(stripper.feed(Array("o".utf8)), [])
        XCTAssertEqual(stripper.finish(), Array("two\n".utf8))
        XCTAssertEqual(stripper.finish(), [])
    }

    func testOtherControlCharactersGoAndTabsStay() {
        XCTAssertEqual(strip(["a\u{07}\tb\u{00}c\u{7F}\n"]), "a\tbc\n")
    }
}

final class SessionLogFilesTests: XCTestCase {
    func testFolderNamesAreSafe() {
        XCTAssertEqual(SessionLogFiles.folderName(forHost: "web-1"), "web-1")
        XCTAssertEqual(SessionLogFiles.folderName(forHost: "root@10.0.0.1:22"), "root@10.0.0.1-22")
        XCTAssertEqual(SessionLogFiles.folderName(forHost: "../../etc"), "-..-etc")
        XCTAssertEqual(SessionLogFiles.folderName(forHost: ".hidden"), "hidden")
        XCTAssertEqual(SessionLogFiles.folderName(forHost: "  "), "Host")
        XCTAssertEqual(SessionLogFiles.folderName(forHost: "a\u{1B}b\nc"), "a b c")
        XCTAssertEqual(SessionLogFiles.folderName(forHost: String(repeating: "x", count: 200)).count, 80)
    }

    func testFileNamesSortByDate() {
        let date = Date(timeIntervalSince1970: 1_765_000_000)
        XCTAssertEqual(
            SessionLogFiles.fileName(startedAt: date, timeZone: TimeZone(identifier: "UTC")!),
            "2025-12-06 05-46-40.log")
    }

    func testANameThatIsTakenGetsANumber() throws {
        let folder = testFolder("netkitty-logs-")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertEqual(SessionLogFiles.freeURL(in: folder, named: "a.log").lastPathComponent, "a.log")
        FileManager.default.createFile(atPath: folder.appendingPathComponent("a.log").path, contents: nil)
        XCTAssertEqual(SessionLogFiles.freeURL(in: folder, named: "a.log").lastPathComponent, "a 2.log")
    }
}

final class SessionRecorderTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        folder = testFolder("netkitty-logs-")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func contents(_ recorder: SessionRecorder) throws -> String {
        recorder.waitUntilWritten()
        let url = try XCTUnwrap(recorder.fileURL)
        return try String(contentsOf: url, encoding: .utf8)
    }

    func testNothingIsMadeUntilThereIsOutput() {
        let recorder = SessionRecorder(folder: folder, hostLabel: "web-1", plainText: false)
        recorder.stop()
        recorder.waitUntilWritten()
        XCTAssertNil(recorder.fileURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testRawKeepsEveryByteInAPrivateFile() throws {
        let start = Date(timeIntervalSince1970: 1_765_000_000)
        let recorder = SessionRecorder(folder: folder, hostLabel: "web/1", plainText: false, startedAt: start)
        recorder.append(Array("\u{1B}[32mok\u{1B}[0m\r\n".utf8))
        recorder.append(Array("tail".utf8))
        recorder.stop()
        recorder.append(Array("after stop".utf8))
        XCTAssertEqual(try contents(recorder), "\u{1B}[32mok\u{1B}[0m\r\ntail")
        let url = try XCTUnwrap(recorder.fileURL)
        XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, "web-1")
        XCTAssertEqual(url.lastPathComponent, SessionLogFiles.fileName(startedAt: start))
        let fileMode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(fileMode, 0o600)
        let folderMode = try FileManager.default.attributesOfItem(
            atPath: url.deletingLastPathComponent().path)[.posixPermissions] as? Int
        XCTAssertEqual(folderMode, 0o700)
    }

    func testPlainTextStripsAndWritesTheLastLineAtStop() throws {
        let recorder = SessionRecorder(folder: folder, hostLabel: "db", plainText: true)
        recorder.append(Array("\u{1B}[1mbold\u{1B}[0m\r\n$ ".utf8))
        recorder.waitUntilWritten()
        XCTAssertEqual(try contents(recorder), "bold\n")
        recorder.stop()
        XCTAssertEqual(try contents(recorder), "bold\n$ \n")
    }

    /// Found live: a recording of only a redrawn prompt, with no line end, left no file.
    func testPlainTextWithOnlyAPromptStillMakesAFileAtStop() throws {
        let recorder = SessionRecorder(folder: folder, hostLabel: "db", plainText: true)
        recorder.append(Array("\u{1B}[H\u{1B}[2Juser@host ~ % ".utf8))
        recorder.waitUntilWritten()
        XCTAssertNil(recorder.fileURL)
        recorder.stop()
        XCTAssertEqual(try contents(recorder), "user@host ~ % \n")
    }

    func testTwoSessionsStartedTogetherGetTwoFiles() throws {
        let start = Date()
        let a = SessionRecorder(folder: folder, hostLabel: "h", plainText: false, startedAt: start)
        let b = SessionRecorder(folder: folder, hostLabel: "h", plainText: false, startedAt: start)
        a.append([0x61])
        a.waitUntilWritten()
        b.append([0x62])
        XCTAssertEqual(try contents(a), "a")
        XCTAssertEqual(try contents(b), "b")
        XCTAssertNotEqual(a.fileURL, b.fileURL)
    }
}

@MainActor
final class SessionLogSettingsTests: XCTestCase {
    func testDefaultsAndTheHostsOwnChoice() {
        let data = URL(fileURLWithPath: "/tmp/nk-data", isDirectory: true)
        let settings = SessionLogSettings(defaults: MemoryPreferences(), dataDirectory: data)
        XCTAssertFalse(settings.logByDefault)
        XCTAssertTrue(settings.plainText)
        XCTAssertEqual(settings.folder.path, "/tmp/nk-data/Session Logs")
        settings.folderPath = "/tmp/elsewhere"
        XCTAssertEqual(settings.folder.path, "/tmp/elsewhere")

        var host = HostRecord.draft(groupId: nil)
        XCTAssertNil(host.sessionLogging)
        XCTAssertFalse(settings.recordsAtStart(host: host, isLocal: false))
        settings.logByDefault = true
        XCTAssertTrue(settings.recordsAtStart(host: host, isLocal: false))
        XCTAssertFalse(settings.recordsAtStart(host: nil, isLocal: true), "a local shell records only when asked")
        host.sessionLogging = false
        XCTAssertFalse(settings.recordsAtStart(host: host, isLocal: false))
        settings.logByDefault = false
        host.sessionLogging = true
        XCTAssertTrue(settings.recordsAtStart(host: host, isLocal: false))
        XCTAssertTrue(host.extraJson.contains("netkittySessionLog"))
        host.sessionLogging = nil
        XCTAssertNil(host.sessionLogging)
    }

    func testSettingsAreKept() {
        let defaults = MemoryPreferences()
        let data = URL(fileURLWithPath: "/tmp/nk-data", isDirectory: true)
        let settings = SessionLogSettings(defaults: defaults, dataDirectory: data)
        settings.logByDefault = true
        settings.plainText = false
        settings.folderPath = "/tmp/x"
        let again = SessionLogSettings(defaults: defaults, dataDirectory: data)
        XCTAssertTrue(again.logByDefault)
        XCTAssertFalse(again.plainText)
        XCTAssertEqual(again.folderPath, "/tmp/x")
    }
}

@MainActor
final class SessionRecordingModelTests: XCTestCase {
    func testOnlyOutputIsRecordedNeverInput() async throws {
        let folder = testFolder("netkitty-logs-")
        defer { try? FileManager.default.removeItem(at: folder) }
        let shell = EchoShell()
        let model = TerminalSessionModel(local: shell, label: "Local", pool: ConnectionPool(), screen: RecordingScreen())
        await model.start()
        shell.output?(Array("before\n".utf8))
        let recorder = SessionRecorder(folder: folder, hostLabel: "Local", plainText: false)
        model.startRecording(recorder)
        XCTAssertTrue(model.isRecording)
        // A password typed at a prompt that does not echo.
        model.send(Array("hunter2\r".utf8))
        shell.output?(Array("\r\nwelcome\n".utf8))
        model.stopRecording()
        XCTAssertFalse(model.isRecording)
        shell.output?(Array("after\n".utf8))
        recorder.waitUntilWritten()
        let text = try String(contentsOf: XCTUnwrap(recorder.fileURL), encoding: .utf8)
        XCTAssertEqual(text, "\r\nwelcome\n")
        XCTAssertFalse(text.contains("hunter2"))
        XCTAssertEqual(shell.written, Array("hunter2\r".utf8))
        // The model hears about the file on the main queue.
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertNil(model.recordingFile, "a stopped recording no longer reports its file")
    }

    func testAFailureStopsRecordingAndSaysWhy() async throws {
        let file = testFolder("netkitty-not-a-folder-")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: file.path, contents: Data())
        defer { try? FileManager.default.removeItem(at: file) }
        let shell = EchoShell()
        let model = TerminalSessionModel(local: shell, label: "Local", pool: ConnectionPool(), screen: RecordingScreen())
        await model.start()
        model.startRecording(SessionRecorder(folder: file, hostLabel: "h", plainText: false))
        shell.output?(Array("x".utf8))
        for _ in 0..<50 where model.recordingError == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotNil(model.recordingError)
        XCTAssertFalse(model.isRecording)
    }
}
