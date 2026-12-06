import SwiftTerm
import SwiftUI

extension SessionManager {
    /// The system of the focused pane's host, as the AI prompts name it.
    var activeHostOS: String? {
        guard let model = activeTab?.terminal.model else { return nil }
        if model.isLocal { return HostOS.macos.rawValue }
        guard let host = app.vault.host(model.hostId) else { return nil }
        return HostOS.guess(label: host.label, tags: host.tags).rawValue
    }

    /// The end of the focused pane's text, for "Include last output".
    func activeLastOutput(lines: Int = 40) -> String {
        guard let snapshot = activeTab?.terminal.view.terminalContentSnapshot(
            region: .history(maximumScrollbackRows: lines))
        else { return "" }
        return AIPrompts.lastOutput(snapshot.rows.map(\.text), maxLines: lines)
    }
}

/// The side panel's Ask AI page: a request in plain words becomes a shell command for this
/// host, which is shown and can be changed. It goes to the terminal only on Paste or Run.
struct PanelAskAI: View {
    @Environment(AppModel.self) private var app
    @Environment(SessionManager.self) private var sessions
    @Environment(\.chrome) private var chrome
    @State private var request = ""
    @State private var includeOutput = false
    @State private var command = ""
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: NK.space.md) {
            if !app.ai.isConfigured {
                notSetUp
            } else {
                form
            }
        }
        .padding(.horizontal, NK.space.md)
    }

    private var notSetUp: some View {
        VStack(spacing: NK.space.sm) {
            Image(systemName: "sparkles")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(chrome.secondaryText)
                .frame(width: 48, height: 48)
                .background(RoundedRectangle(cornerRadius: NK.radius.lg).fill(chrome.surface))
            Text("Ask AI for a command").font(NK.Fonts.bodyMedium).foregroundStyle(chrome.text)
            Text("Use your own OpenAI-compatible endpoint and API key. Add them in Settings → AI.")
                .font(NK.Fonts.caption).foregroundStyle(chrome.secondaryText)
            SettingsLink { Text("Open Settings") }
                .buttonStyle(ChromeChipButtonStyle(prominent: true))
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.top, 120)
    }

    private var form: some View {
        let working = task != nil
        let canSend = sessions.activeTab?.canSend == true
        return VStack(alignment: .leading, spacing: NK.space.md) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "sparkles").foregroundStyle(chrome.accent).padding(.top, 2)
                TextField("Describe what to do", text: $request, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...5)
                    .foregroundStyle(chrome.text)
                    .focused($focused)
                    .onSubmit(ask)
                    .accessibilityIdentifier("askAIField")
            }
            .font(NK.Fonts.body)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(chrome.surface))
            Button {
                includeOutput.toggle()
            } label: {
                HStack(spacing: NK.space.sm) {
                    Image(systemName: includeOutput ? "checkmark.square.fill" : "square")
                        .foregroundStyle(includeOutput ? chrome.accent : chrome.secondaryText)
                    Text("Include last output").foregroundStyle(chrome.text)
                }
                .font(NK.Fonts.body)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Sends the last 40 lines of this terminal with the request")
            HStack {
                Text(verbatim: "For \(AIPrompts.systemName(sessions.activeHostOS))")
                    .font(NK.Fonts.caption).foregroundStyle(chrome.secondaryText).lineLimit(1)
                Spacer(minLength: NK.space.sm)
                if working {
                    ProgressView().controlSize(.small)
                    Button("Cancel") { cancel() }.buttonStyle(ChromeChipButtonStyle())
                } else {
                    Button("Ask", action: ask)
                        .buttonStyle(ChromeChipButtonStyle(prominent: true))
                        .disabled(request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("askAI")
                }
            }
            if let error {
                Text(verbatim: error).font(NK.Fonts.caption).foregroundStyle(NK.Palette.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !command.isEmpty {
                Rectangle().fill(chrome.surface).frame(height: 1)
                PanelSectionTitleText(title: "Command")
                TextEditor(text: $command)
                    .font(.system(size: 12, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .foregroundStyle(chrome.text)
                    .padding(6)
                    .frame(minHeight: 60, maxHeight: 160)
                    .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(chrome.surface))
                    .accessibilityLabel("Command")
                    .accessibilityIdentifier("aiCommand")
                HStack {
                    Text("Check it before you run it.")
                        .font(NK.Fonts.caption).foregroundStyle(chrome.secondaryText)
                    Spacer(minLength: NK.space.sm)
                    Button("Paste") { sessions.send(command, run: false) }
                        .buttonStyle(ChromeChipButtonStyle())
                        .disabled(!canSend)
                        .help("Paste into the terminal, without running it")
                    Button("Run") { sessions.send(command, run: true) }
                        .buttonStyle(ChromeChipButtonStyle(prominent: true))
                        .disabled(!canSend)
                        .help("Run in the terminal")
                }
            }
        }
        .onAppear { focused = true }
        .onDisappear { cancel() }
    }

    private func ask() {
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, task == nil else { return }
        error = nil
        let os = sessions.activeHostOS
        let output = includeOutput ? sessions.activeLastOutput() : nil
        task = Task {
            do {
                command = try await app.ai.command(for: text, os: os, lastOutput: output)
            } catch is CancellationError {
            } catch {
                self.error = AIErrorText.message(error)
            }
            task = nil
        }
    }

    private func cancel() {
        task?.cancel()
        task = nil
    }
}

private struct PanelSectionTitleText: View {
    let title: String
    @Environment(\.chrome) private var chrome

    var body: some View {
        Text(verbatim: title)
            .font(NK.Fonts.bodyMedium)
            .foregroundStyle(chrome.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Write with AI, in a snippet editor: the description becomes the script. What was in the
/// script is replaced only when the model answers.
struct GenerateSnippetButton: View {
    let description: String
    let onScript: (String) -> Void
    @Environment(AppModel.self) private var app
    @State private var task: Task<Void, Never>?
    @State private var error: String?

    var body: some View {
        if app.ai.isConfigured {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: NK.space.sm) {
                    Button {
                        task == nil ? generate() : cancel()
                    } label: {
                        Label(task == nil ? "Write with AI" : "Cancel", systemImage: "sparkles")
                    }
                    .disabled(description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("Writes the script from the description, with the model in Settings → AI")
                    .accessibilityIdentifier("generateSnippet")
                    if task != nil { ProgressView().controlSize(.small) }
                }
                if let error {
                    Text(verbatim: error).font(NK.Fonts.caption).foregroundStyle(NK.Palette.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .onDisappear { cancel() }
        }
    }

    private func generate() {
        let text = description
        error = nil
        task = Task {
            do {
                onScript(try await app.ai.snippet(for: text))
            } catch is CancellationError {
            } catch {
                self.error = AIErrorText.message(error)
            }
            task = nil
        }
    }

    private func cancel() {
        task?.cancel()
        task = nil
    }
}
