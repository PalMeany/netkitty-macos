import Foundation
import Observation

/// One connection, as the Logs section lists it: when, to which host, as whom, how long and
/// how it ended. It holds no secret and nothing from the terminal: the host's name and
/// address, the user name, and a short reason when it failed.
struct ConnectionRecord: Codable, Equatable, Identifiable, Sendable {
    enum Outcome: String, Codable, Sendable {
        /// Still signing in.
        case connecting
        /// Up now.
        case connected
        case failed
        case cancelled
        /// Closed by NetKitty: the last tab on it closed.
        case disconnected
        /// It was up, and it dropped.
        case dropped
        /// NetKitty quit, or crashed, while it was open.
        case interrupted
    }

    enum Channel: String, Codable, Sendable {
        case shell, sftp
    }

    var id: UUID
    /// The saved host, or empty for a quick connect.
    var hostId: String
    var hostLabel: String
    /// `address` or `address:port`.
    var address: String
    var username: String?
    /// `user@host:port` for a quick connect, to connect again with.
    var quickConnect: String?
    var startedAt: Date
    var connectedAt: Date?
    var endedAt: Date?
    var outcome: Outcome
    /// Why it failed, short and on one line.
    var reason: String?
    var channels: [Channel] = []
    /// What the host refused while the connection went on, such as an environment
    /// variable or agent forwarding. Nil in entries older than this field.
    var warnings: [String]?
    /// `telnet`, `mosh` or `serial`. Nil for SSH, and in entries older than this field.
    var protocolName: String?
}

/// The Logs section's store: a JSON file in Application Support, newest first, capped.
/// Connections report to it as they go; nothing here reads the vault.
@MainActor
@Observable
final class ConnectionHistory {
    /// Who a connection is to, set by the pool before it connects.
    struct Target: Equatable, Sendable {
        var hostId: String
        var hostLabel: String
        var address: String
        var username: String?
        var quickConnect: String?
        /// `telnet`, `mosh` or `serial`; nil for SSH.
        var protocolName: String? = nil
    }

    static let limit = 1000
    static let reasonLimit = 120

    private(set) var records: [ConnectionRecord] = []
    @ObservationIgnored private let fileURL: URL?
    @ObservationIgnored private let limit: Int
    @ObservationIgnored private let now: () -> Date

    /// `fileURL` nil keeps it in memory only.
    init(fileURL: URL?, limit: Int = ConnectionHistory.limit, now: @escaping () -> Date = Date.init) {
        self.fileURL = fileURL
        self.limit = limit
        self.now = now
        load()
    }

    // MARK: Recording

    @discardableResult
    func begin(_ target: Target) -> UUID {
        let record = ConnectionRecord(
            id: UUID(), hostId: target.hostId,
            hostLabel: UntrustedText.singleLine(target.hostLabel, limit: 120),
            address: UntrustedText.singleLine(target.address, limit: 300),
            username: target.username.map { UntrustedText.singleLine($0, limit: 120) },
            quickConnect: target.quickConnect, startedAt: now(), outcome: .connecting,
            protocolName: target.protocolName)
        records.insert(record, at: 0)
        if records.count > limit { records.removeLast(records.count - limit) }
        save()
        return record.id
    }

    func connected(_ id: UUID) {
        update(id) { record in
            record.outcome = .connected
            record.connectedAt = now()
        }
    }

    func opened(_ id: UUID, _ channel: ConnectionRecord.Channel) {
        guard let record = records.first(where: { $0.id == id }), !record.channels.contains(channel) else { return }
        update(id) { $0.channels.append(channel) }
    }

    /// Something the connection went on without. Each one once.
    func warned(_ id: UUID, _ message: String) {
        let text = Self.shortReason(message)
        guard let record = records.first(where: { $0.id == id }), !(record.warnings ?? []).contains(text),
            (record.warnings ?? []).count < 10
        else { return }
        update(id) { $0.warnings = ($0.warnings ?? []) + [text] }
    }

    func failed(_ id: UUID, reason: String) {
        update(id) { record in
            record.outcome = .failed
            record.reason = Self.shortReason(reason)
            record.endedAt = now()
        }
    }

    func cancelled(_ id: UUID) {
        update(id) { record in
            record.outcome = .cancelled
            record.endedAt = now()
        }
    }

    /// The end of a connection that was up. `dropped` when nobody closed it.
    func ended(_ id: UUID, dropped: Bool) {
        update(id) { record in
            guard record.outcome == .connected else { return }
            record.outcome = dropped ? .dropped : .disconnected
            record.endedAt = now()
        }
    }

    func clear() {
        records = []
        save()
    }

    #if DEBUG
        /// For the offscreen screen renderer only: a log with times of its choosing.
        func setRecordsForRendering(_ records: [ConnectionRecord]) { self.records = records }
    #endif

    // MARK: Reading

    /// Entries holding every word of the query in the host, address, user or result.
    func matching(_ query: String) -> [ConnectionRecord] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return records }
        return records.filter { record in
            let haystack = [
                record.hostLabel, record.address, record.username ?? "", record.reason ?? "",
                record.resultTitle, record.protocolText,
            ].joined(separator: " ").lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
    }

    // MARK: File

    private func update(_ id: UUID, _ change: (inout ConnectionRecord) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        change(&records[index])
        save()
    }

    /// One line, no longer than a log row has room for.
    static func shortReason(_ text: String) -> String {
        let line = UntrustedText.singleLine(text, limit: 400)
        guard line.count > reasonLimit else { return line }
        return String(line.prefix(reasonLimit - 1)) + "…"
    }

    private func load() {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard var loaded = try? decoder.decode([ConnectionRecord].self, from: data) else { return }
        // What was open when NetKitty last stopped did not end on its own.
        var changed = false
        for index in loaded.indices where loaded[index].outcome == .connecting || loaded[index].outcome == .connected {
            loaded[index].outcome = loaded[index].outcome == .connected ? .interrupted : .cancelled
            changed = true
        }
        records = Array(loaded.prefix(limit))
        if changed { save() }
    }

    private func save() {
        guard let fileURL else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        do {
            if records.isEmpty {
                try? FileManager.default.removeItem(at: fileURL)
                return
            }
            let directory = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try encoder.encode(records).write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            // The log is a convenience: a full disk must not get in the way of connecting.
        }
    }
}

// MARK: How a row reads

extension ConnectionRecord {
    var isOpen: Bool { outcome == .connecting || outcome == .connected }

    /// "Connected" while up, then how it ended.
    var resultTitle: String {
        switch outcome {
        case .connecting: "Connecting"
        case .connected: "Connected"
        case .failed: "Failed"
        case .cancelled: "Cancelled"
        case .disconnected: "Disconnected"
        case .dropped: "Connection dropped"
        case .interrupted: "NetKitty quit"
        }
    }

    /// "ssh", "sftp", or "ssh, sftp": what was opened on the connection. Telnet, Mosh and
    /// serial sessions say so.
    var protocolText: String {
        if let protocolName, !protocolName.isEmpty {
            return protocolName == "mosh" && channels.contains(.sftp) ? "mosh, sftp" : protocolName
        }
        return channels.contains(.sftp) && !channels.contains(.shell) ? "sftp"
            : channels.contains(.sftp) ? "ssh, sftp" : "ssh"
    }

    /// "Jul 8, 2026", in the user's calendar.
    func dateText(calendar: Calendar = .current, locale: Locale = .current) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: calendar)
        style.timeZone = calendar.timeZone
        return startedAt.formatted(style)
    }

    /// "22:58 – 23:02", "23:56 – 20:09 (+1d)" when it ran past midnight, "22:58 – now" while
    /// up, and just the start for an attempt that never connected.
    func timeRange(now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar)
        style.timeZone = calendar.timeZone
        let start = startedAt.formatted(style)
        if outcome == .connected { return "\(start) – now" }
        guard connectedAt != nil, let end = endedAt else { return start }
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: startedAt), to: calendar.startOfDay(for: end)
        ).day ?? 0
        return "\(start) – \(end.formatted(style))" + (days > 0 ? " (+\(days)d)" : "")
    }

    /// How long it was up: "under a minute", "4 min", "1 h 12 min", "2 d 3 h". Nil when it
    /// never connected, or when NetKitty quit before it could tell.
    func durationText(now: Date = Date()) -> String? {
        guard let connectedAt else { return nil }
        let end: Date
        if outcome == .connected {
            end = now
        } else if let endedAt {
            end = endedAt
        } else {
            return nil
        }
        return Self.duration(end.timeIntervalSince(connectedAt))
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(max(0, seconds) / 60)
        if minutes < 1 { return "under a minute" }
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        if hours < 24 { return minutes % 60 == 0 ? "\(hours) h" : "\(hours) h \(minutes % 60) min" }
        let days = hours / 24
        return hours % 24 == 0 ? "\(days) d" : "\(days) d \(hours % 24) h"
    }
}
