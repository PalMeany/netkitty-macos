import Foundation

/// SecureCRT's Export Settings as XML:
///
///     <VanDyke><key name="Sessions">
///       <key name="Production"><key name="web-1">
///         <string name="Hostname">10.0.0.1</string>
///         <dword name="[SSH2] Port">22</dword> …
///
/// A key with a host name is a session; any other key below Sessions is a folder.
enum SecureCRTImport {
    static func parse(_ data: Data) throws -> HostImportParse {
        guard let root = XMLTree.parse(data) else { throw HostImportError.unreadable }
        let sessions =
            root.name == "key" && root.attributes["name"] == "Sessions"
            ? root : find(in: root)
        guard let sessions else { throw HostImportError.nothingFound(HostImportSource.secureCRT.title) }
        var result = HostImportParse(hosts: [])
        walk(sessions, folder: [], into: &result)
        return result
    }

    private static func find(in node: XMLTree) -> XMLTree? {
        for child in node.children {
            if child.name == "key", child.attributes["name"] == "Sessions" { return child }
            if let found = find(in: child) { return found }
        }
        return nil
    }

    private static func walk(_ node: XMLTree, folder: [String], into result: inout HostImportParse) {
        for key in node.all("key") {
            guard let name = key.attributes["name"], !name.hasPrefix("__") else { continue }
            let values = values(of: key)
            let isSession = values["Hostname"] != nil || values["Protocol Name"] != nil
            if isSession {
                // The root Default session is the template for new ones, not a host.
                if folder.isEmpty && name == "Default" { continue }
                if let host = session(named: name, values, folder: folder) {
                    result.hosts.append(host)
                } else {
                    result.skipped += 1
                }
            } else {
                walk(key, folder: folder + [name], into: &result)
            }
        }
    }

    private static func values(of key: XMLTree) -> [String: String] {
        var values: [String: String] = [:]
        for child in key.children where child.name == "string" || child.name == "dword" {
            if let name = child.attributes["name"] {
                values[name] = child.text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return values
    }

    private static func session(named name: String, _ values: [String: String], folder: [String])
        -> ImportedHost?
    {
        let protocolName = values["Protocol Name"]?.lowercased() ?? "ssh2"
        let kind: ImportProtocol =
            switch protocolName {
            case "ssh2", "ssh1": .ssh
            case "telnet", "telnet/ssl": .telnet
            case "rlogin": .rlogin
            case "raw": .raw
            case "serial": .serial
            default: .other
            }
        if kind == .serial {
            guard let line = ImportText.trimmed(values["Com Port"]) else { return nil }
            return ImportedHost(label: name, address: line, port: 0, groupPath: folder, protocolKind: .serial)
        }
        guard let address = ImportText.trimmed(values["Hostname"]) else { return nil }
        let portKey =
            switch protocolName {
            case "ssh2": "[SSH2] Port"
            case "ssh1": "[SSH1] Port"
            default: "Port"
            }
        var port = kind.defaultPort
        if let text = ImportText.trimmed(values[portKey]) {
            guard let number = UInt16(text) ?? UInt16(text, radix: 16) else { return nil }
            port = number
        }
        var host = ImportedHost(
            label: name, address: address, port: port,
            username: ImportText.trimmed(values["Username"]), groupPath: folder, protocolKind: kind
        )
        if protocolName == "ssh1" { host.remarks.append("SSH 1 is not supported; this connects with SSH 2.") }
        // `C:\keys\id_rsa::rawkey`: the path, then how SecureCRT reads it.
        if let identity = ImportText.trimmed(values["Identity Filename V2"]) {
            host.keyFile = identity.components(separatedBy: "::").first
        }
        if let firewall = ImportText.trimmed(values["Firewall Name"]), firewall != "None" {
            host.remarks.append("Firewall \(firewall) was not imported.")
        }
        return host
    }
}
