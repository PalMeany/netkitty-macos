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

/// A snippet's package: the folder it is listed under. It lives in `extraJson`, which the
/// core keeps as it is and other clients pass through, so no schema change is needed.
extension SnippetRecord {
    static let packageKey = "netkittyPackage"

    var package: String? {
        get {
            guard let data = extraJson.data(using: .utf8),
                let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let value = object[Self.packageKey] as? String
            else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? nil : trimmed
        }
        set {
            var object: [String: Any] = [:]
            if let data = extraJson.data(using: .utf8),
                let existing = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            {
                object = existing
            }
            let trimmed = newValue?.trimmingCharacters(in: .whitespaces) ?? ""
            object[Self.packageKey] = trimmed.isEmpty ? nil : trimmed
            if object.isEmpty {
                extraJson = ""
            } else if let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
                let text = String(data: data, encoding: .utf8)
            {
                extraJson = text
            }
        }
    }
}

extension SnippetText {
    /// Snippets with no package first, then each package by name.
    static func grouped(_ snippets: [SnippetRecord]) -> [(package: String?, snippets: [SnippetRecord])] {
        let byPackage = Dictionary(grouping: snippets) { $0.package }
        let names = byPackage.keys.compactMap { $0 }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var result: [(String?, [SnippetRecord])] = []
        if let loose = byPackage[nil] { result.append((nil, loose)) }
        for name in names { result.append((name, byPackage[name] ?? [])) }
        return result
    }

    static func packages(_ snippets: [SnippetRecord]) -> [String] {
        Array(Set(snippets.compactMap(\.package)))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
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
