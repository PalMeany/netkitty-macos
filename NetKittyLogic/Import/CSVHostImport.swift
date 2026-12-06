import Foundation

/// Hosts from a spreadsheet: `label,address,port,username,group,tags`, one host per row.
///
/// A header row is found by its names, in any order and with common other names (host,
/// hostname, user, folder…). With no header the columns are taken in the order above.
/// Groups nest with a slash and tags split with a semicolon. A semicolon or tab file, as
/// some spreadsheets save, works too.
enum CSVHostImport {
    enum Column: String, CaseIterable {
        case label, address, port, username, group, tags, `protocol`
    }

    static let headerNames: [String: Column] = [
        "label": .label, "name": .label, "title": .label, "alias": .label,
        "address": .address, "host": .address, "hostname": .address, "ip": .address,
        "server": .address,
        "port": .port,
        "username": .username, "user": .username, "login": .username,
        "group": .group, "folder": .group, "path": .group,
        "tags": .tags, "tag": .tags,
        "protocol": .protocol,
    ]

    /// A file to fill in, with one example row.
    static let template = """
        label,address,port,username,group,tags
        web-1,203.0.113.10,22,ubuntu,Production/Web,nginx;web
        db,db.example.com,2222,postgres,Production,database

        """

    static func parse(_ text: String) -> HostImportParse {
        var rows = rows(text).filter { row in row.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
        guard !rows.isEmpty else { return HostImportParse(hosts: []) }
        var columns: [Column?] = [.label, .address, .port, .username, .group, .tags]
        if let header = header(rows[0]) {
            columns = header
            rows.removeFirst()
        }
        var result = HostImportParse(hosts: [])
        for row in rows {
            var cells: [Column: String] = [:]
            for (index, cell) in row.enumerated() where index < columns.count {
                if let column = columns[index], let value = ImportText.trimmed(cell) {
                    cells[column] = value
                }
            }
            if let host = host(cells) {
                result.hosts.append(host)
            } else {
                result.skipped += 1
            }
        }
        return result
    }

    /// The columns a header row names, or nil when the row is data.
    static func header(_ row: [String]) -> [Column?]? {
        let columns = row.map { headerNames[$0.trimmingCharacters(in: .whitespaces).lowercased()] }
        return columns.contains(.address) ? columns : nil
    }

    private static func host(_ cells: [Column: String]) -> ImportedHost? {
        guard var address = cells[.address] ?? cells[.label] else { return nil }
        var user = cells[.username]
        var port: UInt16?
        if address.contains("@") {
            let split = ImportText.splitUser(address)
            address = split.host
            user = user ?? split.user
        }
        // host:port, but not a bare IPv6 address.
        if address.filter({ $0 == ":" }).count == 1, let colon = address.lastIndex(of: ":"),
            let number = UInt16(address[address.index(after: colon)...])
        {
            port = number
            address = String(address[..<colon])
        }
        if address.hasPrefix("[") && address.hasSuffix("]") {
            address = String(address.dropFirst().dropLast())
        }
        // A host name or address has no spaces; a row of prose is not a host.
        guard !address.isEmpty, !address.contains(where: \.isWhitespace) else { return nil }
        let kind: ImportProtocol =
            switch cells[.protocol]?.lowercased() ?? "ssh" {
            case "ssh", "ssh2", "sftp": .ssh
            case "telnet": .telnet
            case "rlogin": .rlogin
            case "raw": .raw
            case "serial": .serial
            case "rdp": .rdp
            case "vnc": .vnc
            default: .other
            }
        if let text = cells[.port] {
            guard let number = UInt16(text) else { return nil }
            port = number
        }
        let group = (cells[.group] ?? "").split(whereSeparator: { $0 == "/" || $0 == "\\" })
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let tags = (cells[.tags] ?? "").split(whereSeparator: { $0 == ";" || $0 == "|" || $0 == "," })
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return ImportedHost(
            label: cells[.label] ?? address, address: address, port: port ?? kind.defaultPort,
            username: user, groupPath: group, protocolKind: kind, tags: tags
        )
    }

    /// RFC 4180 rows: quoted cells may hold the separator, quotes doubled, and line breaks.
    static func rows(_ text: String) -> [[String]] {
        let separator = separator(for: text)
        var rows: [[String]] = []
        var row: [String] = []
        var cell = ""
        var quoted = false
        var iterator = text.makeIterator()
        var pending: Character?
        while let character = pending ?? iterator.next() {
            pending = nil
            if quoted {
                if character == "\"" {
                    if let next = iterator.next() {
                        if next == "\"" {
                            cell.append("\"")
                        } else {
                            quoted = false
                            pending = next
                        }
                    } else {
                        quoted = false
                    }
                } else {
                    cell.append(character)
                }
                continue
            }
            switch character {
            case "\"" where cell.isEmpty:
                quoted = true
            case separator:
                row.append(cell)
                cell = ""
            case "\n", "\r\n", "\r":
                row.append(cell)
                rows.append(row)
                row = []
                cell = ""
            default:
                cell.append(character)
            }
        }
        if !cell.isEmpty || !row.isEmpty {
            row.append(cell)
            rows.append(row)
        }
        return rows
    }

    /// Comma, semicolon or tab: whichever the first line has most of, outside quotes.
    static func separator(for text: String) -> Character {
        var counts: [Character: Int] = [",": 0, ";": 0, "\t": 0]
        var quoted = false
        for character in text {
            if character == "\"" { quoted.toggle() }
            if !quoted, character == "\n" || character == "\r\n" { break }
            if !quoted, counts[character] != nil { counts[character, default: 0] += 1 }
        }
        let best = counts.max { a, b in a.value < b.value || (a.value == b.value && a.key != ",") }
        return (best?.value ?? 0) > 0 ? best!.key : ","
    }
}
