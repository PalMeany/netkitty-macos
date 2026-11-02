import AppKit
import SwiftUI

/// The content of a session window. Nothing behind this shows while the app is locked.
struct SessionRootView: View {
    let content: SessionContent
    @Environment(AppModel.self) private var app

    var body: some View {
        ZStack {
            switch content {
            case .terminal(let tab):
                if !app.isLocked {
                    TerminalSessionView(tab: tab)
                }
            case .files(let model):
                if !app.isLocked {
                    SftpBrowserView(model: model)
                }
            }
            if app.isLocked {
                LockedCover()
            }
        }
        .background(WindowTitleSetter(title: windowTitle))
    }

    private var windowTitle: String {
        guard !app.isLocked else { return "NetKitty" }
        switch content {
        case .terminal(let tab): return tab.model.title
        case .files(let model): return "\(model.title) — Files"
        }
    }
}

/// Sets the title on the real window. A locked app must not show host names there either.
private struct WindowTitleSetter: NSViewRepresentable {
    let title: String

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let title = self.title
        DispatchQueue.main.async {
            view.window?.title = title
        }
    }
}

private struct TerminalRepresentable: NSViewRepresentable {
    let tab: TerminalTab

    func makeNSView(context: Context) -> NetKittyTerminalView { tab.view }
    func updateNSView(_ view: NetKittyTerminalView, context: Context) {}
}

struct TerminalSessionView: View {
    let tab: TerminalTab
    @Environment(AppModel.self) private var app
    @State private var keyError: String?

    private var model: TerminalSessionModel { tab.model }
    private var connection: ManagedConnection? { model.connection }

    var body: some View {
        ZStack {
            TerminalRepresentable(tab: tab)
                .accessibilityIdentifier("terminal")
                .onChange(of: fontSignature) { tab.view.apply(app.terminalSettings) }

            if case .failed(.hostKeyChanged(let host, let port, let trusted, let presented))? =
                connection?.state
            {
                ChangedHostKeyView(
                    host: host, port: port, trusted: trusted, presented: presented,
                    error: keyError, onReplace: replaceKey,
                    onClose: { tab.view.window?.performClose(nil) }
                )
            } else if connection?.state == .connecting || isOpening {
                ConnectingCard(title: model.hostLabel) { model.cancelConnecting() }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let line = endedLine {
                SessionEndedBar(text: line) { model.reconnect() }
            }
        }
        .connectionPrompts(connection, holder: model.id)
    }

    /// The settings the view has to be rebuilt for.
    private var fontSignature: String {
        let settings = app.terminalSettings
        return "\(settings.fontName)|\(settings.fontSize)|\(settings.themeId)|"
            + "\(settings.optionAsMeta)|\(settings.scrollback)"
    }

    private var isOpening: Bool {
        model.phase == .connecting && connection?.state == .connected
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
        case .failed(let message):
            return message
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
