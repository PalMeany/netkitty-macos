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
    }

    /// "folder", "alias", the extension in lower case, or "file", as the Kind column says.
    static func kind(name: String, isDirectory: Bool, isLink: Bool = false) -> String {
        if isLink { return "alias" }
        if isDirectory { return "folder" }
        let ext = (name as NSString).pathExtension.lowercased()
        return ext.isEmpty || name.hasPrefix(".") && !name.dropFirst().contains(".") ? "file" : ext
    }

    /// Folders stay above files whichever way a column sorts, as in Finder and Termius.
    static func sorted<T>(_ items: [T], by sort: Sort, row: (T) -> Row) -> [T] {
        items.sorted { a, b in
            let ra = row(a), rb = row(b)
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
                let ka = kind(name: ra.name, isDirectory: ra.isDirectory)
                let kb = kind(name: rb.name, isDirectory: rb.isDirectory)
                order = ka == kb ? ra.name.localizedStandardCompare(rb.name) : ka.localizedStandardCompare(kb)
            }
            // Ties fall back to the name, so the order never shuffles.
            let settled = order == .orderedSame ? ra.name.localizedStandardCompare(rb.name) : order
            return sort.ascending ? settled == .orderedAscending : settled == .orderedDescending
        }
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

    private static func compare<V: Comparable>(_ a: V, _ b: V) -> ComparisonResult {
        a < b ? .orderedAscending : (a > b ? .orderedDescending : .orderedSame)
    }
}
