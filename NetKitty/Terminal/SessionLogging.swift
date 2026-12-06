import AppKit
import SwiftUI

/// Session logs in the app: starting and stopping a recording, and showing the folder.
/// See `SessionRecorder` for what is written.
extension SessionManager {
    /// A new session on a host records from the start when Settings or the host says so.
    func applySessionLogPolicy(to terminal: TerminalTab) {
        let model = terminal.model
        let host = model.isLocal ? nil : app.vault.host(model.hostId)
        guard app.sessionLogs.recordsAtStart(host: host, isLocal: model.isLocal) else { return }
        model.startRecording(app.sessionLogs.makeRecorder(hostLabel: model.hostLabel))
    }

    /// Start or Stop Recording Output, for the focused pane.
    func toggleRecording() {
        guard let model = activeTab?.terminal.model else { return }
        if model.isRecording {
            model.stopRecording()
        } else {
            model.startRecording(app.sessionLogs.makeRecorder(hostLabel: model.hostLabel))
        }
    }

    /// Shows the file being written in Finder, or else the logs folder, made if need be.
    func showSessionLogs() {
        if let file = activeTab?.terminal.model.recordingFile,
            FileManager.default.fileExists(atPath: file.path)
        {
            NSWorkspace.shared.activateFileViewerSelecting([file])
            return
        }
        let folder = app.sessionLogs.folder
        try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        NSWorkspace.shared.open(folder)
    }
}

/// The record button in the side panel's header: red while the focused pane's output goes
/// to a file.
struct RecordOutputButton: View {
    @Environment(SessionManager.self) private var sessions
    @Environment(\.chrome) private var chrome

    var body: some View {
        let model = sessions.activeTab?.terminal.model
        let recording = model?.isRecording == true
        Button {
            sessions.toggleRecording()
        } label: {
            Image(systemName: recording ? "record.circle.fill" : "record.circle")
                .foregroundStyle(recording ? NK.Palette.danger : chrome.secondaryText)
        }
        .buttonStyle(ChromeIconButtonStyle(isActive: recording))
        .help(recording ? "Stop Recording Output" : (model?.recordingError ?? "Start Recording Output"))
        .accessibilityLabel(recording ? "Stop Recording Output" : "Start Recording Output")
        .accessibilityIdentifier("recordOutput")
        .disabled(model == nil)
    }
}

/// Settings → Terminal → Session logs.
struct SessionLogSettingsCard: View {
    @Environment(AppModel.self) private var app
    @Environment(SessionManager.self) private var sessions

    var body: some View {
        @Bindable var logs = app.sessionLogs
        SettingsCard(
            title: "Session logs",
            footer: "Only what the server sends is saved, never what you type. "
                + "Commands the shell echoes back are part of that output, so they are saved too."
        ) {
            SettingsRow(
                title: "Log session output to file",
                detail: "For every host. A host can turn it on or off for itself under Show more."
            ) {
                Toggle("", isOn: $logs.logByDefault).toggleStyle(.switch).labelsHidden()
                    .tint(NK.Palette.accentFill).accessibilityIdentifier("sessionLogByDefault")
            }
            SettingsRow(title: "Save as plain text", detail: "Leaves out colors and control codes.") {
                Toggle("", isOn: $logs.plainText).toggleStyle(.switch).labelsHidden()
                    .tint(NK.Palette.accentFill).accessibilityIdentifier("sessionLogPlainText")
            }
            SettingsRow(title: "Folder", detail: abbreviated(logs.folder.path)) {
                HStack(spacing: NK.space.xs) {
                    if !logs.folderPath.isEmpty {
                        Button("Use Default") { logs.folderPath = "" }
                            .buttonStyle(NKChipButtonStyle())
                    }
                    Button("Choose…", action: choose).buttonStyle(NKChipButtonStyle())
                    Button("Show") { sessions.showSessionLogs() }
                        .buttonStyle(NKChipButtonStyle())
                        .help("Show Session Logs in Finder")
                }
            }
        }
    }

    private func abbreviated(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Use Folder"
        panel.message = "Session logs go into a folder for each host inside this one."
        if panel.runModal() == .OK, let url = panel.url {
            app.sessionLogs.folderPath = url.path
        }
    }
}

/// Show more → Session logs, in the host inspector: as in Settings, or on or off for this
/// host alone.
struct HostSessionLogPicker: View {
    @Binding var logging: Bool?
    @Environment(AppModel.self) private var app

    var body: some View {
        NKPickerField(
            symbol: "record.circle", prompt: "Session logs",
            selection: $logging,
            options: [(true, "Log output to file"), (false, "Don’t log output")],
            noneTitle: app.sessionLogs.logByDefault ? "Default from Settings: on" : "Default from Settings: off",
            noneIsChoice: true)
            .help("Saves what this host sends to a file on this Mac. What you type is never saved.")
    }
}
