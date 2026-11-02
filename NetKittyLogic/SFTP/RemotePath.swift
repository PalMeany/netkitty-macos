import Foundation

/// POSIX paths on the remote side, whatever the local rules are.
enum RemotePath {
    static func join(_ directory: String, _ name: String) -> String {
        directory.hasSuffix("/") ? directory + name : directory + "/" + name
    }

    static func parent(of path: String) -> String {
        guard path != "/" else { return "/" }
        var trimmed = Substring(path)
        while trimmed.count > 1, trimmed.hasSuffix("/") { trimmed = trimmed.dropLast() }
        guard let slash = trimmed.lastIndex(of: "/") else { return "/" }
        return slash == trimmed.startIndex ? "/" : String(trimmed[..<slash])
    }

    /// Path components for a breadcrumb, each with the path it leads to.
    static func crumbs(of path: String) -> [(name: String, path: String)] {
        var result: [(String, String)] = [("/", "/")]
        var current = ""
        for part in path.split(separator: "/") {
            current += "/" + part
            result.append((String(part), current))
        }
        return result
    }

    /// A remote name is what the server says it is. It becomes a local file name only if
    /// it cannot leave the chosen folder: otherwise a hostile server could write anywhere
    /// the app can.
    static func safeLocalName(_ name: String) -> String? {
        guard !name.isEmpty, name != ".", name != "..", name.utf8.count <= 255 else { return nil }
        guard !name.contains("/"), !name.contains("\\") else { return nil }
        guard !name.unicodeScalars.contains(where: UntrustedText.isHidden) else { return nil }
        return name
    }

    /// Where a listed name may be written inside `folder`, or nil when it must be refused.
    /// The name is checked first, then the resolved path, so that this still holds if
    /// `safeLocalName` ever misses something, and a link already sitting in the folder
    /// can't redirect the write somewhere else.
    static func localDestination(for name: String, in folder: URL) -> URL? {
        guard let safe = safeLocalName(name) else { return nil }
        let root = folder.standardizedFileURL.resolvingSymlinksInPath()
        let target = root.appendingPathComponent(safe, isDirectory: false)
        var info = stat()
        if lstat(target.path, &info) == 0, info.st_mode & S_IFMT == S_IFLNK {
            return nil
        }
        let resolved = target.standardizedFileURL.resolvingSymlinksInPath()
        guard resolved.deletingLastPathComponent().path == root.path else { return nil }
        return resolved
    }

    /// `rwxr-xr-x` for the low nine bits.
    static func modeString(_ mode: UInt32) -> String {
        let letters = Array("rwxrwxrwx")
        return String(
            (0..<9).map { bit in
                mode & (1 << UInt32(8 - bit)) != 0 ? letters[bit] : "-"
            })
    }
}
