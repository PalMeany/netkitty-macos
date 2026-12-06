import SwiftUI

/// Settings → AI: your own OpenAI-compatible endpoint, model and key. The key goes to the
/// Keychain and is read only to make a request.
struct AISettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var keyText = ""
    @State private var status: Status?
    @State private var working = false

    private enum Status: Equatable {
        case ok(String)
        case failed(String)
    }

    var body: some View {
        @Bindable var ai = app.ai
        @Bindable var autocomplete = app.autocomplete
        SettingsCard(
            title: "AI",
            footer: "NetKitty has no AI service of its own. Requests go from this Mac straight to the endpoint "
                + "below, with your key, and only when you ask: Ask AI in a terminal’s side panel, Write with AI "
                + "in a snippet, and autocomplete if you turn it on below."
        ) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Endpoint").font(NK.Fonts.bodyMedium).foregroundStyle(NK.Palette.text)
                NKField(symbol: "network", prompt: AIEndpoint.defaultURL, text: $ai.endpoint, identifier: "aiEndpoint")
                Text("Any server with an OpenAI-compatible /chat/completions, such as OpenAI, OpenRouter, or Ollama and LM Studio on this Mac.")
                    .font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if (try? AIEndpoint.chatURL(ai.endpoint)) == nil {
                    Text(verbatim: AIError.badEndpoint.message).font(NK.Fonts.caption).foregroundStyle(NK.Palette.danger)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Model").font(NK.Fonts.bodyMedium).foregroundStyle(NK.Palette.text)
                NKField(symbol: "cpu", prompt: AIAssistant.defaultModel, text: $ai.model, identifier: "aiModel")
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("API key").font(NK.Fonts.bodyMedium).foregroundStyle(NK.Palette.text)
                HStack(spacing: NK.space.sm) {
                    NKField(
                        symbol: "key", prompt: ai.hasKey ? "Saved in the Keychain. Paste a new one to replace it." : "Paste your API key",
                        text: $keyText, secure: true, identifier: "aiKey")
                    Button("Save", action: saveKey)
                        .buttonStyle(NKChipButtonStyle())
                        .disabled(keyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || working)
                    if ai.hasKey {
                        Button("Remove", action: removeKey)
                            .buttonStyle(NKChipButtonStyle())
                            .disabled(working)
                    }
                }
            }
            HStack(spacing: NK.space.sm) {
                Button("Test", action: test)
                    .buttonStyle(NKChipButtonStyle())
                    .disabled(!ai.isConfigured || working)
                    .accessibilityIdentifier("aiTest")
                if working { ProgressView().controlSize(.small) }
                switch status {
                case .ok(let text)?:
                    Label(text, systemImage: "checkmark.circle.fill")
                        .font(NK.Fonts.caption).foregroundStyle(NK.Palette.accent)
                case .failed(let text)?:
                    Text(verbatim: text).font(NK.Fonts.caption).foregroundStyle(NK.Palette.danger)
                        .fixedSize(horizontal: false, vertical: true)
                case nil:
                    EmptyView()
                }
                Spacer(minLength: 0)
            }
        }
        SettingsCard(title: "Autocomplete") {
            SettingsRow(
                title: "Suggest with AI too",
                detail: "After a pause in typing, the line typed so far and the host’s system go to the model, "
                    + "which may add one suggestion. Needs autocomplete on in Terminal."
            ) {
                Toggle("", isOn: $autocomplete.useAI).toggleStyle(.switch).labelsHidden()
                    .tint(NK.Palette.accentFill).accessibilityIdentifier("autocompleteAI")
            }
            .disabled(!ai.isConfigured)
        }
    }

    private func saveKey() {
        let key = keyText
        working = true
        Task {
            do {
                try await app.ai.saveKey(key)
                keyText = ""
                status = nil
            } catch {
                status = .failed(error.displayMessage)
            }
            working = false
        }
    }

    private func removeKey() {
        working = true
        Task {
            do {
                try await app.ai.removeKey()
                status = nil
            } catch {
                status = .failed(error.displayMessage)
            }
            working = false
        }
    }

    private func test() {
        working = true
        status = nil
        Task {
            do {
                try await app.ai.test()
                status = .ok("The endpoint answered.")
            } catch {
                status = .failed(AIErrorText.message(error))
            }
            working = false
        }
    }
}

/// An AI failure as one plain sentence.
enum AIErrorText {
    static func message(_ error: Error) -> String {
        if let error = error as? AIError { return error.message }
        if error is CancellationError { return "Cancelled." }
        return error.displayMessage
    }
}
