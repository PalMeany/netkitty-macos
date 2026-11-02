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
        guard !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { return nil }
        return name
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
