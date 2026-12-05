import Foundation

/// Sending a snippet to a terminal, and finding one.
enum SnippetText {
    /// What goes to the shell. Line breaks become carriage returns, as typed keys would.
    /// Pasting leaves the last line for the user to finish; running presses Return.
    static func bytes(for script: String, run: Bool) -> [UInt8] {
        var text = script.replacingOccurrences(of: "\r\n", with: "\n")
        while text.hasSuffix("\n") { text.removeLast() }
        text = text.replacingOccurrences(of: "\n", with: "\r")
        if run { text += "\r" }
        return Array(text.utf8)
    }

    /// Snippets whose label, tags or script hold every word of the query.
    static func filter(_ snippets: [SnippetRecord], query: String) -> [SnippetRecord] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return snippets }
        return snippets.filter { snippet in
            let haystack = ([snippet.label, snippet.script] + snippet.tags).joined(separator: " ")
                .lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
    }

    /// The first line, for a list row.
    static func preview(_ script: String, limit: Int = 80) -> String {
        let line = script.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.count > limit ? String(trimmed.prefix(limit - 1)) + "…" : trimmed
    }
}

/// What NetKitty itself sent to terminals: snippets and commands from the side panel.
/// Keystrokes are never recorded, because a password typed at a prompt would end up here.
struct CommandHistory: Equatable {
    struct Entry: Equatable, Identifiable {
        var id: String { command }
        let command: String
        let hostLabel: String
        let date: Date
    }

    static let limit = 100
    private(set) var entries: [Entry] = []

    init() {}

    /// Newest first. Running a command again moves it to the top.
    mutating func record(_ command: String, hostLabel: String, now: Date = Date()) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        entries.removeAll { $0.command == trimmed }
        entries.insert(Entry(command: trimmed, hostLabel: hostLabel, date: now), at: 0)
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
    }

    func matching(_ query: String) -> [Entry] {
        let query = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return entries }
        return entries.filter { $0.command.lowercased().contains(query) }
    }

    mutating func clear() { entries = [] }
}
