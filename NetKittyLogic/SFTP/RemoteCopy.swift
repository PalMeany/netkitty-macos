import Foundation

/// What to do with an item whose name is already taken where it is going.
enum ConflictChoice: Equatable {
    /// Write over the file; merge into the folder.
    case replace
    /// Leave what is there, and don't copy this one.
    case skip
    /// Copy under a free name, as Finder's Keep Both does.
    case keepBoth
}

/// Copying between two hosts, or within one. The core reads a remote file only into a local
/// file and writes one only from a local file, so each file passes through a private folder
/// on this Mac and is deleted as soon as it has been sent.
enum RemoteCopy {
    /// A free name beside `taken`, as Finder makes one: `report 2.pdf`, `report 3.pdf`, and
    /// `.bashrc 2` for a dotfile, whose dot is not an extension.
    static func keepBothName(for name: String, taken: Set<String>) -> String {
        guard taken.contains(name) else { return name }
        let ext = (name as NSString).pathExtension
        let isDotfile = name.hasPrefix(".") && !name.dropFirst().contains(".")
        let base = ext.isEmpty || isDotfile ? name : String(name.dropLast(ext.count + 1))
        let suffix = ext.isEmpty || isDotfile ? "" : "." + ext
        var number = 2
        while true {
            let candidate = "\(base) \(number)\(suffix)"
            if !taken.contains(candidate) { return candidate }
            number += 1
        }
    }

    /// The name each item lands under, or nil to leave it out. Names are claimed in order,
    /// so two items kept both never get the same new name.
    static func plan(_ names: [String], existing: Set<String>, choice: ConflictChoice) -> [String?] {
        var taken = existing
        return names.map { name in
            if taken.contains(name) {
                switch choice {
                case .skip: return nil
                case .replace: return name
                case .keepBoth:
                    let free = keepBothName(for: name, taken: taken)
                    taken.insert(free)
                    return free
                }
            }
            taken.insert(name)
            return name
        }
    }

    /// A copy goes down from the source and then up to the target, so the bar fills in two
    /// halves: the first for the download, the second for the upload.
    static func progress(upload: Bool, done: UInt64, total: UInt64?) -> (done: UInt64, total: UInt64?) {
        guard let total else { return (done, nil) }
        let (whole, overflow) = total.multipliedReportingOverflow(by: 2)
        guard !overflow else { return (min(done, total), total) }
        return (upload ? total + min(done, total) : min(done, total), whole)
    }

    /// A private folder for one file on its way through. The name says nothing about the
    /// file, so nothing a server sends ever becomes a local path.
    static func makeStaging(in root: URL) throws -> URL {
        let folder = root.appendingPathComponent("netkitty-copy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        return folder
    }

    /// What a remote row carries when it is dragged: which pane, and which row. A drop
    /// looks the entry up in that pane again rather than trusting anything in the drag.
    struct DragPayload: Codable, Equatable {
        let pane: UUID
        let row: String

        var encoded: Data { (try? JSONEncoder().encode(self)) ?? Data() }

        static func decode(_ data: Data) -> DragPayload? {
            try? JSONDecoder().decode(DragPayload.self, from: data)
        }
    }

    /// The type of that payload on the drag pasteboard. Only NetKitty reads it.
    static let dragType = "dev.netkitty.sftp-remote-entry"
}

extension RemotePath {
    /// True when `path` is `folder` or somewhere under it. A folder can't be copied there:
    /// the copy would keep finding itself.
    static func isSameOrInside(_ path: String, _ folder: String) -> Bool {
        let a = normalized(path), b = normalized(folder)
        return a == b || b == "/" || a.hasPrefix(b + "/")
    }

    private static func normalized(_ path: String) -> String {
        var trimmed = Substring(path)
        while trimmed.count > 1, trimmed.hasSuffix("/") { trimmed = trimmed.dropLast() }
        return String(trimmed)
    }
}
