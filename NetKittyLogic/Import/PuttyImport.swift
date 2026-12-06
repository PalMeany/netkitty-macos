import Foundation

/// PuTTY's saved sessions, from `reg export HKCU\Software\SimonTatham\PuTTY\Sessions`.
///
/// Each session is a registry key named after the session, URL-encoded (`My%20Server`),
/// with string values and `dword:` hex numbers. Passwords are never in there; the proxy
/// password is, and it is not read.
enum PuttyImport {
    static func parse(_ text: String) -> HostImportParse {
        var result = HostImportParse(hosts: [])
        var name: String?
        var values: [String: String] = [:]

        func finish() {
            defer {
                name = nil
                values = [:]
            }
            guard let name else { return }
            if let host = host(named: name, values) {
                result.hosts.append(host)
            } else if name != "Default Settings" {
                result.skipped += 1
            }
        }

        for raw in ImportText.lines(text) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") && line.hasSuffix("]") {
                finish()
                let path = String(line.dropFirst().dropLast())
                // `[-HKEY…]` deletes a key; there is nothing in it to import.
                guard !path.hasPrefix("-"), let range = path.range(of: #"\Sessions\"#, options: .caseInsensitive)
                else { continue }
                let encoded = String(path[range.upperBound...])
                // A key below a session (some forks keep extra keys) is not a session.
                guard !encoded.isEmpty, !encoded.contains(#"\"#) else { continue }
                name = encoded.removingPercentEncoding ?? encoded
                continue
            }
            guard name != nil, line.hasPrefix("\""), let (key, value) = entry(line) else { continue }
            values[key] = value
        }
        finish()
        return result
    }

    /// `"Key"="value"` or `"Key"=dword:00000016`, with the value as text (a dword in decimal).
    static func entry(_ line: String) -> (String, String)? {
        guard let close = closingQuote(in: line, from: line.index(after: line.startIndex)) else { return nil }
        let key = unescape(String(line[line.index(after: line.startIndex)..<close]))
        var rest = line[line.index(after: close)...]
        guard rest.first == "=" else { return nil }
        rest = rest.dropFirst()
        if rest.hasPrefix("\"") {
            let start = rest.index(after: rest.startIndex)
            guard let end = closingQuote(in: line, from: start) else { return nil }
            return (key, unescape(String(line[start..<end])))
        }
        if rest.lowercased().hasPrefix("dword:"), let number = UInt32(rest.dropFirst(6), radix: 16) {
            return (key, String(number))
        }
        return nil
    }

    private static func closingQuote(in line: String, from start: String.Index) -> String.Index? {
        var index = start
        while index < line.endIndex {
            if line[index] == "\\" {
                index = line.index(after: index)
                if index < line.endIndex { index = line.index(after: index) }
                continue
            }
            if line[index] == "\"" { return index }
            index = line.index(after: index)
        }
        return nil
    }

    private static func unescape(_ value: String) -> String {
        var out = ""
        var escaping = false
        for character in value {
            if escaping {
                out.append(character)
                escaping = false
            } else if character == "\\" {
                escaping = true
            } else {
                out.append(character)
            }
        }
        return out
    }

    private static func host(named name: String, _ values: [String: String]) -> ImportedHost? {
        let kind: ImportProtocol =
            switch values["Protocol"]?.lowercased() ?? "ssh" {
            case "ssh", "ssh-connection": .ssh
            case "telnet": .telnet
            case "rlogin": .rlogin
            case "raw": .raw
            case "serial": .serial
            default: .other
            }
        if kind == .serial {
            guard let line = ImportText.trimmed(values["SerialLine"]) else { return nil }
            var host = ImportedHost(label: name, address: line, port: 0, protocolKind: .serial)
            if let speed = values["SerialSpeed"] { host.remarks.append("Serial line at \(speed) baud.") }
            return host
        }
        guard let raw = ImportText.trimmed(values["HostName"]) else { return nil }
        let (inlineUser, address) = ImportText.splitUser(raw)
        let port: UInt16
        if let text = values["PortNumber"] {
            guard let number = UInt16(text) else { return nil }
            port = number
        } else {
            port = kind.defaultPort
        }
        var host = ImportedHost(
            label: name, address: address, port: port,
            username: ImportText.trimmed(values["UserName"]) ?? inlineUser, protocolKind: kind
        )
        if let key = ImportText.trimmed(values["PublicKeyFile"]) {
            host.keyFile = key
        }
        host.agentForwarding = values["AgentFwd"] == "1"
        if let method = values["ProxyMethod"], method != "0",
            let proxyHost = ImportText.trimmed(values["ProxyHost"])
        {
            let proxyPort = values["ProxyPort"].flatMap { UInt16($0) } ?? 80
            switch method {
            case "2", "3":
                host.proxy = HostProxyRecord(
                    kind: method == "2" ? "socks5" : "http", host: proxyHost, port: proxyPort,
                    username: ImportText.trimmed(values["ProxyUsername"])
                )
                if host.proxy?.username != nil {
                    host.remarks.append("The proxy password was not imported.")
                }
            case "1":
                host.remarks.append("SOCKS 4 proxy \(proxyHost):\(proxyPort) was not imported.")
            case "6":
                host.remarks.append("Jump host \(proxyHost) was not imported. Add it under Jump Hosts.")
            default:
                host.remarks.append("Proxy \(proxyHost) was not imported.")
            }
        }
        return host
    }
}
