import Foundation

/// A `known_hosts` file read for import: each entry with what the vault already trusts for
/// it, and which the user has ticked. Keys new to the vault start ticked.
struct KnownHostsReview {
    enum Status: Equatable {
        /// The vault has no key of this type for the host.
        case new
        /// The vault trusts this very key.
        case trusted
        /// The vault trusts another key of this type for the host. Import leaves it out.
        case conflict(trustedFingerprint: String)
    }

    struct Row: Identifiable, Equatable {
        let entry: KnownHostsFileEntry
        let status: Status
        var id: String { KnownHostsReview.rowId(entry) }

        var title: String { KnownHostsReview.address(entry.host, entry.port) }
        var typeName: String { KnownHostsReview.typeName(entry.algorithm) }
    }

    let rows: [Row]
    let skipped: [ImportSkip]
    var chosen: Set<String>

    init(_ parse: KnownHostsParse, trusted: [KnownHostRecord]) {
        rows = parse.entries.map { entry in
            let same = trusted.filter {
                $0.host.caseInsensitiveCompare(entry.host) == .orderedSame && $0.port == entry.port
                    && $0.algorithm == entry.algorithm
            }
            let status: Status
            if same.contains(where: { $0.fingerprintSha256 == entry.fingerprintSha256 }) {
                status = .trusted
            } else if let other = same.first {
                status = .conflict(trustedFingerprint: other.fingerprintSha256)
            } else {
                status = .new
            }
            return Row(entry: entry, status: status)
        }
        skipped = parse.skipped
        chosen = Set(rows.filter { $0.status == .new }.map(\.id))
    }

    var chosenEntries: [KnownHostsFileEntry] {
        rows.filter { chosen.contains($0.id) }.map(\.entry)
    }

    var allChosen: Bool { !rows.isEmpty && chosen.count == rows.count }

    mutating func toggle(_ id: String) {
        if chosen.remove(id) == nil { chosen.insert(id) }
    }

    mutating func chooseAll(_ on: Bool) {
        chosen = on ? Set(rows.map(\.id)) : []
    }

    /// "12 keys for 9 hosts", with the lines left out.
    var headline: String {
        let hosts = Set(rows.map { "\($0.entry.host.lowercased()):\($0.entry.port)" }).count
        var text = rows.isEmpty
            ? "No host keys in this file."
            : "\(counted(rows.count, "key")) for \(counted(hosts, "host"))."
        if !skipped.isEmpty { text += " \(counted(skipped.count, "line")) left out." }
        return text
    }

    static func rowId(_ entry: KnownHostsFileEntry) -> String {
        "\(entry.line):\(entry.host):\(entry.port):\(entry.algorithm):\(entry.fingerprintSha256)"
    }

    /// `host`, or `[host]:port` as `known_hosts` writes another port.
    static func address(_ host: String, _ port: UInt16) -> String {
        port == 22 ? host : "[\(host)]:\(port)"
    }

    /// "ssh-ed25519" → "ED25519", "ecdsa-sha2-nistp256" → "ECDSA P-256".
    static func typeName(_ algorithm: String) -> String {
        KeyDescription.typeName(algorithm: algorithm, publicOpenssh: "")
    }
}

/// What importing `known_hosts` did, in a few lines.
struct KnownHostsImportSummary {
    let result: KnownHostsImport

    init(_ result: KnownHostsImport) {
        self.result = result
    }

    var headline: String {
        let imported = result.imported.count
        if imported == 0 { return "No new keys were imported." }
        return "Imported \(counted(imported, "key")). NetKitty now trusts them on all your devices."
    }

    /// The counts other than imported, one per line.
    var details: [String] {
        var lines: [String] = []
        if result.alreadyTrusted > 0 {
            lines.append("\(counted(Int(result.alreadyTrusted), "key")) already trusted.")
        }
        if !result.conflicts.isEmpty {
            lines.append(
                "\(counted(result.conflicts.count, "host")) already "
                    + (result.conflicts.count == 1 ? "trusts" : "trust") + " a different key, kept as it is.")
        }
        if !result.invalid.isEmpty {
            lines.append("\(counted(result.invalid.count, "entry", "entries")) could not be read.")
        }
        return lines
    }
}

/// "1 key", "3 keys".
func counted(_ n: Int, _ one: String, _ many: String? = nil) -> String {
    "\(n) \(n == 1 ? one : many ?? one + "s")"
}
