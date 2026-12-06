import Foundation
import Observation

// Session logs: what a server sends to a terminal, written to a file on this Mac.
//
// Only output is written. Keystrokes never are, so a password typed at a prompt that does
// not echo stays out of the file. Whatever the server echoes back, such as the commands
// typed at a shell prompt, is output and is in the file.

/// Turns a terminal output stream into plain text: escape sequences go, line endings
/// become `\n`, and backspaces and carriage returns edit the line as a terminal would show
/// it, more or less. It keeps its state between chunks, so a sequence split across two
/// reads is still removed.
struct AnsiStripper {
    private enum State {
        case text
        /// After ESC.
        case escape
        /// ESC followed by an intermediate byte, as in `ESC ( B`: one more byte ends it.
        case escapeIntermediate
        /// ESC [ … final byte.
        case csi
        /// OSC, DCS, SOS, PM or APC: a string up to BEL or ESC \.
        case string
        /// ESC inside a string, which may begin ST.
        case stringEscape
    }

    /// A line longer than this is written out in pieces.
    static let lineLimit = 64 * 1024

    private var state = State.text
    private var line: [UInt8] = []
    private var pendingReturn = false

    /// The text that is complete after these bytes: whole lines, each ending in `\n`.
    mutating func feed(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        for byte in bytes {
            switch state {
            case .text:
                text(byte, into: &out)
            case .escape:
                switch byte {
                case 0x5B: state = .csi  // [
                case 0x5D, 0x50, 0x58, 0x5E, 0x5F: state = .string  // ] P X ^ _
                case 0x20...0x2F: state = .escapeIntermediate
                case 0x1B: state = .escape
                default: state = .text
                }
            case .escapeIntermediate:
                if !(0x20...0x2F).contains(byte) { state = .text }
            case .csi:
                if (0x40...0x7E).contains(byte) { state = .text }
                else if byte == 0x1B { state = .escape }
                else if byte == 0x18 || byte == 0x1A { state = .text }
            case .string:
                if byte == 0x07 { state = .text }
                else if byte == 0x1B { state = .stringEscape }
                else if byte == 0x18 || byte == 0x1A { state = .text }
            case .stringEscape:
                state = byte == 0x5C ? .text : (byte == 0x1B ? .stringEscape : .string)
            }
        }
        return out
    }

    /// What is left of the last line, at the end of the session.
    mutating func finish() -> [UInt8] {
        pendingReturn = false
        guard !line.isEmpty else { return [] }
        defer { line.removeAll() }
        return line + [0x0A]
    }

    private mutating func text(_ byte: UInt8, into out: inout [UInt8]) {
        if pendingReturn {
            pendingReturn = false
            if byte != 0x0A {
                // A return on its own goes back to the start of the line, and what follows
                // writes over it: a progress bar, or a prompt drawn again.
                line.removeAll(keepingCapacity: true)
            }
        }
        switch byte {
        case 0x1B:
            state = .escape
        case 0x0A:
            out.append(contentsOf: line)
            out.append(0x0A)
            line.removeAll(keepingCapacity: true)
        case 0x0D:
            pendingReturn = true
        case 0x08:
            removeLastCharacter()
        case 0x09:
            line.append(byte)
        case 0x00...0x1F, 0x7F:
            break
        default:
            line.append(byte)
            if line.count >= Self.lineLimit {
                out.append(contentsOf: line)
                line.removeAll(keepingCapacity: true)
            }
        }
    }

    /// Backspace moves back one character: the last UTF-8 sequence, not one byte of it.
    private mutating func removeLastCharacter() {
        while let last = line.popLast() {
            if last & 0xC0 != 0x80 { return }
        }
    }
}

/// Where logs go and what they are called.
enum SessionLogFiles {
    /// The default folder, inside NetKitty's own data folder.
    static func defaultFolder(dataDirectory: URL) -> URL {
        dataDirectory.appendingPathComponent("Session Logs", isDirectory: true)
    }

    /// A host's name as a folder name: no slashes, no colons, no control characters, not
    /// hidden and not too long.
    static func folderName(forHost label: String) -> String {
        var name = String(
            label.unicodeScalars.map { scalar -> Character in
                if scalar == "/" || scalar == ":" || scalar == "\\" { return "-" }
                if scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value) { return " " }
                return Character(scalar)
            })
        name = name.trimmingCharacters(in: .whitespaces)
        while name.hasPrefix(".") { name.removeFirst() }
        if name.count > 80 { name = String(name.prefix(80)) }
        return name.isEmpty ? "Host" : name
    }

    /// `2026-12-06 14-03-22.log`, in this Mac's time zone.
    static func fileName(startedAt date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        return formatter.string(from: date) + ".log"
    }

    /// A file in `folder` that does not exist yet: the name, or the name with a number.
    static func freeURL(in folder: URL, named name: String) -> URL {
        let base = (name as NSString).deletingPathExtension
        var url = folder.appendingPathComponent(name)
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) \(number).log")
            number += 1
        }
        return url
    }
}

/// Writes one session's output to a file, on a queue of its own so that the terminal never
/// waits for the disk. The file is made with the first output, so a session that never
/// connects leaves nothing behind. Folders are made private to this user, and so is the file.
final class SessionRecorder: @unchecked Sendable {
    let hostLabel: String
    let plainText: Bool
    private let folder: URL
    private let startedAt: Date
    private let queue = DispatchQueue(label: "dev.netkitty.session-log")
    // Touched on `queue` only.
    private var handle: FileHandle?
    private var stripper = AnsiStripper()
    private var failed = false
    private var stopped = false
    private var url: URL?

    /// Told once, on the main queue, when the file is made, or when it could not be.
    var onOpened: (@MainActor @Sendable (URL) -> Void)?
    var onFailed: (@MainActor @Sendable (String) -> Void)?

    /// `folder` is the logs folder; each host has a folder in it.
    init(folder: URL, hostLabel: String, plainText: Bool, startedAt: Date = Date()) {
        self.folder = folder
        self.hostLabel = hostLabel
        self.plainText = plainText
        self.startedAt = startedAt
    }

    func append(_ bytes: [UInt8]) {
        guard !bytes.isEmpty else { return }
        queue.async { [self] in
            guard !stopped, !failed else { return }
            let data = plainText ? stripper.feed(bytes) : bytes
            write(data)
        }
    }

    /// Writes what is left and closes the file. Nothing is written after this.
    func stop() {
        queue.async { [self] in
            guard !stopped else { return }
            // What is still held for its line, a prompt say, goes in too, making the file
            // if nothing else has.
            if plainText, !failed { write(stripper.finish()) }
            stopped = true
            try? handle?.close()
            handle = nil
        }
    }

    /// Waits for every write so far. For tests.
    func waitUntilWritten() {
        queue.sync {}
    }

    /// The file, once it has been made.
    var fileURL: URL? { queue.sync { url } }

    private func write(_ data: [UInt8]) {
        guard !data.isEmpty else { return }
        if handle == nil, !open() { return }
        do {
            try handle?.write(contentsOf: Data(data))
        } catch {
            fail("NetKitty could not write the session log: \(error.localizedDescription)")
        }
    }

    private func open() -> Bool {
        let manager = FileManager.default
        let hostFolder = folder.appendingPathComponent(SessionLogFiles.folderName(forHost: hostLabel), isDirectory: true)
        do {
            try manager.createDirectory(
                at: hostFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let file = SessionLogFiles.freeURL(
                in: hostFolder, named: SessionLogFiles.fileName(startedAt: startedAt))
            guard manager.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                fail("NetKitty could not make a log file in \(hostFolder.path).")
                return false
            }
            handle = try FileHandle(forWritingTo: file)
            url = file
            if let onOpened { DispatchQueue.main.async { MainActor.assumeIsolated { onOpened(file) } } }
            return true
        } catch {
            fail("NetKitty could not make the session log folder: \(error.localizedDescription)")
            return false
        }
    }

    private func fail(_ message: String) {
        failed = true
        try? handle?.close()
        handle = nil
        if let onFailed { DispatchQueue.main.async { MainActor.assumeIsolated { onFailed(message) } } }
    }
}

extension DefaultsKey {
    static let sessionLogByDefault = "sessionLogByDefault"
    static let sessionLogPlainText = "sessionLogPlainText"
    static let sessionLogFolder = "sessionLogFolder"
}

/// Settings → Terminal → Session logs. Kept on this Mac, never synced.
@MainActor
@Observable
final class SessionLogSettings {
    /// Every host's output goes to a file, unless the host says otherwise.
    var logByDefault: Bool { didSet { defaults.set(logByDefault, forKey: DefaultsKey.sessionLogByDefault) } }
    /// Colors and control codes are taken out, so the file reads as plain text.
    var plainText: Bool { didSet { defaults.set(plainText, forKey: DefaultsKey.sessionLogPlainText) } }
    /// A folder the user picked, or empty for the default.
    var folderPath: String { didSet { defaults.set(folderPath, forKey: DefaultsKey.sessionLogFolder) } }

    @ObservationIgnored private let defaults: PreferenceStore
    @ObservationIgnored let defaultFolder: URL

    init(defaults: PreferenceStore, dataDirectory: URL) {
        self.defaults = defaults
        defaultFolder = SessionLogFiles.defaultFolder(dataDirectory: dataDirectory)
        logByDefault = defaults.object(forKey: DefaultsKey.sessionLogByDefault) as? Bool ?? false
        plainText = defaults.object(forKey: DefaultsKey.sessionLogPlainText) as? Bool ?? true
        folderPath = defaults.string(forKey: DefaultsKey.sessionLogFolder) ?? ""
    }

    var folder: URL {
        folderPath.isEmpty ? defaultFolder : URL(fileURLWithPath: folderPath, isDirectory: true)
    }

    /// Whether a new session on this host starts recording. A host's own choice wins; a
    /// local terminal only records when asked.
    func recordsAtStart(host: HostRecord?, isLocal: Bool) -> Bool {
        guard !isLocal else { return false }
        return host?.sessionLogging ?? logByDefault
    }

    func makeRecorder(hostLabel: String) -> SessionRecorder {
        SessionRecorder(folder: folder, hostLabel: hostLabel, plainText: plainText)
    }
}

extension HostRecord {
    static let sessionLogKey = "netkittySessionLog"

    /// This host's own choice about session logs: on, off, or nil to follow Settings.
    var sessionLogging: Bool? {
        get {
            switch ExtraFields.string(Self.sessionLogKey, in: extraJson) {
            case "on": true
            case "off": false
            default: nil
            }
        }
        set {
            extraJson = ExtraFields.setting(
                Self.sessionLogKey, to: newValue.map { $0 ? "on" : "off" }, in: extraJson)
        }
    }
}
