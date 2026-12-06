import Foundation

/// Reading a small text file the user picked or named: a key, a certificate, an SSH config
/// or a `known_hosts` file. It runs off the main thread, because a file on a slow or
/// network volume can block, and it refuses anything too big to be one of those.
enum ChosenFile {
    enum Failure: Error, Equatable, LocalizedError {
        case missing(String)
        case tooBig(String)
        case notText(String)
        case unreadable(String)

        var errorDescription: String? {
            switch self {
            case .missing(let name): "\(name) is not there."
            case .tooBig(let name): "\(name) is too big for this."
            case .notText(let name): "\(name) is not a text file."
            case .unreadable(let name): "Can’t read \(name)."
            }
        }
    }

    /// Keys and certificates are a few KB; configs and `known_hosts` rarely reach 1 MB.
    static let keyLimit = 64 * 1024
    static let listLimit = 4 * 1024 * 1024

    static func read(_ url: URL, limit: Int) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            try readNow(url, limit: limit)
        }.value
    }

    /// Reads it here, on whatever thread calls.
    static func readNow(_ url: URL, limit: Int) throws -> String {
        let name = url.lastPathComponent
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.fileExists(atPath: url.path) else { throw Failure.missing(name) }
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > limit {
            throw Failure.tooBig(name)
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw Failure.unreadable(name)
        }
        guard data.count <= limit else { throw Failure.tooBig(name) }
        guard let text = String(data: data, encoding: .utf8) else { throw Failure.notText(name) }
        return text
    }

    /// A path as an SSH config writes it, made absolute: `~` is the home folder, and a
    /// relative path is under `~/.ssh`, as OpenSSH reads `IdentityFile`.
    static func expand(_ path: String, home: URL) -> URL {
        var path = path.trimmingCharacters(in: .whitespaces)
        if path.count >= 2, path.hasPrefix("\""), path.hasSuffix("\"") {
            path = String(path.dropFirst().dropLast())
        }
        path = path.replacingOccurrences(of: "%d", with: home.path)
        if path == "~" { return home }
        if path.hasPrefix("~/") {
            return home.appendingPathComponent(String(path.dropFirst(2)))
        }
        if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        return home.appendingPathComponent(".ssh").appendingPathComponent(path)
    }
}
