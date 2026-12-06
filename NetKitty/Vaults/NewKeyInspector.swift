import SwiftUI

/// Making a key, or bringing one in, in the inspector rather than a sheet, as Termius does.
/// The private key is read from a file dropped or chosen here, or pasted; it never leaves
/// this view except into the vault.
struct NewKeyInspector: View {
    @State var importing: Bool
    let onDone: (SshKeyRecord?) -> Void
    @Environment(AppModel.self) private var app
    @State private var label = ""
    @State private var type: SshKeyType = .default
    @State private var privateKey = ""
    @State private var passphrase = ""
    /// What the core read from the pasted key, worked out off the main thread: an
    /// encrypted PKCS#8 key takes a moment to try.
    @State private var facts: SshKeyFacts?
    @State private var checked = false
    @State private var checking: Task<Void, Never>?
    @State private var working = false
    @State private var error: String?
    /// Make the key on a FIDO2 security key rather than in the vault.
    @State private var onToken: Bool
    @State private var tokenType: SecurityKeyType = .ed25519
    @State private var requirePin = false
    private let tokensSupported: Bool

    init(
        importing: Bool, type: SshKeyType = .default, securityKey: Bool = false,
        securityKeysSupported: Bool = SecurityKeyPrompts.supported,
        onDone: @escaping (SshKeyRecord?) -> Void
    ) {
        _importing = State(initialValue: importing)
        _type = State(initialValue: type)
        _onToken = State(initialValue: securityKey && securityKeysSupported)
        tokensSupported = securityKeysSupported
        self.onDone = onDone
    }

    private var format: PrivateKeyFormat { PrivateKeyFormat.detect(privateKey) }

    private var canSave: Bool {
        !working && !label.trimmingCharacters(in: .whitespaces).isEmpty && (!importing || facts != nil)
    }

    var body: some View {
        InspectorPanel(title: importing ? "Import Key" : "New Key", onClose: close, showsMenu: false) {
            EmptyView()
        } content: {
            InspectorSection {
                NKSegments(selection: $importing, options: [(false, "Generate"), (true, "Import")])
                NKField(prompt: "Label", text: $label, identifier: "keyLabel")
                if !importing {
                    if tokensSupported {
                        NKSegments(selection: $onToken, options: [(false, "In the vault"), (true, "Security key (FIDO2)")])
                            .accessibilityIdentifier("keyWhere")
                    }
                    if onToken {
                        securityKeyFields
                    } else {
                        KeyTypePicker(selection: $type)
                        Text("It is encrypted in your vault and syncs to your devices.")
                            .font(NK.Fonts.caption)
                            .foregroundStyle(NK.Palette.tertiaryText)
                    }
                }
            }
            .disabled(working)
            if importing {
                InspectorSection(title: "Private key") {
                    PasteBox(
                        prompt: "Drop a key file here, or paste the key", text: $privateKey,
                        identifier: "keyText", onDrop: read)
                    Button("Choose File…") {
                        Task { @MainActor in
                            if let url = await OpenPanel.chooseFile(
                                title: "Choose a Private Key", message: "Pick the private key file to import.")
                            {
                                read(url)
                            }
                        }
                    }
                    .buttonStyle(NKNeutralWideButtonStyle())
                    .accessibilityIdentifier("chooseKeyFile")
                    NKField(symbol: "lock", prompt: "Passphrase, if it has one", text: $passphrase, secure: true)
                    keyStatus
                }
            }
            FormError(message: error)
        } footer: {
            Button(action: save) {
                HStack(spacing: NK.space.sm) {
                    if working { ProgressView().controlSize(.small) }
                    Text(importing ? "Import Key" : working ? (onToken ? "Touch your key…" : "Generating…") : "Generate Key")
                }
            }
            .buttonStyle(NKPrimaryButtonStyle(fullWidth: true))
            .disabled(!canSave)
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("saveKey")
        }
        .onChange(of: privateKey) { _, _ in check() }
        .onChange(of: passphrase) { _, _ in check() }
        .onAppear { if !privateKey.isEmpty { check() } }
    }

    @ViewBuilder
    private var securityKeyFields: some View {
        VStack(alignment: .leading, spacing: NK.space.sm) {
            Text("Type")
                .font(NK.Fonts.micro)
                .foregroundStyle(NK.Palette.secondaryText)
            NKSegments(selection: $tokenType, options: [SecurityKeyType.ed25519, .ecdsaP256].map { ($0, $0.title) })
                .accessibilityIdentifier("securityKeyType")
            Text(verbatim: tokenType.note)
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.secondaryText)
            HostToggleRow(
                symbol: "lock", title: "Require PIN",
                detail: requirePin ? "Asks for the key’s PIN every time it signs in." : nil,
                isOn: $requirePin, identifier: "securityKeyRequirePin")
            Text("The private key stays on the security key; the vault keeps a handle that only works with it. Plug in one key, then Generate, and touch it when asked.")
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.tertiaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var keyStatus: some View {
        if let facts {
            Text(verbatim: "\(KeyDescription.typeName(algorithm: facts.algorithm, publicOpenssh: facts.publicOpenssh))  \(facts.fingerprintSha256)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(NK.Palette.secondaryText)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if let note = format.conversionNote {
                NKNotice(text: note, symbol: "arrow.triangle.2.circlepath", color: NK.Palette.secondaryText)
                    .accessibilityIdentifier("keyConversionNote")
            }
        } else if checked && !privateKey.isEmpty {
            NKNotice(
                text: format == .unknown
                    ? "This is not a key NetKitty can read. " + PrivateKeyFormat.readableFormats
                    : "Can’t read this \(format.title) key. Check the passphrase.",
                color: NK.Palette.danger)
        } else {
            Text(verbatim: PrivateKeyFormat.readableFormats + " Keys not in OpenSSH format are stored converted, without their passphrase.")
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.tertiaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Reads the pasted key a moment after typing stops.
    private func check() {
        checking?.cancel()
        facts = nil
        checked = false
        let key = privateKey
        let phrase = passphrase.isEmpty ? nil : passphrase
        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        checking = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .userInitiated) {
                try? inspectSshKey(privateOpenssh: key, passphrase: phrase)
            }.value
            guard !Task.isCancelled else { return }
            facts = result
            checked = true
        }
    }

    private func read(_ url: URL) {
        Task { @MainActor in
            do {
                privateKey = try await ChosenFile.read(url, limit: ChosenFile.keyLimit)
                if label.isEmpty { label = url.lastPathComponent }
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func save() {
        let name = label.trimmingCharacters(in: .whitespaces)
        if importing {
            do {
                let id = try app.vault.importKey(
                    label: name, privateOpenssh: privateKey, passphrase: passphrase.isEmpty ? nil : passphrase)
                finish(id)
            } catch {
                self.error = error.displayMessage
            }
            return
        }
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                if onToken {
                    finish(try await app.vault.generateSecurityKey(label: name, type: tokenType, requirePin: requirePin))
                } else {
                    finish(try await app.vault.generateKey(label: name, type: type))
                }
            } catch {
                // A cancelled PIN prompt needs no message.
                self.error = error.isUserChoice ? nil : error.displayMessage
            }
        }
    }

    private func finish(_ id: String) {
        privateKey = ""
        passphrase = ""
        onDone(app.vault.sshKey(id))
    }

    private func close() {
        checking?.cancel()
        privateKey = ""
        passphrase = ""
        onDone(nil)
    }
}
