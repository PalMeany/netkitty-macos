import SwiftUI

/// "Touch your security key", and its PIN, over whatever window is in front. The core asks
/// through `SecurityKeyPrompts`; this shows what it asks, until it is answered or done.
struct SecurityKeyOverlay: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if let prompt = app.securityKeys.current {
            ZStack {
                Color.black.opacity(0.35).ignoresSafeArea()
                SecurityKeyCard(prompt: prompt, prompts: app.securityKeys)
            }
            .transition(.opacity)
        }
    }
}

struct SecurityKeyCard: View {
    let prompt: SecurityKeyPrompt
    let prompts: SecurityKeyPrompts
    @State private var pin = ""
    @FocusState private var pinFocused: Bool

    private var request: SecurityKeyRequest { prompt.request }

    var body: some View {
        VStack(spacing: NK.space.md) {
            Image(systemName: "key.horizontal.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(NK.Palette.onAccent)
                .frame(width: 52, height: 52)
                .background(Circle().fill(NK.Palette.accentFill))
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text(verbatim: title)
                    .font(NK.Fonts.title)
                    .foregroundStyle(NK.Palette.text)
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: request.purposeText)
                    .font(NK.Fonts.body)
                    .foregroundStyle(NK.Palette.secondaryText)
                if let fingerprint = request.keyFingerprint {
                    Text(verbatim: fingerprint)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(NK.Palette.tertiaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            switch prompt {
            case .touch:
                touchBody
            case .pin(_, let retry):
                pinBody(retry: retry)
            }
        }
        .padding(NK.space.xl)
        .frame(width: 360)
        .background(RoundedRectangle(cornerRadius: NK.radius.lg).fill(NK.Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: NK.radius.lg).strokeBorder(NK.Palette.subtleBorder))
        .shadow(color: .black.opacity(0.25), radius: 20, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("securityKeyPrompt")
    }

    private var title: String {
        switch prompt {
        case .touch: "Touch your security key"
        case .pin(_, let retry): retry ? "Wrong PIN. Try again" : "Enter your security key’s PIN"
        }
    }

    @ViewBuilder
    private var touchBody: some View {
        HStack(spacing: NK.space.sm) {
            ProgressView().controlSize(.small)
            Text("Waiting for a touch…")
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.secondaryText)
        }
        if request.purpose == .generate {
            Text("If you don’t touch it, this stops by itself.")
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.tertiaryText)
            Button("Hide") { prompts.cancel() }
                .buttonStyle(NKToolbarButtonStyle())
                .accessibilityIdentifier("securityKeyHide")
        } else {
            Button("Cancel") { prompts.cancel() }
                .buttonStyle(NKToolbarButtonStyle())
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("securityKeyCancel")
        }
    }

    @ViewBuilder
    private func pinBody(retry: Bool) -> some View {
        SecureField("PIN", text: $pin)
            .textFieldStyle(.plain)
            .font(NK.Fonts.body)
            .padding(.horizontal, NK.space.sm)
            .frame(height: NK.size.field)
            .background(
                RoundedRectangle(cornerRadius: NK.radius.md)
                    .strokeBorder(retry ? NK.Palette.danger : NK.Palette.border))
            .focused($pinFocused)
            .onSubmit(submit)
            .onAppear { pinFocused = true }
            .accessibilityIdentifier("securityKeyPin")
        if retry {
            Text("Too many wrong tries lock the key.")
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.warning)
        }
        HStack(spacing: NK.space.sm) {
            Button("Cancel") {
                pin = ""
                prompts.cancel()
            }
            .buttonStyle(NKToolbarButtonStyle())
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("securityKeyCancel")
            Spacer()
            Button("Continue", action: submit)
                .buttonStyle(NKPrimaryButtonStyle())
                .fixedSize()
                .disabled(pin.isEmpty)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("securityKeyContinue")
        }
    }

    /// The PIN goes to the core and is cleared here at once.
    private func submit() {
        guard !pin.isEmpty else { return }
        let entered = pin
        pin = ""
        prompts.answerPin(entered)
    }
}
