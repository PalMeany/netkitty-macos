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
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        if !cleanName.isEmpty {
                            Text(verbatim: cleanName).font(.headline)
                        }
                        if !cleanInstructions.isEmpty {
                            Text(verbatim: cleanInstructions)
                                .font(.system(.body, design: .monospaced))
                        }
                    }
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 180)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8).strokeBorder(.separator)
            )
            .accessibilityIdentifier("serverText")
        }
    }
}

struct AuthPromptSheet: View {
    let request: AuthPromptRequest
    let onAnswer: (AuthPromptResponse) -> Void
    @State private var answers: [String]
    @FocusState private var focused: Int?

    init(request: AuthPromptRequest, onAnswer: @escaping (AuthPromptResponse) -> Void) {
        self.request = request
        self.onAnswer = onAnswer
        _answers = State(initialValue: Array(repeating: "", count: request.fields.count))
    }

    private var target: String {
        let host = request.port == 22 ? request.host : "\(request.host):\(request.port)"
        return "\(request.username)@\(host)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Sign in").font(.title2.weight(.semibold))
                Text(verbatim: target).foregroundStyle(.secondary)
            }
            ServerTextBox(name: request.name, instructions: request.instructions)
            if request.kind == .keyboardInteractive, !request.fields.isEmpty {
                Label("The questions below come from the server", systemImage: "server.rack")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(request.fields.enumerated()), id: \.offset) { index, field in
                VStack(alignment: .leading, spacing: 4) {
                    let label = UntrustedText.singleLine(field.text, limit: 200)
                    Text(verbatim: label.isEmpty ? defaultLabel : label)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    if field.echo {
                        TextField("", text: $answers[index])
                            .autocorrectionDisabled()
                            .focused($focused, equals: index)
                            .accessibilityIdentifier("authField\(index)")
                    } else {
                        SecureField("", text: $answers[index])
                            .focused($focused, equals: index)
                            .accessibilityIdentifier("authField\(index)")
                    }
                }
            }
            if request.fields.isEmpty {
                Text("The server has nothing to ask. Continue when you’ve read this.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { finish(.cancelled) }
                    .keyboardShortcut(.cancelAction)
                Button("Continue") { finish(.answers(values: answers)) }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("authContinue")
            }
        }
        .padding(22)
        .frame(width: 440)
        .interactiveDismissDisabled()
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

struct NewHostKeySheet: View {
    let key: PresentedHostKey
    let onAnswer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("First connection to this host")
                .font(.title2.weight(.semibold))
            Text(verbatim: "\(key.host), port \(key.port)")
                .foregroundStyle(.secondary)
            Text(
                "NetKitty has not seen this host before, so it can’t tell whether this is the "
                    + "real server. Compare the fingerprint with one you got from a trusted source."
            )
            .fixedSize(horizontal: false, vertical: true)
            FingerprintBox(title: key.algorithm, fingerprint: key.fingerprintSha256)
            HStack {
                Spacer()
                Button("Don’t Connect", role: .cancel) { onAnswer(false) }
                    .keyboardShortcut(.cancelAction)
                Button("Trust and Connect") { onAnswer(true) }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("trustHostKey")
            }
        }
        .padding(22)
        .frame(width: 480)
        .interactiveDismissDisabled()
    }
}

struct FingerprintBox: View {
    let title: String
    let fingerprint: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title).font(.callout).foregroundStyle(.secondary)
            Text(verbatim: fingerprint)
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Label("The host key has changed", systemImage: "exclamationmark.shield.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.red)
                Text(verbatim: "\(host), port \(port)").foregroundStyle(.secondary)
                Text(
                    "The server presented a different key from the one you trusted. This can "
                        + "mean someone is intercepting the connection. It can also mean the "
                        + "server was reinstalled. NetKitty has not connected."
                )
                .fixedSize(horizontal: false, vertical: true)
                ForEach(trusted, id: \.self) { fingerprint in
                    FingerprintBox(title: "Trusted key", fingerprint: fingerprint)
                }
                FingerprintBox(
                    title: "Key presented now (\(presented.algorithm))",
                    fingerprint: presented.fingerprintSha256
                )
                Text("Only replace the key if the server’s administrator confirms this one.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                FormError(message: error)
                HStack {
                    Button("Replace Trusted Key…", role: .destructive) { confirming = true }
                        .accessibilityIdentifier("replaceHostKey")
                    Spacer()
                    Button("Close", action: onClose)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(24)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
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

private struct ConnectionPromptsModifier: ViewModifier {
    let connection: ManagedConnection?
    let holder: UUID?

    private var active: ConnectionPrompt? {
        guard let connection, let holder, connection.presenter == holder else { return nil }
        return connection.prompt
    }

    func body(content: Content) -> some View {
        content.sheet(
            item: Binding(
                get: { active },
                set: { value in
                    // A sheet only goes away by being answered.
                    _ = value
                }
            )
        ) { prompt in
            switch prompt {
            case .newHostKey(let key):
                NewHostKeySheet(key: key) { connection?.answerHostKey(trust: $0) }
            case .auth(let request):
                AuthPromptSheet(request: request) { connection?.answerAuth($0) }
            }
        }
    }
}

/// While a connection is being made: what is happening, and always a way out, because a
/// silent server would otherwise wait forever.
struct ConnectingCard: View {
    let title: String
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(verbatim: "Connecting to \(title)…")
            Button("Cancel", action: onCancel)
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("cancelConnect")
        }
        .padding(22)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}
