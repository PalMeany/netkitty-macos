import Foundation

/// What both SFTP panes share: the same columns, sort and filter, as in Termius, whatever
/// side of the connection a file is on.
enum FileListing {
    enum Column: String, CaseIterable {
        case name, modified, size, kind
    }

    struct Sort: Equatable {
        var column: Column = .name
        var ascending = true
    }

    /// A row as the table sorts and filters it.
    struct Row: Equatable {
        let name: String
        let isDirectory: Bool
        let modified: Date?
        let size: Int64?
        /// A symbolic link, which the Kind column calls an alias.
        var isLink = false

        init(name: String, isDirectory: Bool, modified: Date?, size: Int64?, isLink: Bool = false) {
            self.name = name
            self.isDirectory = isDirectory
            self.modified = modified
            self.size = size
            self.isLink = isLink
        }

        var kind: String { FileListing.kind(name: name, isDirectory: isDirectory, isLink: isLink) }
    }

    /// "folder", "alias", the extension in lower case, or "file", as the Kind column says.
    static func kind(name: String, isDirectory: Bool, isLink: Bool = false) -> String {
        if isLink { return "alias" }
        if isDirectory { return "folder" }
        let ext = (name as NSString).pathExtension.lowercased()
        return ext.isEmpty || name.hasPrefix(".") && !name.dropFirst().contains(".") ? "file" : ext
    }

    /// Folders stay above files whichever way a column sorts, as in Finder and Termius.
    /// Kind puts aliases next, then plain files, then files by extension. Rows that tie
    /// on the column go by name, A to Z either way, so the order never shuffles.
    static func sorted<T>(_ items: [T], by sort: Sort, row: (T) -> Row) -> [T] {
        let rows = items.map(row)
        let order = rows.indices.sorted { i, j in
            let ra = rows[i], rb = rows[j]
            if ra.isDirectory != rb.isDirectory { return ra.isDirectory }
            let order: ComparisonResult
            switch sort.column {
            case .name:
                order = ra.name.localizedStandardCompare(rb.name)
            case .modified:
                order = compare(ra.modified ?? .distantPast, rb.modified ?? .distantPast)
            case .size:
                order = compare(ra.size ?? -1, rb.size ?? -1)
            case .kind:
                order = compareKinds(ra, rb)
            }
            if order != .orderedSame {
                return sort.ascending ? order == .orderedAscending : order == .orderedDescending
            }
            let byName = ra.name.localizedStandardCompare(rb.name)
            return byName == .orderedSame ? ra.name < rb.name : byName == .orderedAscending
        }
        return order.map { items[$0] }
    }

    /// Folders, aliases, plain files, then extensions A to Z.
    private static func compareKinds(_ a: Row, _ b: Row) -> ComparisonResult {
        func rank(_ row: Row) -> Int {
            if row.isDirectory { return 0 }
            if row.isLink { return 1 }
            return row.kind == "file" ? 2 : 3
        }
        let ra = rank(a), rb = rank(b)
        if ra != rb { return compare(ra, rb) }
        return a.kind.localizedStandardCompare(b.kind)
    }

    /// The Filter field: names holding the text, case aside. Dotfiles go unless shown.
    static func visible<T>(_ items: [T], filter: String, showsHidden: Bool, name: (T) -> String) -> [T] {
        let needle = filter.trimmingCharacters(in: .whitespaces).lowercased()
        return items.filter { item in
            let n = name(item)
            if !showsHidden, n.hasPrefix(".") { return false }
            return needle.isEmpty || n.lowercased().contains(needle)
        }
    }

    /// Why a pane with a filter shows nothing, for its empty state.
    enum FilterResult: Equatable {
        /// Something to show, or no filter typed.
        case showing
        /// Nothing matches. `hidden` counts matches among the hidden files left out.
        case noMatches(hidden: Int)
    }

    static func filterResult<T>(
        _ items: [T], filter: String, showsHidden: Bool, name: (T) -> String
    ) -> FilterResult {
        guard !filter.trimmingCharacters(in: .whitespaces).isEmpty else { return .showing }
        guard visible(items, filter: filter, showsHidden: showsHidden, name: name).isEmpty else { return .showing }
        let hidden = showsHidden ? 0 : visible(items, filter: filter, showsHidden: true, name: name).count
        return .noMatches(hidden: hidden)
    }

    /// What the empty pane says under "No files match".
    static func noMatchesMessage(hidden: Int) -> String {
        switch hidden {
        case 0: "Nothing in this folder has that in its name."
        case 1: "One hidden file matches. Show hidden files to see it."
        default: "\(hidden) hidden files match. Show hidden files to see them."
        }
    }

    private static func compare<V: Comparable>(_ a: V, _ b: V) -> ComparisonResult {
        a < b ? .orderedAscending : (a > b ? .orderedDescending : .orderedSame)
    }
}
