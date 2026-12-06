import AppKit
import SwiftUI

/// What a tab shows until its session is up, and after an attempt fails: the host, a line of
/// steps and the log of the attempt, as Termius does.
struct ConnectionProgressView: View {
    let hostId: String
    let title: String
    let log: ConnectionLog
    /// Set when the attempt failed; the screen then offers to start over.
    let failure: String?
    var onCancel: () -> Void = {}
    var onClose: () -> Void = {}
    var onRetry: () -> Void = {}
    /// The jump hosts and proxy, and where an attempt failed. By default the connection's
    /// own, from the pool.
    var route: HostRoute? = nil
    var failedAt: HostRoute.Point? = nil
    @Environment(AppModel.self) private var app
    @Environment(SessionManager.self) private var sessions
    @Environment(\.chrome) private var chrome
    /// Set once the user shows or hides the log. Until then it is open only after a failure.
    @State private var logToggled: Bool?
    @State private var copied = false

    private var host: HostRecord? { app.vault.host(hostId) }
    private var connection: ManagedConnection? { app.pool.connections[hostId] }
    private var shownRoute: HostRoute { route ?? connection?.route ?? .direct }
    private var shownFailure: HostRoute.Point? {
        guard failure != nil else { return nil }
        return failedAt ?? connection?.failedAt
    }
    private var showsLog: Bool { !log.entries.isEmpty && (logToggled ?? (failure != nil)) }

    var body: some View {
        VStack(alignment: .leading, spacing: NK.space.xl) {
            header
            if !shownRoute.isDirect {
                RouteChips(
                    route: shownRoute, destination: host?.label.isEmpty == false ? host!.label : title,
                    failedAt: shownFailure)
            }
            StepLine(stage: log.stage, failed: failure != nil)
            if let failure {
                VStack(alignment: .center, spacing: NK.space.xs) {
                    Text("Connection failed")
                        .font(NK.Fonts.bodyMedium)
                        .foregroundStyle(NK.Palette.danger)
                    Text(verbatim: failure)
                        .font(NK.Fonts.body)
                        .foregroundStyle(NK.Palette.text)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .multilineTextAlignment(.center)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("connectionError")
            }
            if showsLog {
                LogList(entries: log.entries)
            }
            buttons
        }
        .frame(maxWidth: 520)
        .padding(NK.space.xxxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The terminal's own background in a terminal tab, the app's elsewhere.
        .background(chrome.terminal)
        // A container: its own id must not replace the ids of the buttons inside it.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("connectionProgress")
    }

    /// The host at the left, as Termius sets it, and the log's button at the right.
    private var header: some View {
        HStack(spacing: NK.space.md) {
            OSBadge(hostLabel: host?.label ?? title, tags: host?.tags ?? [], size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: host?.label.isEmpty == false ? host!.label : title)
                    .font(NK.Fonts.title)
                    .foregroundStyle(NK.Palette.text)
                if let host {
                    Text(verbatim: "SSH \(host.address):\(host.port)")
                        .font(NK.Fonts.caption)
                        .foregroundStyle(NK.Palette.secondaryText)
                }
            }
            Spacer(minLength: NK.space.md)
            if failure != nil, !log.entries.isEmpty {
                Button(copied ? "Copied" : "Copy logs") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(log.plainText(), forType: .string)
                    copied = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(2))
                        copied = false
                    }
                }
                .buttonStyle(NKToolbarButtonStyle(prominent: true))
                .accessibilityIdentifier("copyLogs")
            } else if !log.entries.isEmpty {
                Button(showsLog ? "Hide logs" : "Show logs") { logToggled = !showsLog }
                    .buttonStyle(NKToolbarButtonStyle(prominent: true))
                    .accessibilityIdentifier("toggleLogs")
            }
        }
    }

    /// Close and Edit host at the left, Start over at the right, as in Termius.
    private var buttons: some View {
        HStack(spacing: NK.space.sm) {
            if failure != nil {
                Button("Close", action: onClose)
                    .buttonStyle(NKToolbarButtonStyle(prominent: true))
                    .accessibilityIdentifier("closeConnection")
                if host != nil {
                    Button("Edit host") {
                        MainWindowRequests.shared.editHost = hostId
                        sessions.strip.select(.vaults)
                    }
                    .buttonStyle(NKToolbarButtonStyle(prominent: true))
                    .accessibilityIdentifier("editHostFromConnection")
                }
                Spacer(minLength: NK.space.lg)
                Button("Start over", action: onRetry)
                    .buttonStyle(NKPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("startOver")
            } else {
                // Closing here stops the attempt; nothing is left half open.
                Button("Close", action: onCancel)
                    .buttonStyle(NKToolbarButtonStyle(prominent: true))
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("cancelConnect")
                Spacer()
            }
        }
        .padding(.top, NK.space.sm)
    }
}

/// Connect, check the key, sign in, open: a dot per step on a line.
private struct StepLine: View {
    let stage: ConnectionLog.Stage
    let failed: Bool

    private static let steps: [(ConnectionLog.Stage, String, String)] = [
        (.connecting, "network", "Connect"),
        (.verifying, "key.fill", "Host key"),
        (.authenticating, "lock.fill", "Sign in"),
        (.opening, "apple.terminal", "Open"),
    ]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, step in
                if index > 0 {
                    Rectangle()
                        .fill(step.0 <= stage ? NK.Palette.accent : NK.Palette.border)
                        .frame(height: 2)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 18)
                }
                node(step, isLast: index == Self.steps.count - 1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(failed ? "Connection failed" : "Connecting")
    }

    private func node(_ step: (ConnectionLog.Stage, String, String), isLast: Bool) -> some View {
        let reached = step.0 <= stage || (isLast && stage == .done)
        let current = step.0 == stage || (stage == .done && isLast)
        let color: Color =
            failed && current ? NK.Palette.danger : (reached ? NK.Palette.accent : NK.Palette.tertiaryText)
        return VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(reached ? color.opacity(0.18) : NK.Palette.surface)
                Circle()
                    .strokeBorder(color, lineWidth: current ? 2 : 1)
                Image(systemName: failed && current ? "xmark" : step.1)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(color)
            }
            .frame(width: 32, height: 32)
            Text(verbatim: step.2)
                .font(NK.Fonts.micro)
                .foregroundStyle(reached ? NK.Palette.text : NK.Palette.tertiaryText)
                .fixedSize()
        }
    }
}

/// The attempt's log, newest last.
private struct LogList: View {
    let entries: [ConnectionLog.Entry]

    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    var body: some View {
        // The whole attempt scrolls inside the card, newest at the bottom, as in Termius.
        ScrollViewReader { proxy in
            // Its own height while it fits, then a scrolling card no taller than 240pt;
            // wrapped lines are never squeezed.
            Group {
                if Self.lineCount(entries) <= 8 {
                    rows.fixedSize(horizontal: false, vertical: true)
                } else {
                    NKScrollView { rows }.frame(height: 240)
                }
            }
            .frame(maxWidth: 520)
                .onAppear { proxy.scrollTo(entries.last?.id, anchor: .bottom) }
                .onChange(of: entries.last?.id) { _, id in proxy.scrollTo(id, anchor: .bottom) }
        }
        .background(RoundedRectangle(cornerRadius: NK.radius.lg).fill(NK.Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: NK.radius.lg).strokeBorder(NK.Palette.subtleBorder))
        .clipShape(RoundedRectangle(cornerRadius: NK.radius.lg))
        // A container: its own id must not replace the ids of the buttons inside it.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("connectionLog")
    }

    /// About how many lines the entries take at the card's width: each line holds some 60
    /// characters of the monospaced text beside the time. Past 8 lines the card scrolls.
    static func lineCount(_ entries: [ConnectionLog.Entry]) -> Int {
        entries.reduce(0) { $0 + min(3, max(1, ($1.text.count + 59) / 60)) }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(entries) { entry in
                HStack(alignment: .firstTextBaseline, spacing: NK.space.sm) {
                    Image(systemName: symbol(entry.kind))
                        .font(.system(size: entry.kind == .info ? 6 : 11, weight: .semibold))
                        .foregroundStyle(color(entry.kind))
                        .frame(width: 14)
                    Text(verbatim: Self.time.string(from: entry.date))
                        .foregroundStyle(NK.Palette.tertiaryText)
                    Text(verbatim: entry.text)
                        .foregroundStyle(entry.kind == .failure ? NK.Palette.danger : NK.Palette.text)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.system(size: 12, design: .monospaced))
            }
        }
        .textSelection(.enabled)
        .padding(NK.space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func symbol(_ kind: ConnectionLog.Kind) -> String {
        switch kind {
        case .info: "circle.fill"
        case .waiting: "hourglass"
        case .success: "checkmark"
        case .warning: "exclamationmark.triangle.fill"
        case .failure: "xmark"
        }
    }

    private func color(_ kind: ConnectionLog.Kind) -> Color {
        switch kind {
        case .info: NK.Palette.tertiaryText
        case .waiting: NK.Palette.warning
        case .success: NK.Palette.success
        case .warning: NK.Palette.warning
        case .failure: NK.Palette.danger
        }
    }
}
