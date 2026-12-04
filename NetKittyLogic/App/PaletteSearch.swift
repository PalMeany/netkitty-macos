import Foundation

/// Ranks palette entries against what was typed: a prefix beats a word start, which beats
/// letters found in order anywhere. Case and diacritics are ignored.
enum PaletteSearch {
    /// `nil` when the text does not match at all. Higher is better.
    static func score(_ query: String, in text: String) -> Int? {
        let needle = fold(query.trimmingCharacters(in: .whitespaces))
        guard !needle.isEmpty else { return 0 }
        let haystack = fold(text)
        if haystack.hasPrefix(needle) { return 1000 - haystack.count }
        let words = haystack.split { !$0.isLetter && !$0.isNumber }
        if words.contains(where: { $0.hasPrefix(needle) }) { return 800 - haystack.count }
        if haystack.contains(needle) { return 600 - haystack.count }
        var remaining = needle[...]
        for character in haystack where character == remaining.first {
            remaining = remaining.dropFirst()
            if remaining.isEmpty { return 300 - haystack.count }
        }
        return nil
    }

    /// The best of several fields, such as a host's name, address and user.
    static func score(_ query: String, in texts: [String]) -> Int? {
        texts.compactMap { score(query, in: $0) }.max()
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

/// Hosts connected to in this session, newest first. Kept in memory only, so the order of
/// someone's connections never reaches the disk unencrypted.
@MainActor
final class RecentHosts {
    private(set) var ids: [String] = []
    let limit: Int

    init(limit: Int = 8) {
        self.limit = limit
    }

    func record(_ id: String) {
        ids.removeAll { $0 == id }
        ids.insert(id, at: 0)
        if ids.count > limit { ids.removeLast(ids.count - limit) }
    }

    func forget() {
        ids = []
    }
}
