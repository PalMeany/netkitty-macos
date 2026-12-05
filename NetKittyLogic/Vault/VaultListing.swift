import Foundation

/// Grid or List: how a Vaults section lays out its cards.
enum VaultLayout: String, CaseIterable, Sendable {
    case grid, list
}

/// The Vaults sections with Grid, List and Sort, and where each keeps its choice. Every
/// section keeps its own, so a list of keys does not turn the hosts into a list.
enum VaultViewSection: String, CaseIterable, Sendable {
    case hosts, keychain, forwards, snippets, knownHosts

    /// `hostsLayout` and `hostsSort` are the keys Hosts used before the other sections had
    /// the controls, so a choice made then is kept.
    var layoutKey: String { "\(rawValue)Layout" }
    var sortKey: String { "\(rawValue)Sort" }
}

/// Sorting and tag filters, the same in every Vaults section.
enum VaultListing {
    /// By name, A–z or Z–a, the way Finder compares names (`web-2` before `web-10`). Equal
    /// names keep a stable order through `tiebreak`, so cards never swap places on redraw.
    static func sorted<T>(
        _ items: [T], by sort: HostSort, name: (T) -> String, tiebreak: (T) -> String = { _ in "" }
    ) -> [T] {
        items.sorted { a, b in
            var order = name(a).localizedStandardCompare(name(b))
            if order == .orderedSame { order = tiebreak(a).compare(tiebreak(b)) }
            return sort == .nameAscending ? order == .orderedAscending : order == .orderedDescending
        }
    }

    /// Items with any of the chosen tags, as the Hosts tag filter works. No tags chosen
    /// keeps everything.
    static func tagged<T>(_ items: [T], with chosen: Set<String>, tags: (T) -> [String]) -> [T] {
        guard !chosen.isEmpty else { return items }
        return items.filter { !chosen.isDisjoint(with: tags($0)) }
    }

    /// Every tag in use, once each, in name order, for the filter menu.
    static func allTags<T>(_ items: [T], tags: (T) -> [String]) -> [String] {
        Set(items.flatMap(tags).filter { !$0.isEmpty })
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
