import SwiftUI

/// Server-supplied text. It is always boxed and labelled, so that it can't pass for
/// something NetKitty itself is saying.
struct ServerTextBox: View {
    let name: String
    let instructions: String

    var body: some View {
        let cleanName = UntrustedText.cleaned(name, limit: 200)
        let cleanInstructions = UntrustedText.cleaned(instructions)
        if !cleanName.isEmpty || !cleanInstructions.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Label("From the server, not from NetKitty", systemImage: "server.rack")
                    .font(NK.Fonts.caption.weight(.semibold))
                    .foregroundStyle(NK.Palette.secondaryText)
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        if !cleanName.isEmpty {
                            Text(verbatim: cleanName).font(NK.Fonts.bodyMedium).foregroundStyle(NK.Palette.text)
                        }
                        if !cleanInstructions.isEmpty {
                            Text(verbatim: cleanInstructions)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(NK.Palette.text)
                        }
                    }
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 180)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .background(NK.Palette.app, in: RoundedRectangle(cornerRadius: NK.radius.md))
            .overlay(
                RoundedRectangle(cornerRadius: NK.radius.md).strokeBorder(NK.Palette.border)
            )
            .accessibilityIdentifier("serverText")
        }
    }
}

/// The server asks for a password or answers. Shown as a card over the tab that connects,
/// not as a window sheet, as Termius does.
struct AuthPromptSheet: View {
    let request: AuthPromptRequest
    /// Which hop asks, when the route has jump hosts: "Jump host 1 · bastion".
    var hop: String? = nil
    let onAnswer: (AuthPromptResponse) -> Void
    @State private var answers: [String]
    @FocusState private var focused: Int?

    init(request: AuthPromptRequest, hop: String? = nil, onAnswer: @escaping (AuthPromptResponse) -> Void) {
        self.request = request
        self.hop = hop
        self.onAnswer = onAnswer
        _answers = State(initialValue: Array(repeating: "", count: request.fields.count))
    }

    private var target: String {
        let host = request.port == 22 ? request.host : "\(request.host):\(request.port)"
        return "\(request.username)@\(host)"
    }

    var body: some View {
        PromptCard(symbol: "lock.fill", title: "Sign in", subtitle: target, hop: hop) {
            ServerTextBox(name: request.name, instructions: request.instructions)
            if request.kind == .keyboardInteractive, !request.fields.isEmpty {
                Label("The questions below come from the server", systemImage: "server.rack")
                    .font(NK.Fonts.caption.weight(.semibold))
                    .foregroundStyle(NK.Palette.secondaryText)
            }
            ForEach(Array(request.fields.enumerated()), id: \.offset) { index, field in
                VStack(alignment: .leading, spacing: 4) {
                    let label = UntrustedText.singleLine(field.text, limit: 200)
                    Text(verbatim: label.isEmpty ? defaultLabel : label)
                        .font(NK.Fonts.caption)
                        .foregroundStyle(NK.Palette.secondaryText)
                    Group {
                        if field.echo {
                            TextField("", text: $answers[index])
                                .autocorrectionDisabled()
                        } else {
                            SecureField("", text: $answers[index])
                        }
                    }
                    .textFieldStyle(.plain)
                    .font(NK.Fonts.body)
                    .foregroundStyle(NK.Palette.text)
                    .focused($focused, equals: index)
                    .padding(.horizontal, 10)
                    .frame(height: NK.size.field)
                    .background(RoundedRectangle(cornerRadius: NK.radius.md).strokeBorder(NK.Palette.border))
                    .accessibilityIdentifier("authField\(index)")
                }
            }
            if request.fields.isEmpty {
                Text("The server has nothing to ask. Continue when you’ve read this.")
                    .font(NK.Fonts.body)
                    .foregroundStyle(NK.Palette.secondaryText)
            }
        } buttons: {
            Button("Cancel", role: .cancel) { finish(.cancelled) }
                .buttonStyle(NKToolbarButtonStyle(prominent: true))
                .keyboardShortcut(.cancelAction)
            Spacer()
            Button("Continue") { finish(.answers(values: answers)) }
                .buttonStyle(NKPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("authContinue")
        }
        .onAppear { focused = 0 }
    }

    private var defaultLabel: String {
        request.kind == .password ? "Password" : "Answer"
    }

    private func finish(_ response: AuthPromptResponse) {
        onAnswer(response)
        answers = answers.map { _ in "" }
    }
}

/// A host seen for the first time: its fingerprint, to trust or not.
struct NewHostKeySheet: View {
    let key: PresentedHostKey
    /// Which hop asks, when the route has jump hosts.
    var hop: String? = nil
    let onAnswer: (Bool) -> Void

    var body: some View {
        PromptCard(
            symbol: "key.fill", title: "First connection to this host",
            subtitle: "\(key.host), port \(key.port)", hop: hop
        ) {
            Text(
                "NetKitty has not seen this host before, so it can’t tell whether this is the "
                    + "real server. Compare the fingerprint with one you got from a trusted source."
            )
            .font(NK.Fonts.body)
            .foregroundStyle(NK.Palette.text)
            .fixedSize(horizontal: false, vertical: true)
            FingerprintBox(title: key.algorithm, fingerprint: key.fingerprintSha256)
        } buttons: {
            Button("Don’t Connect", role: .cancel) { onAnswer(false) }
                .buttonStyle(NKToolbarButtonStyle(prominent: true))
                .keyboardShortcut(.cancelAction)
            Spacer()
            Button("Trust and Connect") { onAnswer(true) }
                .buttonStyle(NKPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("trustHostKey")
        }
    }
}

/// The card the connection's questions are asked in: a badge, a title, what is asked, and
/// the answers at the bottom.
struct PromptCard<Content: View, Buttons: View>: View {
    let symbol: String
    let title: String
    let subtitle: String
    /// Which hop of a route with jump hosts asks, above the title.
    var hop: String? = nil
    @ViewBuilder var content: Content
    @ViewBuilder var buttons: Buttons
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: NK.space.md) {
            HStack(spacing: NK.space.md) {
                SymbolBadge(symbol: symbol, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    if let hop {
                        Label(hop, systemImage: "point.3.connected.trianglepath.dotted")
                            .font(NK.Fonts.caption.weight(.semibold))
                            .foregroundStyle(NK.Palette.accent)
                            .lineLimit(1)
                            .accessibilityIdentifier("promptHop")
                    }
                    Text(verbatim: title).font(NK.Fonts.title).foregroundStyle(NK.Palette.text)
                    Text(verbatim: subtitle).font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
                }
            }
            content
            HStack(spacing: NK.space.sm) { buttons }
                .padding(.top, NK.space.xs)
        }
        .padding(NK.space.xl)
        // Narrows with a split pane instead of spilling out of it.
        .frame(minWidth: 280, maxWidth: 460)
        // The shadow is the card's alone: on the shape, not on what is inside it.
        .background(
            RoundedRectangle(cornerRadius: NK.radius.xl)
                .fill(NK.Palette.overlay)
                .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.14), radius: 24, y: 8))
        .overlay(RoundedRectangle(cornerRadius: NK.radius.xl).strokeBorder(NK.Palette.subtleBorder))
    }
}

struct FingerprintBox: View {
    let title: String
    let fingerprint: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title).font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
            Text(verbatim: fingerprint)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(NK.Palette.text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NK.Palette.app, in: RoundedRectangle(cornerRadius: NK.radius.md))
        .overlay(RoundedRectangle(cornerRadius: NK.radius.md).strokeBorder(NK.Palette.border))
    }
}

/// A changed host key blocks the session. There is no way through here except reviewing
/// both fingerprints and replacing the entry on purpose.
struct ChangedHostKeyView: View {
    let host: String
    let port: UInt16
    let trusted: [String]
    let presented: PresentedHostKey
    var error: String?
    let onReplace: () -> Void
    let onClose: () -> Void
    @State private var confirming = false
    @Environment(\.chrome) private var chrome

    var body: some View {
        NKScrollView {
            VStack(alignment: .leading, spacing: NK.space.md) {
                HStack(spacing: NK.space.md) {
                    SymbolBadge(symbol: "exclamationmark.shield.fill", color: NK.Palette.danger, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("The host key has changed")
                            .font(NK.Fonts.title)
                            .foregroundStyle(NK.Palette.danger)
                        Text(verbatim: "\(host), port \(port)")
                            .font(NK.Fonts.caption)
                            .foregroundStyle(NK.Palette.secondaryText)
                    }
                }
                Text(
                    "The server presented a different key from the one you trusted. This can "
                        + "mean someone is intercepting the connection. It can also mean the "
                        + "server was reinstalled. NetKitty has not connected."
                )
                .font(NK.Fonts.body)
                .foregroundStyle(NK.Palette.text)
                .fixedSize(horizontal: false, vertical: true)
                ForEach(trusted, id: \.self) { fingerprint in
                    FingerprintBox(title: "Trusted key", fingerprint: fingerprint)
                }
                FingerprintBox(
                    title: "Key presented now (\(presented.algorithm))",
                    fingerprint: presented.fingerprintSha256
                )
                Text("Only replace the key if the server’s administrator confirms this one.")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
                FormError(message: error)
                HStack(spacing: NK.space.sm) {
                    Button("Replace Trusted Key…", role: .destructive) { confirming = true }
                        .buttonStyle(NKChipButtonStyle(tint: NK.Palette.danger))
                        .accessibilityIdentifier("replaceHostKey")
                    Spacer()
                    Button("Close", action: onClose)
                        .buttonStyle(NKPrimaryButtonStyle())
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(NK.space.xxl)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(chrome.terminal)
        .accessibilityIdentifier("hostKeyChanged")
        .confirmationDialog(
            "Replace the trusted key?", isPresented: $confirming, titleVisibility: .visible
        ) {
            Button("Replace Key and Connect", role: .destructive, action: onReplace)
        } message: {
            Text("The new key is trusted on all your devices from now on.")
        }
    }
}

extension View {
    /// Raises this connection's questions, if `holder` is the one that shows them.
    func connectionPrompts(_ connection: ManagedConnection?, holder: UUID?) -> some View {
        modifier(ConnectionPromptsModifier(connection: connection, holder: holder))
    }
}

/// The questions sit on the tab or pane that connects, over a dimmed copy of it: the rest
/// of the window stays usable, and nothing under the card takes clicks until it is answered.
private struct ConnectionPromptsModifier: ViewModifier {
    let connection: ManagedConnection?
    let holder: UUID?

    private var active: ConnectionPrompt? {
        guard let connection, let holder, connection.presenter == holder else { return nil }
        return connection.prompt
    }

    func body(content: Content) -> some View {
        content.overlay {
            if let prompt = active {
                ZStack {
                    PromptScrim()
                        .contentShape(Rectangle())
                        .onTapGesture {}
                    Group {
                        switch prompt {
                        case .newHostKey(let key):
                            NewHostKeySheet(key: key, hop: connection?.askerName(jumpIndex: key.jumpIndex)) {
                                connection?.answerHostKey(trust: $0)
                            }
                        case .auth(let request):
                            AuthPromptSheet(request: request, hop: connection?.askerName(jumpIndex: request.jumpIndex)) {
                                connection?.answerAuth($0)
                            }
                        }
                    }
                    .id(prompt.id)
                    .padding(NK.space.xl)
                }
                .transition(.opacity)
                .accessibilityAddTraits(.isModal)
            }
        }
    }
}

/// The dimming under a connection's questions: lighter in the light theme, where black at
/// the dark theme's strength turns the window muddy.
struct PromptScrim: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SwiftUI.Color.black.opacity(scheme == .dark ? 0.40 : 0.16)
    }
}

