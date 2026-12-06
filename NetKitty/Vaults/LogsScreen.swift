import AppKit
import SwiftUI

/// Vaults → Logs: the connections made from this Mac, newest first, as Termius lists them.
/// Double-click or Return connects again; the pencil or E opens the host.
struct LogsScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(SessionManager.self) private var sessions
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @State private var selection: UUID?
    @State private var clearing = false

    private var records: [ConnectionRecord] { app.history.matching(search) }

    var body: some View {
        let records = self.records
        VStack(spacing: 0) {
            toolbar
            if app.history.records.isEmpty {
                NKEmptyState(
                    symbol: "clock", title: "No connections yet",
                    message: "Each connection you open shows up here: when, to which host, for how long and how it ended. The log stays on this Mac.")
            } else if records.isEmpty {
                NKEmptyState(symbol: "magnifyingglass", title: "Nothing matches", message: "Try another host, address, user or result.")
            } else {
                header
                NKScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(records) { record in
                            LogRow(
                                record: record, isSelected: selection == record.id,
                                canEdit: canEdit(record), canConnect: canConnect(record),
                                onConnect: { connect(record) }, onEdit: { edit(record) }
                            )
                            .onTapGesture(count: 2) { connect(record) }
                            .simultaneousGesture(TapGesture().onEnded { selection = record.id })
                            .contextMenu { menu(for: record) }
                        }
                    }
                    .padding(.horizontal, NK.space.xl)
                    .padding(.bottom, NK.space.xxl)
                }
                .focusable()
                .focusEffectDisabled()
                .onKeyPress(.return) { act { connect($0) } }
                .onKeyPress(characters: CharacterSet(charactersIn: "eE")) { _ in act { edit($0) } }
            }
        }
        .background(NK.Palette.app)
        .alert("Clear the connection log?", isPresented: $clearing) {
            Button("Clear", role: .destructive) {
                app.history.clear()
                selection = nil
            }
        } message: {
            Text("Every entry on this Mac goes. Your hosts stay as they are.")
        }
    }

    private var toolbar: some View {
        HStack(spacing: NK.space.sm) {
            Text("Connection log")
                .font(NK.Fonts.title)
                .foregroundStyle(NK.Palette.text)
            if !app.history.records.isEmpty {
                Text(verbatim: app.history.records.count == 1 ? "1 entry" : "\(app.history.records.count) entries")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
            }
            Spacer()
            NKSearchField(text: $search, prompt: "Search the log", focus: $searchFocused)
                .focusesOnFind($searchFocused)
                .frame(maxWidth: 260)
            Button {
                clearing = true
            } label: {
                Label("Clear Log", systemImage: "trash")
            }
            .buttonStyle(NKToolbarButtonStyle())
            .disabled(app.history.records.isEmpty)
            .accessibilityIdentifier("clearLogs")
        }
        .padding(.horizontal, NK.space.xl)
        .padding(.vertical, NK.space.md)
        .background(NK.Palette.sidebar)
        .overlay(alignment: .bottom) { Divider().overlay(NK.Palette.subtleBorder) }
    }

    private var header: some View {
        HStack(spacing: NK.space.md) {
            Text("Date").frame(width: LogColumns.date, alignment: .leading)
            Text("Host").frame(maxWidth: .infinity, alignment: .leading)
            Text("Duration").frame(width: LogColumns.duration, alignment: .leading)
            Text("Result").frame(width: LogColumns.result, alignment: .leading)
            Color.clear.frame(width: LogColumns.actions)
        }
        .font(NK.Fonts.caption.weight(.medium))
        .foregroundStyle(NK.Palette.secondaryText)
        .padding(.horizontal, NK.space.md)
        .padding(.horizontal, NK.space.xl)
        .frame(height: 36)
    }

    @ViewBuilder
    private func menu(for record: ConnectionRecord) -> some View {
        Button("Connect", systemImage: "bolt.horizontal") { connect(record) }
            .disabled(!canConnect(record))
        Button("Edit Host", systemImage: "pencil") { edit(record) }
            .disabled(!canEdit(record))
        Divider()
        Button("Copy Address", systemImage: "doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(record.address, forType: .string)
        }
    }

    // MARK: Actions

    private func act(_ action: (ConnectionRecord) -> Void) -> KeyPress.Result {
        guard let id = selection, let record = app.history.records.first(where: { $0.id == id }) else {
            return .ignored
        }
        action(record)
        return .handled
    }

    private func canEdit(_ record: ConnectionRecord) -> Bool {
        !record.hostId.isEmpty && app.vault.host(record.hostId) != nil
    }

    private func canConnect(_ record: ConnectionRecord) -> Bool {
        canEdit(record) || isSavedSerial(record) || quickTarget(record) != nil
    }

    private func isSavedSerial(_ record: ConnectionRecord) -> Bool {
        !record.hostId.isEmpty && app.vault.serialHost(record.hostId) != nil
    }

    private func quickTarget(_ record: ConnectionRecord) -> QuickConnectTarget? {
        record.quickConnect.flatMap { QuickConnectTarget.parse($0, allowsBareName: true) }
    }

    /// The same host again, as it was opened: files for an SFTP-only visit, else a terminal.
    private func connect(_ record: ConnectionRecord) {
        if canEdit(record) {
            if record.protocolText == "sftp" {
                sessions.openFiles(hostId: record.hostId)
            } else {
                sessions.openTerminal(hostId: record.hostId)
            }
        } else if isSavedSerial(record) {
            sessions.openTerminal(hostId: record.hostId)
        } else if let target = quickTarget(record) {
            sessions.openQuickConnect(target)
        }
    }

    private func edit(_ record: ConnectionRecord) {
        guard canEdit(record) else { return }
        MainWindowRequests.shared.editHost = record.hostId
    }
}

private enum LogColumns {
    // Narrow enough for the smallest window beside the sidebar: the address goes under the
    // host, as Termius shows it, rather than in a column of its own.
    static let date: CGFloat = 130
    static let duration: CGFloat = 100
    static let result: CGFloat = 170
    static let actions: CGFloat = 64
}

/// One connection: the date and times, the host with its user, the address, how long it
/// was up and how it ended. Hover shows Connect and Edit.
private struct LogRow: View {
    let record: ConnectionRecord
    let isSelected: Bool
    let canEdit: Bool
    let canConnect: Bool
    let onConnect: () -> Void
    let onEdit: () -> Void
    @Environment(AppModel.self) private var app
    @State private var hovering = false

    private var host: HostRecord? { record.hostId.isEmpty ? nil : app.vault.host(record.hostId) }

    var body: some View {
        HStack(spacing: NK.space.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: record.dateText()).font(NK.Fonts.body).foregroundStyle(NK.Palette.text)
                Text(verbatim: record.timeRange()).font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
            }
            .frame(width: LogColumns.date, alignment: .leading)
            HStack(spacing: NK.space.sm) {
                if let host {
                    OSBadge(hostLabel: host.label, tags: host.tags, size: 28)
                } else {
                    SymbolBadge(symbol: record.hostId.isEmpty ? "bolt.horizontal" : "server.rack", color: NK.Palette.group, size: 28)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: host?.label ?? record.hostLabel)
                        .font(NK.Fonts.body).foregroundStyle(NK.Palette.text)
                    Text(verbatim: [record.protocolText, record.username].compactMap { $0 }.joined(separator: ", ")
                        + " · " + record.address)
                        .font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
                        .truncationMode(.middle)
                }
                .lineLimit(1)
            }
            .frame(minWidth: 80, maxWidth: .infinity, alignment: .leading)
            Text(verbatim: record.durationText() ?? "—")
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.secondaryText)
                .frame(width: LogColumns.duration, alignment: .leading)
            ResultLabel(record: record)
                .frame(width: LogColumns.result, alignment: .leading)
            HStack(spacing: 0) {
                Button(action: onConnect) { Image(systemName: "bolt.horizontal") }
                    .buttonStyle(NKIconButtonStyle(tint: NK.Palette.accent))
                    .help("Connect again")
                    .disabled(!canConnect)
                Button(action: onEdit) { Image(systemName: "pencil") }
                    .buttonStyle(NKIconButtonStyle(tint: NK.Palette.text))
                    .help("Edit host")
                    .disabled(!canEdit)
            }
            .opacity(hovering || isSelected ? 1 : 0)
            .frame(width: LogColumns.actions, alignment: .trailing)
        }
        .padding(.horizontal, NK.space.md)
        .frame(height: NK.size.row)
        .background(
            RoundedRectangle(cornerRadius: NK.radius.lg)
                .fill(isSelected ? NK.Palette.selected : (hovering ? NK.Palette.hover : NK.Palette.surface)))
        .overlay(
            RoundedRectangle(cornerRadius: NK.radius.lg)
                .strokeBorder(isSelected ? NK.Palette.accent : .clear, lineWidth: 1.5))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Connect", onConnect)
        .accessibilityAction(named: "Edit host", onEdit)
        .accessibilityIdentifier("logRow")
    }
}

/// A dot in the result's colour, the result, and a failure's reason under it.
private struct ResultLabel: View {
    let record: ConnectionRecord

    private var color: Color {
        switch record.outcome {
        case .connected, .connecting: NK.Palette.success
        case .failed, .dropped: NK.Palette.danger
        case .cancelled, .disconnected, .interrupted: NK.Palette.tertiaryText
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: record.resultTitle)
                    .font(NK.Fonts.body)
                    .foregroundStyle(record.outcome == .failed ? NK.Palette.danger : NK.Palette.text)
                if let reason = record.reason {
                    Text(verbatim: reason)
                        .font(NK.Fonts.caption)
                        .foregroundStyle(NK.Palette.secondaryText)
                        .lineLimit(1)
                        .help(reason)
                } else if let warnings = record.warnings, let first = warnings.first {
                    // What the host refused while the connection went on: a warning, not
                    // a failure.
                    Label(
                        warnings.count > 1 ? "\(first) (+\(warnings.count - 1))" : first,
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.warning)
                    .lineLimit(1)
                    .help(warnings.joined(separator: "\n"))
                    .accessibilityIdentifier("logWarnings")
                }
            }
        }
    }
}
