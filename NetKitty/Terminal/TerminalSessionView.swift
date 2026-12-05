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
                .onChange(of: fontSignature) { tab.view.apply(app.terminalSettings) }
                .onChange(of: hostThemeId, initial: true) { _, id in tab.view.hostThemeId = id }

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
                SessionEndedBar(text: line) { model.reconnect() }
            }
        }
        .connectionPrompts(connection, holder: model.id)
    }

    private var hostThemeId: String? {
        model.isLocal ? nil : app.vault.host(model.hostId)?.terminalThemeId
    }

    /// The settings the view has to be rebuilt for.
    private var fontSignature: String {
        let settings = app.terminalSettings
        return "\(settings.fontName)|\(settings.fontSize)|\(settings.themeId)|"
            + "\(settings.optionAsMeta)|\(settings.scrollback)"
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
    let onReconnect: () -> Void

    var body: some View {
        HStack {
            Text(verbatim: text)
                .lineLimit(3)
                .accessibilityIdentifier("sessionStatus")
            Spacer()
            Button("Reconnect", action: onReconnect)
                .keyboardShortcut("r")
                .accessibilityIdentifier("reconnect")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }
}
