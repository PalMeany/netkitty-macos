import Foundation

/// MobaXterm's "Export all sessions to file": an INI file with one `[Bookmarks…]` section
/// per folder. `SubRep` is the folder's path with backslashes, and each other line is a
/// session: `name=#icon#type%host%port%user%…#terminal settings#…`.
enum MobaXtermImport {
    static func parse(_ text: String) -> HostImportParse {
        var result = HostImportParse(hosts: [])
        var inBookmarks = false
        var folder: [String] = []

        for raw in ImportText.lines(text) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") && line.hasSuffix("]") {
                let section = line.dropFirst().dropLast().lowercased()
                inBookmarks = section == "bookmarks" || section.hasPrefix("bookmarks_")
                folder = []
                continue
            }
            guard inBookmarks, let equals = line.firstIndex(of: "=") else { continue }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            switch key {
            case "SubRep":
                folder = value.split(separator: "\\").map {
                    $0.trimmingCharacters(in: .whitespaces)
                }.filter { !$0.isEmpty }
            case "ImgNum":
                continue
            default:
                guard value.hasPrefix("#") else { continue }
                if let host = session(named: key, value, folder: folder) {
                    result.hosts.append(host)
                } else {
                    result.skipped += 1
                }
            }
        }
        return result
    }

    /// MobaXterm's session types, in the order of its New Session dialog.
    static func kind(_ code: String) -> ImportProtocol {
        switch code {
        case "0": .ssh
        case "1": .telnet
        case "4": .rdp
        case "5": .vnc
        case "8": .serial
        default: .other
        }
    }

    private static func session(named name: String, _ value: String, folder: [String]) -> ImportedHost? {
        let parts = value.split(separator: "#", omittingEmptySubsequences: false)
        // "", icon, connection, terminal settings, …
        guard parts.count >= 3 else { return nil }
        let fields = parts[2].split(separator: "%", omittingEmptySubsequences: false).map(String.init)
        guard fields.count >= 2 else { return nil }
        let kind = kind(fields[0])
        guard let address = ImportText.trimmed(fields[1]) else { return nil }
        if kind == .serial {
            return ImportedHost(label: name, address: address, port: 0, groupPath: folder, protocolKind: .serial)
        }
        var port = kind.defaultPort
        if fields.count > 2, let text = ImportText.trimmed(fields[2]) {
            guard let number = UInt16(text) else { return nil }
            port = number
        }
        let user = fields.count > 3 ? ImportText.trimmed(fields[3]) : nil
        var host = ImportedHost(
            label: name, address: address, port: port, username: user, groupPath: folder,
            protocolKind: kind
        )
        if kind == .ssh {
            host.keyFile = fields.dropFirst(4).first(where: looksLikeKeyFile)
        }
        return host
    }

    private static func looksLikeKeyFile(_ field: String) -> Bool {
        let lower = field.lowercased()
        let path = lower.contains("\\") || lower.contains("/") || lower.hasPrefix("_")
        return path && [".ppk", ".pem", ".key", "id_rsa", "id_ed25519", "id_ecdsa"].contains {
            lower.hasSuffix($0)
        }
    }
}
