import Foundation
import Observation

// Command autocomplete, without AI: while a command is typed at a shell prompt, suggest how
// it goes on, from what this session ran, from the host's own shell history, and from the
// files in the folder the current word points at.
//
// What is typed is read back from the screen, not from the keys: a password typed at a
// prompt that does not echo never reaches the screen, so it is never seen here. A suggestion
// only ever adds characters after the cursor, and only when the user accepts it.

/// The shell prompt on the cursor's line, and the command typed after it.
enum PromptLine {
    struct Reading: Equatable, Sendable {
        /// The prompt, up to and with its last character, such as `user@host:~/src$`.
        let prompt: String
        /// What has been typed after the prompt, up to the cursor.
        let input: String
    }

    /// How common prompts end. The first one on the line is taken as the prompt's end.
    static let terminators = ["$ ", "# ", "% ", "> ", "❯ ", "➜ ", "λ ", "» "]
    /// A longer prompt is more likely output than a prompt.
    static let promptLimit = 160

    /// The prompt and command on the cursor's line: `beforeCursor` is the line up to the
    /// cursor, `afterCursor` the rest of it. Nil when the line doesn't look like a prompt,
    /// or when the cursor is not at the end of what was typed.
    static func read(beforeCursor: String, afterCursor: String = "") -> Reading? {
        guard afterCursor.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        var best: Range<String.Index>?
        for terminator in terminators {
            if let range = beforeCursor.range(of: terminator), range.lowerBound < (best?.lowerBound ?? beforeCursor.endIndex) {
                best = range
            }
        }
        guard let best else { return nil }
        let promptEnd = beforeCursor.index(before: best.upperBound)
        let prompt = String(beforeCursor[..<promptEnd])
        guard prompt.count <= promptLimit else { return nil }
        let input = String(beforeCursor[best.upperBound...])
        guard !input.contains(where: { $0.unicodeScalars.contains { $0.value < 0x20 } }) else { return nil }
        return Reading(prompt: prompt, input: input)
    }

    /// The folder the prompt shows, when it shows a path: `user@host:~/src$` gives `~/src`,
    /// `user@host /var/log %` gives `/var/log`. A bare folder name, as in `[user@host src]$`,
    /// can't be found from here, so it gives nil.
    static func directory(inPrompt prompt: String) -> String? {
        let separators: Set<Character> = [" ", ":", "[", "]", "(", ")", "@"]
        let tokens = prompt.split(whereSeparator: { separators.contains($0) }).map(String.init)
        for token in tokens.reversed() {
            var candidate = token
            while let last = candidate.last, "$#%>❯➜λ»".contains(last), candidate.count > 1 {
                candidate.removeLast()
            }
            if candidate == "~" || candidate.hasPrefix("~/") || candidate.hasPrefix("/") {
                return candidate
            }
        }
        return nil
    }

    /// The path from an OSC 7 report, `file://host/path`, which a shell sends when its
    /// folder changes.
    static func directory(fromOSC7 report: String) -> String? {
        guard let url = URL(string: report), url.scheme == "file" else {
            return report.hasPrefix("/") ? report : nil
        }
        let path = url.path
        return path.isEmpty ? nil : path
    }
}

enum Autocomplete {
    struct Suggestion: Equatable, Identifiable, Sendable {
        enum Source: Equatable, Sendable {
            /// Run earlier in this session.
            case session
            /// From the host's shell history files.
            case history
            /// A file or folder.
            case path(isDirectory: Bool)
            /// Suggested by the AI model in Settings.
            case ai
        }

        var id: String { "\(source)|\(text)" }
        /// What the row shows: the whole command, or the file's name.
        let text: String
        /// What accepting it types: only what comes after the cursor.
        let insertion: String
        let source: Source
    }

    static let limit = 6

    // MARK: Commands

    /// Commands that start with what is typed, the session's own first, newest first, each
    /// once. A command of several lines is left out: accepting it would run its first line.
    static func commandSuggestions(
        input: String, session: [String], history: [String], limit: Int = limit
    ) -> [Suggestion] {
        guard !input.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        var seen = Set<String>()
        var result: [Suggestion] = []
        for (commands, source) in [(session, Suggestion.Source.session), (history, .history)] {
            for command in commands where result.count < limit {
                guard command.count > input.count, command.hasPrefix(input), !command.contains("\n"),
                    seen.insert(command).inserted
                else { continue }
                result.append(Suggestion(text: command, insertion: String(command.dropFirst(input.count)), source: source))
            }
        }
        return result
    }

    // MARK: Paths

    /// The word the cursor is in: everything after the last space that is not escaped.
    static func currentWord(_ input: String) -> (word: String, isFirst: Bool) {
        var start = input.startIndex
        var index = input.startIndex
        var escaped = false
        while index < input.endIndex {
            let character = input[index]
            if escaped {
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == " " {
                start = input.index(after: index)
            }
            index = input.index(after: index)
        }
        let before = input[..<start].trimmingCharacters(in: .whitespaces)
        return (String(input[start...]), before.isEmpty)
    }

    struct PathRequest: Equatable, Sendable {
        /// The folder to list, as typed: empty for the current folder, `~/x/`, `/etc/`, `src/`.
        let directory: String
        /// The start of the name, as typed, with any escapes.
        let typedName: String
        /// Folders only, as after `cd`.
        let foldersOnly: Bool
    }

    /// Commands whose arguments are folders.
    static let folderCommands: Set<String> = ["cd", "pushd", "rmdir"]

    /// A file or folder name is worth suggesting when the word is an argument, or looks like
    /// a path itself. The command's own name is not.
    static func pathRequest(input: String) -> PathRequest? {
        let (word, isFirst) = currentWord(input)
        guard !word.isEmpty else { return nil }
        // Quotes and variables are the shell's to expand.
        guard !word.contains(where: { "\"'$`*?{".contains($0) }) else { return nil }
        guard !isFirst || word.contains("/") else { return nil }
        let command = input.split(separator: " ").first.map(String.init) ?? ""
        let directory: String
        let typedName: String
        if let slash = word.lastIndex(of: "/") {
            directory = String(word[...slash])
            typedName = String(word[word.index(after: slash)...])
        } else if word == "~" {
            return nil
        } else {
            directory = ""
            typedName = word
        }
        return PathRequest(directory: directory, typedName: typedName, foldersOnly: folderCommands.contains(command))
    }

    /// The folder to list on the server for a request. `cwd` is where the shell is, if
    /// known, and may start with `~`; `home` is the home folder. Nil when it can't be told.
    static func resolve(_ request: PathRequest, cwd: String?, home: String) -> String? {
        func expand(_ path: String) -> String {
            if path == "~" { return home }
            if path.hasPrefix("~/") { return RemotePath.join(home, String(path.dropFirst(2))) }
            return path
        }
        let typed = unescape(request.directory)
        if typed.hasPrefix("/") { return normalize(typed) }
        if typed.hasPrefix("~") {
            // `~user/` is another user's home, which is not known here.
            guard typed == "~" || typed.hasPrefix("~/") else { return nil }
            return normalize(expand(typed))
        }
        let base = expand(cwd ?? "~")
        guard base.hasPrefix("/") else { return nil }
        return normalize(typed.isEmpty ? base : RemotePath.join(base, typed))
    }

    /// `/a/./b/../c/` → `/a/c`.
    static func normalize(_ path: String) -> String {
        var parts: [Substring] = []
        for part in path.split(separator: "/") {
            switch part {
            case ".": continue
            case "..": _ = parts.popLast()
            default: parts.append(part)
            }
        }
        return "/" + parts.joined(separator: "/")
    }

    /// Names in the folder that start with what was typed. Hidden ones only when the name
    /// typed starts with a dot. A folder's suggestion ends in a slash.
    static func pathSuggestions(
        _ entries: [(name: String, isDirectory: Bool)], request: PathRequest, limit: Int = limit
    ) -> [Suggestion] {
        let typed = unescape(request.typedName)
        let showHidden = typed.hasPrefix(".")
        let matches = entries
            .filter { entry in
                entry.name != "." && entry.name != ".." && entry.name.hasPrefix(typed) && entry.name != typed
                    && (showHidden || !entry.name.hasPrefix("."))
                    && (!request.foldersOnly || entry.isDirectory)
                    && !entry.name.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
            }
            .sorted { a, b in
                a.isDirectory != b.isDirectory
                    ? a.isDirectory : a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        var result: [Suggestion] = []
        for entry in matches where result.count < limit {
            let full = escape(entry.name) + (entry.isDirectory ? "/" : "")
            guard full.hasPrefix(request.typedName) else { continue }
            result.append(
                Suggestion(
                    text: entry.name + (entry.isDirectory ? "/" : ""),
                    insertion: String(full.dropFirst(request.typedName.count)),
                    source: .path(isDirectory: entry.isDirectory)))
        }
        return result
    }

    /// A name as the shell reads it: spaces and other special characters get a backslash.
    static func escape(_ name: String) -> String {
        let plain = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-+@%,:=/")
        var out = ""
        for character in name {
            if !plain.contains(character), character.isASCII { out.append("\\") }
            out.append(character)
        }
        return out
    }

    static func unescape(_ text: String) -> String {
        var out = ""
        var escaped = false
        for character in text {
            if !escaped, character == "\\" {
                escaped = true
                continue
            }
            escaped = false
            out.append(character)
        }
        return out
    }
}

/// The commands this session ran, read off the screen when Return was pressed at a prompt.
/// In memory only, and gone with the tab.
struct SessionCommands: Equatable {
    static let limit = 200
    private(set) var commands: [String] = []

    /// Newest first; running a command again moves it to the top.
    mutating func record(_ input: String) {
        let command = input.trimmingCharacters(in: .whitespaces)
        guard !command.isEmpty, command.count <= ShellHistory.commandLimit,
            ShellHistory.clean(command) == command
        else { return }
        commands.removeAll { $0 == command }
        commands.insert(command, at: 0)
        if commands.count > Self.limit { commands.removeLast() }
    }
}

/// Lists folders for path suggestions, a little at a time: each folder is read once and kept
/// for a short while, so typing a name does not list the folder at every key.
@MainActor
final class PathListingCache {
    typealias Entry = (name: String, isDirectory: Bool)

    private let ttl: TimeInterval
    private let now: () -> Date
    private var listings: [String: (entries: [Entry], at: Date)] = [:]
    private var home: String?

    init(ttl: TimeInterval = 15, now: @escaping () -> Date = Date.init) {
        self.ttl = ttl
        self.now = now
    }

    /// The home folder, asked once.
    func home(_ resolve: () async throws -> String) async throws -> String {
        if let home { return home }
        let resolved = try await resolve()
        home = resolved
        return resolved
    }

    func entries(in path: String, list: (String) async throws -> [RemoteEntry]) async throws -> [Entry] {
        if let cached = listings[path], now().timeIntervalSince(cached.at) < ttl { return cached.entries }
        let entries = try await list(path)
            .filter { !$0.unsafeName }
            .prefix(5000)
            .map { (name: $0.name, isDirectory: $0.kind == .directory) }
        listings[path] = (Array(entries), now())
        if listings.count > 64 { listings.removeAll() }
        return Array(entries)
    }

    func clear() {
        listings = [:]
        home = nil
    }
}

extension DefaultsKey {
    static let autocompleteEnabled = "autocompleteEnabled"
    static let autocompleteServerHistory = "autocompleteServerHistory"
    static let autocompleteAI = "autocompleteAI"
}

/// Settings → Terminal → Autocomplete. Off until turned on.
@MainActor
@Observable
final class AutocompleteSettings {
    var enabled: Bool { didSet { defaults.set(enabled, forKey: DefaultsKey.autocompleteEnabled) } }
    /// Reads the host's shell history files once, over SFTP, for suggestions.
    var useServerHistory: Bool {
        didSet { defaults.set(useServerHistory, forKey: DefaultsKey.autocompleteServerHistory) }
    }
    /// Asks the AI model in Settings → AI for a suggestion too, after a pause in typing.
    var useAI: Bool { didSet { defaults.set(useAI, forKey: DefaultsKey.autocompleteAI) } }

    @ObservationIgnored private let defaults: PreferenceStore

    init(defaults: PreferenceStore) {
        self.defaults = defaults
        enabled = defaults.object(forKey: DefaultsKey.autocompleteEnabled) as? Bool ?? false
        useServerHistory = defaults.object(forKey: DefaultsKey.autocompleteServerHistory) as? Bool ?? true
        useAI = defaults.object(forKey: DefaultsKey.autocompleteAI) as? Bool ?? false
    }
}
