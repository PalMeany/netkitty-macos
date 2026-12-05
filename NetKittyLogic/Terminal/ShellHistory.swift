import Foundation
import Observation

/// A host's own shell history, read on request from `~/.bash_history` and `~/.zsh_history`
/// over SFTP, for the History page of the terminal's side panel. Nothing is typed into or
/// read from the terminal to get it, and nothing of it is written anywhere: it lives in
/// memory until NetKitty locks or quits.
enum ShellHistory {
    struct Entry: Equatable, Identifiable, Sendable {
        var id: String { command }
        let command: String
        /// When it ran, if the file says.
        let date: Date?
    }

    /// One line of a history file, in file order, oldest first.
    struct Parsed: Equatable, Sendable {
        let command: String
        let date: Date?
    }

    /// A command longer than this is more likely pasted data than something to run again.
    static let commandLimit = 4096
    /// The newest this many are kept.
    static let entryLimit = 5000

    // MARK: Parsing

    /// Bash: one command per line. With `HISTTIMEFORMAT` set, a `#1700000000` line before a
    /// command is when it ran.
    static func parseBash(_ data: Data) -> [Parsed] {
        var result: [Parsed] = []
        var pendingDate: Date?
        for line in lines(of: data) {
            if line.hasPrefix("#"), let seconds = TimeInterval(line.dropFirst()), seconds > 0 {
                pendingDate = Date(timeIntervalSince1970: seconds)
                continue
            }
            if let command = clean(line) {
                result.append(Parsed(command: command, date: pendingDate))
            }
            pendingDate = nil
        }
        return result
    }

    /// Zsh, plain or with `EXTENDED_HISTORY`: `: 1700000000:0;command`. A line that ends
    /// in a backslash goes on to the next one, which is how zsh keeps a command of several
    /// lines. Zsh writes some bytes "metafied", 0x83 then the byte XOR 0x20, so the raw
    /// bytes are restored before they are read as text.
    static func parseZsh(_ data: Data) -> [Parsed] {
        var result: [Parsed] = []
        var current: (text: String, date: Date?)?

        func finish() {
            if let current, let command = clean(current.text) {
                result.append(Parsed(command: command, date: current.date))
            }
            current = nil
        }

        for line in lines(of: unmetafy(data)) {
            var text = line
            var date: Date?
            if current == nil, let (seconds, rest) = extendedHeader(line) {
                date = Date(timeIntervalSince1970: seconds)
                text = rest
            }
            let continues = text.hasSuffix("\\") && !text.hasSuffix("\\\\")
            if continues { text.removeLast() }
            if current == nil {
                current = (text, date)
            } else {
                current?.text += "\n" + text
            }
            if !continues { finish() }
        }
        finish()
        return result
    }

    /// `: 1700000000:0;rest` → (1700000000, rest).
    private static func extendedHeader(_ line: String) -> (TimeInterval, String)? {
        guard line.hasPrefix(": "), let semicolon = line.firstIndex(of: ";") else { return nil }
        let header = line[line.index(line.startIndex, offsetBy: 2)..<semicolon]
        let parts = header.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let seconds = TimeInterval(parts[0]), Int(parts[1]) != nil else { return nil }
        return (seconds, String(line[line.index(after: semicolon)...]))
    }

    static func unmetafy(_ data: Data) -> Data {
        guard data.contains(0x83) else { return data }
        var out = Data(capacity: data.count)
        var meta = false
        for byte in data {
            if meta {
                out.append(byte ^ 0x20)
                meta = false
            } else if byte == 0x83 {
                meta = true
            } else {
                out.append(byte)
            }
        }
        return out
    }

    private static func lines(of data: Data) -> [String] {
        // "\r\n" is one Character in Swift, so it is made "\n" before splitting.
        String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
    }

    /// The command as it can go back to a shell, or nil. Control characters other than line
    /// breaks and tabs could drive the terminal, and bytes that are not UTF-8 are not a
    /// command typed at a prompt, so such lines are left out.
    static func clean(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= commandLimit else { return nil }
        for scalar in trimmed.unicodeScalars {
            if scalar == "\n" || scalar == "\t" { continue }
            if scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value) || scalar == "\u{FFFD}" {
                return nil
            }
        }
        return trimmed
    }

    // MARK: Merging

    /// Both files as one list, newest first, each command once at its newest. A line with a
    /// time sorts by it; one without takes its file's modification time, in file order, so
    /// the newer file's commands come first.
    static func merge(_ sources: [(entries: [Parsed], modified: Date?)], limit: Int = entryLimit) -> [Entry] {
        var keyed: [(key: Double, order: Int, entry: Parsed)] = []
        var order = 0
        for source in sources {
            let base = (source.modified ?? Date(timeIntervalSince1970: 0)).timeIntervalSince1970
            let count = source.entries.count
            for (index, entry) in source.entries.enumerated() {
                let key = entry.date?.timeIntervalSince1970 ?? base - Double(count - index) * 0.001
                keyed.append((key, order, entry))
                order += 1
            }
        }
        keyed.sort { $0.key != $1.key ? $0.key > $1.key : $0.order > $1.order }
        var seen = Set<String>()
        var result: [Entry] = []
        for item in keyed where seen.insert(item.entry.command).inserted {
            result.append(Entry(command: item.entry.command, date: item.entry.date))
            if result.count == limit { break }
        }
        return result
    }

    /// Entries holding every word of the query, case aside.
    static func matching(_ entries: [Entry], query: String) -> [Entry] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return entries }
        return entries.filter { entry in
            let command = entry.command.lowercased()
            return words.allSatisfy { command.contains($0) }
        }
    }
}

// MARK: Reading the files

extension ShellHistory {
    /// Larger files are left alone: a history file that big is not worth the download.
    static let fileLimit: UInt64 = 8 * 1024 * 1024

    struct Loaded: Equatable, Sendable {
        let entries: [Entry]
        /// The files read, by name.
        let files: [String]
        /// Files left out, and why.
        let skipped: [String]
    }

    static var files: [(name: String, shell: @Sendable (Data) -> [Parsed])] {
        [(".zsh_history", { parseZsh($0) }), (".bash_history", { parseBash($0) })]
    }

    /// Reads both files from the home folder. Each is downloaded to a private folder in
    /// `scratch`, read and deleted at once; a file that is missing, not a file or too big
    /// is skipped.
    static func load(from sftp: SftpSessionProtocol, scratch: URL) async throws -> Loaded {
        let home = try await sftp.canonicalize(path: ".")
        let folder = scratch.appendingPathComponent("netkitty-history-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }

        var sources: [(entries: [Parsed], modified: Date?)] = []
        var read: [String] = []
        var skipped: [String] = []
        for file in files {
            let path = home == "/" ? "/\(file.name)" : "\(home)/\(file.name)"
            guard let info = try? await sftp.stat(path: path) else { continue }
            guard info.kind == .file, !info.unsafeName else {
                skipped.append("\(file.name) is not a file")
                continue
            }
            if let size = info.size, size > fileLimit {
                skipped.append("\(file.name) is over 8 MB")
                continue
            }
            let local = folder.appendingPathComponent(file.name.replacingOccurrences(of: ".", with: "_"))
            do {
                _ = try await sftp.download(remotePath: path, localPath: local.path, delegate: nil, cancel: nil)
                let data = try Data(contentsOf: local)
                try? FileManager.default.removeItem(at: local)
                guard UInt64(data.count) <= fileLimit else {
                    skipped.append("\(file.name) is over 8 MB")
                    continue
                }
                sources.append((file.shell(data), info.modifiedSecs.map { Date(timeIntervalSince1970: TimeInterval($0)) }))
                read.append(file.name)
            } catch {
                try? FileManager.default.removeItem(at: local)
                skipped.append("\(file.name) could not be read")
            }
        }
        return Loaded(entries: merge(sources), files: read, skipped: skipped)
    }
}

/// What has been read from each host's history files, for as long as NetKitty is
/// unlocked. Loading is on request only: the user presses Load from server.
@MainActor
@Observable
final class HostHistoryCache {
    enum State: Equatable {
        case loading
        case loaded(ShellHistory.Loaded)
        case failed(String)
    }

    private(set) var states: [String: State] = [:]
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]

    func state(for hostId: String) -> State? { states[hostId] }

    /// Opens an SFTP channel with `open`, reads both files and closes it again.
    func load(
        hostId: String, scratch: URL = FileManager.default.temporaryDirectory,
        open: @escaping @MainActor () async throws -> SftpSessionProtocol
    ) {
        guard states[hostId] != .loading else { return }
        states[hostId] = .loading
        tasks[hostId] = Task { [weak self] in
            let state: State
            do {
                let sftp = try await open()
                do {
                    let loaded = try await ShellHistory.load(from: sftp, scratch: scratch)
                    try? await sftp.close()
                    state = .loaded(loaded)
                } catch {
                    try? await sftp.close()
                    throw error
                }
            } catch {
                state = .failed(error.isUserChoice ? "Cancelled." : error.displayMessage)
            }
            guard let self, !Task.isCancelled else { return }
            self.states[hostId] = state
            self.tasks[hostId] = nil
        }
    }

    #if DEBUG
        /// For the offscreen screen renderer only.
        func setStateForRendering(_ state: State?, hostId: String) { states[hostId] = state }
    #endif

    /// Forgets every host's history, as locking does.
    func clear() {
        tasks.values.forEach { $0.cancel() }
        tasks = [:]
        states = [:]
    }
}
