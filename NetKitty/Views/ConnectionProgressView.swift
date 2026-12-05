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
    @Environment(AppModel.self) private var app
    @Environment(SessionManager.self) private var sessions
    @Environment(\.chrome) private var chrome
    @State private var showsLog = true

    private var host: HostRecord? { app.vault.host(hostId) }

    var body: some View {
        VStack(spacing: NK.space.xxl) {
            header
            StepLine(stage: log.stage, failed: failure != nil)
                .frame(maxWidth: 420)
            if let failure {
                Text(verbatim: failure)
                    .font(NK.Fonts.body)
                    .foregroundStyle(NK.Palette.danger)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .frame(maxWidth: 460)
                    .accessibilityIdentifier("connectionError")
            }
            if showsLog, !log.entries.isEmpty {
                LogList(entries: log.entries)
            }
            buttons
        }
        .padding(NK.space.xxxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The terminal's own background in a terminal tab, the app's elsewhere.
        .background(chrome.terminal)
        .accessibilityIdentifier("connectionProgress")
    }

    private var header: some View {
        VStack(spacing: NK.space.sm) {
            OSBadge(hostLabel: host?.label ?? title, tags: host?.tags ?? [], size: 56)
            Text(verbatim: host?.label.isEmpty == false ? host!.label : title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(NK.Palette.text)
            if let host {
                Text(verbatim: "SSH \(ConnectionPool.target(host))")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
            }
        }
    }

    @ViewBuilder
    private var buttons: some View {
        HStack(spacing: NK.space.sm) {
            Button(showsLog ? "Hide logs" : "Show logs") { showsLog.toggle() }
                .buttonStyle(NKToolbarButtonStyle())
            Spacer(minLength: NK.space.lg)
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
                Button("Start over", action: onRetry)
                    .buttonStyle(NKPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("startOver")
            } else {
                Button("Cancel", action: onCancel)
                    .buttonStyle(NKToolbarButtonStyle(prominent: true))
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("cancelConnect")
            }
        }
        .frame(maxWidth: 520)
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
        VStack(alignment: .leading, spacing: 6) {
            ForEach(entries.suffix(8)) { entry in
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
        .frame(maxWidth: 520, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: NK.radius.lg).fill(NK.Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: NK.radius.lg).strokeBorder(NK.Palette.subtleBorder))
        .accessibilityIdentifier("connectionLog")
    }

    private func symbol(_ kind: ConnectionLog.Kind) -> String {
        switch kind {
        case .info: "circle.fill"
        case .waiting: "hourglass"
        case .success: "checkmark"
        case .failure: "xmark"
        }
    }

    private func color(_ kind: ConnectionLog.Kind) -> Color {
        switch kind {
        case .info: NK.Palette.tertiaryText
        case .waiting: NK.Palette.warning
        case .success: NK.Palette.success
        case .failure: NK.Palette.danger
        }
    }
}
