import AppKit
import Darwin
import SwiftTerm

/// The user's login shell on this Mac, through SwiftTerm's pseudo-terminal.
@MainActor
final class LocalShellProcess: LocalShell {
    private var process: LocalProcess?
    private var delegate: PtyDelegate?
    /// `TERM` for the shell, from Settings.
    var term = TerminalSettings.defaultTerminalType

    /// The account's shell from the user database, as Terminal uses, else zsh.
    static var loginShell: String {
        if let entry = getpwuid(getuid()), let shell = entry.pointee.pw_shell {
            let path = String(cString: shell)
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return "/bin/zsh"
    }

    func start(
        cols: Int, rows: Int, output: @escaping ([UInt8]) -> Void,
        exited: @escaping (Int32?) -> Void
    ) -> String? {
        terminate()
        let delegate = PtyDelegate(cols: cols, rows: rows, output: output, exited: exited)
        let process = LocalProcess(delegate: delegate, dispatchQueue: .main)
        self.delegate = delegate
        self.process = process
        let shell = Self.loginShell
        var environment = ProcessInfo.processInfo.environment
        environment["TERM"] = term
        environment["COLORTERM"] = "truecolor"
        environment["TERM_PROGRAM"] = "NetKitty"
        environment.removeValue(forKey: "TERM_SESSION_ID")
        // A leading dash makes it a login shell, as Terminal and iTerm start it.
        let result = process.startProcessChecked(
            executable: shell, args: [],
            environment: environment.map { "\($0.key)=\($0.value)" },
            execName: "-" + (shell as NSString).lastPathComponent,
            currentDirectory: FileManager.default.homeDirectoryForCurrentUser.path
        )
        if case .failure(let error) = result {
            self.process = nil
            return "The shell \(shell) could not start: \(error)"
        }
        return nil
    }

    func write(_ bytes: [UInt8]) {
        process?.send(data: bytes[...])
    }

    func resize(cols: Int, rows: Int) {
        guard let process, process.running else { return }
        delegate?.size = (cols, rows)
        var size = winsize(ws_row: UInt16(clamping: rows), ws_col: UInt16(clamping: cols), ws_xpixel: 0, ws_ypixel: 0)
        _ = process.updateWindowSize(&size)
    }

    func terminate() {
        if let process, process.running { process.terminate() }
        process = nil
    }

}

/// A program other than the shell in a pseudo-terminal: Mosh's `mosh-client`. Its
/// environment carries the session key, so nothing here prints or keeps it.
@MainActor
final class LocalProgramProcess: LocalProgram {
    private var process: LocalProcess?
    private var delegate: PtyDelegate?

    func start(
        program: String, arguments: [String], environment: [String: String], cols: Int, rows: Int,
        output: @escaping ([UInt8]) -> Void, exited: @escaping (Int32?) -> Void
    ) -> String? {
        terminate()
        let delegate = PtyDelegate(cols: cols, rows: rows, output: output, exited: exited)
        let process = LocalProcess(delegate: delegate, dispatchQueue: .main)
        self.delegate = delegate
        self.process = process
        let result = process.startProcessChecked(
            executable: program, args: arguments,
            environment: environment.map { "\($0.key)=\($0.value)" },
            execName: nil,
            currentDirectory: FileManager.default.homeDirectoryForCurrentUser.path
        )
        if case .failure = result {
            self.process = nil
            return "\((program as NSString).lastPathComponent) could not start."
        }
        return nil
    }

    func write(_ bytes: [UInt8]) {
        process?.send(data: bytes[...])
    }

    func resize(cols: Int, rows: Int) {
        guard let process, process.running else { return }
        delegate?.size = (cols, rows)
        var size = winsize(ws_row: UInt16(clamping: rows), ws_col: UInt16(clamping: cols), ws_xpixel: 0, ws_ypixel: 0)
        _ = process.updateWindowSize(&size)
    }

    func terminate() {
        if let process, process.running { process.terminate() }
        process = nil
    }
}

/// Called on the main queue, which `LocalProcess` was given.
private final class PtyDelegate: LocalProcessDelegate {
    var size: (cols: Int, rows: Int)
    let output: ([UInt8]) -> Void
    let exited: (Int32?) -> Void

    init(cols: Int, rows: Int, output: @escaping ([UInt8]) -> Void, exited: @escaping (Int32?) -> Void) {
        size = (cols, rows)
        self.output = output
        self.exited = exited
    }

    func processTerminated(_ source: LocalProcess, exitCode: Int32?) {
        MainActor.assumeIsolated { exited(exitCode) }
    }

    func dataReceived(slice: ArraySlice<UInt8>) {
        let bytes = Array(slice)
        MainActor.assumeIsolated { output(bytes) }
    }

    func getWindowSize() -> winsize {
        winsize(ws_row: UInt16(clamping: size.rows), ws_col: UInt16(clamping: size.cols), ws_xpixel: 0, ws_ypixel: 0)
    }
}
