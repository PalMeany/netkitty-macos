import AppKit
import SwiftUI

private struct TerminalRepresentable: NSViewRepresentable {
    let tab: TerminalTab

    func makeNSView(context: Context) -> NetKittyTerminalView { tab.view }
    func updateNSView(_ view: NetKittyTerminalView, context: Context) {}
}

struct TerminalSessionView: View {
    let tab: TerminalTab
    var onClose: () -> Void = {}
    @Environment(AppModel.self) private var app
    @State private var keyError: String?

    private var model: TerminalSessionModel { tab.model }
    private var connection: ManagedConnection? { model.connection }

    var body: some View {
        ZStack {
            TerminalRepresentable(tab: tab)
                .accessibilityIdentifier("terminal")
                .onChange(of: app.terminalSettings.signature) { tab.apply(app.terminalSettings) }
                .onAppear { model.bellSeen() }
                .onChange(of: hostThemeId, initial: true) { _, id in tab.view.hostThemeId = id }
                // The host's Backspace and charset apply to an open session at once.
                .onChange(of: hostRecord?.backspace, initial: true) { _, stored in
                    tab.view.backspaceSendsControlH = BackspaceMode(stored: stored).sendsControlH
                }
                .onChange(of: hostRecord?.charset) { _, charset in model.charset = charset }
                .overlay { AutocompleteOverlay(controller: tab.autocomplete) }
                .onAppear { tab.autocomplete.app = app }

            if case .failed(.hostKeyChanged(let host, let port, let trusted, let presented))? =
                connection?.state
            {
                ChangedHostKeyView(
                    host: host, port: port, trusted: trusted, presented: presented,
                    error: keyError, onReplace: replaceKey,
                    onClose: onClose
                )
            } else if model.phase == .connecting || failure != nil {
                ConnectionProgressView(
                    hostId: model.hostId, title: model.hostLabel,
                    log: connection?.log ?? ConnectionLog(), failure: failure,
                    onCancel: { model.cancelConnecting() }, onClose: onClose,
                    onRetry: { Task { await model.start() } }
                )
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let line = endedLine {
                SessionEndedBar(
                    text: line, detail: model.reconnectSecondsLeft == nil ? nil : model.reconnectError,
                    countingDown: model.reconnectSecondsLeft != nil,
                    onReconnect: { model.reconnectNow() },
                    onCancel: { model.cancelAutoReconnect() }
                )
            }
        }
        .connectionPrompts(connection, holder: model.id)
    }

    private var hostThemeId: String? {
        model.isLocal ? nil : app.vault.host(model.hostId)?.terminalThemeId
    }

    private var hostRecord: HostRecord? {
        model.isLocal ? nil : app.vault.host(model.hostId)
    }

    private var failure: String? {
        if case .failed(let message) = model.phase { return message }
        return nil
    }

    private var endedLine: String? {
        switch model.phase {
        case .connecting, .running:
            return nil
        case .ended(let status):
            if let status { return "The session ended with status \(status)." }
            return "Disconnected."
        case .lost:
            if let seconds = model.reconnectSecondsLeft {
                return "The connection dropped. Reconnecting in \(seconds) s…"
            }
            if case .gaveUp(let attempts) = model.reconnectSchedule.state {
                return "The connection dropped. Could not reconnect after \(attempts) tries."
            }
            return "The connection dropped."
        case .failed:
            // The connection screen shows it, with the log.
            return nil
        }
    }

    private func replaceKey() {
        do {
            try connection?.replaceKeyAndReconnect(vault: app.vault)
            keyError = nil
            Task { await model.start() }
        } catch {
            keyError = error.displayMessage
        }
    }
}

struct SessionEndedBar: View {
    let text: String
    /// Why the last automatic try failed, under the text.
    var detail: String? = nil
    /// Reconnecting on its own: Cancel stops it, Reconnect Now skips the wait.
    var countingDown = false
    let onReconnect: () -> Void
    var onCancel: () -> Void = {}

    @Environment(\.chrome) private var chrome

    /// In the terminal's own colours, as the rest of a terminal tab's chrome.
    var body: some View {
        HStack(spacing: NK.space.sm) {
            Image(systemName: countingDown ? "arrow.clockwise.circle" : "bolt.horizontal.circle")
                .foregroundStyle(chrome.secondaryText)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: text)
                    .font(NK.Fonts.body)
                    .foregroundStyle(chrome.text)
                    .monospacedDigit()
                    .lineLimit(3)
                    .accessibilityIdentifier("sessionStatus")
                if let detail {
                    Text(verbatim: detail)
                        .font(NK.Fonts.caption)
                        .foregroundStyle(chrome.secondaryText)
                        .lineLimit(2)
                }
            }
            Spacer()
            if countingDown {
                Button("Cancel", action: onCancel)
                    .buttonStyle(ChromeChipButtonStyle())
                    // No Escape: a program in another pane may need it.
                    .accessibilityIdentifier("cancelReconnect")
            }
            Button(countingDown ? "Reconnect Now" : "Reconnect", action: onReconnect)
                .buttonStyle(ChromeChipButtonStyle(prominent: true))
                .shortcut(.reconnect)
                .accessibilityIdentifier("reconnect")
        }
        .padding(.horizontal, NK.space.md)
        .padding(.vertical, NK.space.sm)
        .background(chrome.surface)
        .overlay(alignment: .top) { Rectangle().fill(chrome.selected).frame(height: 1) }
    }
}
