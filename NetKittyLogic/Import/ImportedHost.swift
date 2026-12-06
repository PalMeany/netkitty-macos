import Foundation

/// How a host from another client connects. NetKitty connects over SSH only, so anything
/// else is shown in the review and left unticked.
enum ImportProtocol: String, Equatable, Sendable {
    case ssh, telnet, rlogin, raw, serial, rdp, vnc, other

    var title: String {
        switch self {
        case .ssh: "SSH"
        case .telnet: "Telnet"
        case .rlogin: "Rlogin"
        case .raw: "Raw"
        case .serial: "Serial"
        case .rdp: "RDP"
        case .vnc: "VNC"
        case .other: "Other"
        }
    }

    var isSSH: Bool { self == .ssh }

    var defaultPort: UInt16 {
        switch self {
        case .ssh: 22
        case .telnet: 23
        case .rlogin: 513
        case .rdp: 3389
        case .vnc: 5900
        case .raw, .serial, .other: 0
        }
    }
}

/// One host as another client described it, before anything is saved.
struct ImportedHost: Equatable, Sendable {
    var label: String
    var address: String
    var port: UInt16
    var username: String?
    /// Folder names from the top down. Empty is no group.
    var groupPath: [String] = []
    var protocolKind: ImportProtocol = .ssh
    var tags: [String] = []
    /// A private key path on the machine the export came from. Only noted: the file is not read.
    var keyFile: String?
    var proxy: HostProxyRecord?
    var agentForwarding = false
    /// Settings that could not come across, in a sentence each.
    var remarks: [String] = []

    init(
        label: String, address: String, port: UInt16, username: String? = nil,
        groupPath: [String] = [], protocolKind: ImportProtocol = .ssh, tags: [String] = []
    ) {
        self.label = label
        self.address = address
        self.port = port
        self.username = username
        self.groupPath = groupPath
        self.protocolKind = protocolKind
        self.tags = tags
    }

    /// `user@host:port`, as the review lists it.
    var target: String {
        let user = username.map { "\($0)@" } ?? ""
        let host = address.contains(":") ? "[\(address)]" : address
        return port == 0 ? "\(user)\(host)" : "\(user)\(host):\(port)"
    }
}

/// What a parser found: the hosts, and how many entries it had to leave out.
struct HostImportParse: Equatable, Sendable {
    var hosts: [ImportedHost]
    /// Entries with no address or a port that is not a number.
    var skipped = 0
}

enum HostImportError: LocalizedError, Equatable {
    case unreadable
    case nothingFound(String)

    var errorDescription: String? {
        switch self {
        case .unreadable:
            "This file could not be read as text."
        case .nothingFound(let source):
            "No hosts found. Check that this is a \(source) export."
        }
    }
}

/// The clients NetKitty imports from.
enum HostImportSource: String, CaseIterable, Identifiable, Sendable {
    case putty, mobaXterm, secureCRT, csv

    var id: String { rawValue }

    var title: String {
        switch self {
        case .putty: "PuTTY"
        case .mobaXterm: "MobaXterm"
        case .secureCRT: "SecureCRT"
        case .csv: "CSV"
        }
    }

    /// The tag every imported host gets, so the import can be found and undone.
    var tag: String {
        switch self {
        case .putty: "putty"
        case .mobaXterm: "mobaxterm"
        case .secureCRT: "securecrt"
        case .csv: "csv"
        }
    }

    /// How to get the file, in a sentence or two.
    var howTo: String {
        switch self {
        case .putty:
            "On the Windows PC, run this in a Command Prompt, then copy putty.reg here:\n"
                + #"reg export HKCU\Software\SimonTatham\PuTTY\Sessions putty.reg"#
        case .mobaXterm:
            "In MobaXterm, right-click User sessions and choose Export all sessions to file. "
                + "That makes a .mxtsessions file."
        case .secureCRT:
            "In SecureCRT, choose Tools, Export Settings, pick Sessions and save as XML."
        case .csv:
            "One host per row: label, address, port, username, group, tags. Groups nest with "
                + "a slash (Production/Web) and tags split with a semicolon."
        }
    }

    var fileExtensions: [String] {
        switch self {
        case .putty: ["reg"]
        case .mobaXterm: ["mxtsessions", "ini", "txt"]
        case .secureCRT: ["xml"]
        case .csv: ["csv", "txt"]
        }
    }

    func parse(_ data: Data) throws -> HostImportParse {
        let result: HostImportParse
        switch self {
        case .secureCRT:
            result = try SecureCRTImport.parse(data)
        default:
            guard let text = ImportText.decode(data) else { throw HostImportError.unreadable }
            switch self {
            case .putty: result = PuttyImport.parse(text)
            case .mobaXterm: result = MobaXtermImport.parse(text)
            default: result = CSVHostImport.parse(text)
            }
        }
        guard !result.hosts.isEmpty else { throw HostImportError.nothingFound(title) }
        return result
    }
}

/// Text from Windows tools: `reg export` writes UTF-16 with a byte order mark, and older
/// tools write the ANSI code page.
enum ImportText {
    static func decode(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(4))
        if bytes.starts(with: [0xFF, 0xFE]) {
            return String(data: data.dropFirst(2), encoding: .utf16LittleEndian)
        }
        if bytes.starts(with: [0xFE, 0xFF]) {
            return String(data: data.dropFirst(2), encoding: .utf16BigEndian)
        }
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            return String(data: data.dropFirst(3), encoding: .utf8)
        }
        // UTF-16 with no mark: ASCII text has a zero in every other byte.
        if bytes.count == 4, bytes[1] == 0, bytes[3] == 0, bytes[0] != 0 {
            return String(data: data, encoding: .utf16LittleEndian)
        }
        if let text = String(data: data, encoding: .utf8) { return text }
        return String(data: data, encoding: .windowsCP1252)
    }

    static func lines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
    }

    /// `user@host`, split. A bare host has no user.
    static func splitUser(_ value: String) -> (user: String?, host: String) {
        guard let at = value.lastIndex(of: "@") else { return (nil, value) }
        let user = String(value[..<at])
        return (user.isEmpty ? nil : user, String(value[value.index(after: at)...]))
    }

    static func trimmed(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty
        else { return nil }
        return value
    }
}
