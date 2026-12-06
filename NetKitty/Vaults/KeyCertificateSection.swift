import SwiftUI

/// A key's OpenSSH certificate: its facts when one is attached, with Replace and Remove,
/// or a place to paste or choose one. Signing in tries the certificate first.
struct KeyCertificateSection: View {
    let keyId: String
    let readOnly: Bool
    @Environment(AppModel.self) private var app
    /// Open to paste or choose a certificate, over an attached one when replacing.
    @State private var editing = false
    @State private var text = ""
    @State private var error: String?

    /// Shows what a certificate says, for the render script; the panel otherwise starts closed.
    init(keyId: String, readOnly: Bool, editing: Bool = false, text: String = "") {
        self.keyId = keyId
        self.readOnly = readOnly
        _editing = State(initialValue: editing)
        _text = State(initialValue: text)
    }

    private var attached: String? { app.vault.sshKey(keyId)?.certificateOpenssh }

    private var preview: Result<SshCertificateFacts, Error>? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return Result { try inspectSshCertificate(certificateOpenssh: trimmed) }
    }

    var body: some View {
        InspectorSection(title: "Certificate") {
            if let attached, !editing {
                facts(of: attached)
                HStack(spacing: NK.space.sm) {
                    Button("Replace…") {
                        text = ""
                        error = nil
                        editing = true
                    }
                    .buttonStyle(NKNeutralWideButtonStyle())
                    .accessibilityIdentifier("replaceCertificate")
                    Button("Remove", role: .destructive) { set(nil) }
                        .buttonStyle(NKNeutralWideButtonStyle(destructive: true))
                        .accessibilityIdentifier("removeCertificate")
                }
                .disabled(readOnly)
            } else if editing || attached == nil {
                editor
            }
            FormError(message: error)
        }
    }

    @ViewBuilder
    private func facts(of certificate: String) -> some View {
        if let facts = try? inspectSshCertificate(certificateOpenssh: certificate) {
            let summary = CertificateSummary(facts)
            HStack(spacing: NK.space.xs) {
                Image(systemName: summary.state == .valid && facts.isUserCertificate ? "checkmark.seal.fill" : "seal")
                    .foregroundStyle(summary.state == .valid ? NK.Palette.accent : NK.Palette.warning)
                Text(verbatim: summary.typeName)
                    .font(NK.Fonts.bodyMedium)
                    .foregroundStyle(NK.Palette.text)
            }
            NKDetailRow(title: "Principals", value: summary.principals)
            NKDetailRow(title: "Valid", value: summary.validity())
            if !facts.keyId.isEmpty { NKDetailRow(title: "ID", value: facts.keyId) }
            VStack(alignment: .leading, spacing: 2) {
                Text("Signed by CA")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
                Text(verbatim: facts.caFingerprintSha256)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(NK.Palette.secondaryText)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let warning = summary.warning() {
                NKNotice(text: warning, color: summary.state == .expired ? NK.Palette.danger : NK.Palette.warning)
                    .accessibilityIdentifier("certificateWarning")
            }
        } else {
            NKNotice(text: "The attached certificate can’t be read. Replace or remove it.", color: NK.Palette.danger)
        }
    }

    @ViewBuilder
    private var editor: some View {
        Text("Attach the key’s OpenSSH certificate, the -cert.pub file, to sign in to servers that trust its CA.")
            .font(NK.Fonts.caption)
            .foregroundStyle(NK.Palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        PasteBox(
            prompt: "Paste the certificate, or drop its file here", text: $text, height: 90,
            identifier: "certificateText", onDrop: read)
            .disabled(readOnly)
        switch preview {
        case .success(let facts)?:
            let summary = CertificateSummary(facts)
            Text(verbatim: "\(summary.typeName) · \(summary.principals) · \(summary.validity())")
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if let warning = summary.warning() { NKNotice(text: warning) }
        case .failure?:
            NKNotice(text: "This is not an OpenSSH certificate.", color: NK.Palette.danger)
        case nil:
            EmptyView()
        }
        HStack(spacing: NK.space.sm) {
            Button("Choose File…") {
                Task { @MainActor in
                    if let url = await OpenPanel.chooseFile(
                        title: "Choose a Certificate", message: "Pick the key’s -cert.pub file.")
                    {
                        read(url)
                    }
                }
            }
            .buttonStyle(NKNeutralWideButtonStyle())
            .accessibilityIdentifier("chooseCertificate")
            if attached != nil {
                Button("Cancel") {
                    editing = false
                    text = ""
                    error = nil
                }
                .buttonStyle(NKNeutralWideButtonStyle())
            }
        }
        .disabled(readOnly)
        Button(attached == nil ? "Attach Certificate" : "Replace Certificate") {
            set(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        .buttonStyle(NKPrimaryButtonStyle(fullWidth: true))
        .disabled(readOnly || (try? preview?.get()) == nil)
        .accessibilityIdentifier("attachCertificate")
    }

    private func read(_ url: URL) {
        Task { @MainActor in
            do {
                text = try await ChosenFile.read(url, limit: ChosenFile.keyLimit)
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func set(_ certificate: String?) {
        do {
            try app.vault.setCertificate(keyId: keyId, certificateOpenssh: certificate)
            editing = false
            text = ""
            error = nil
        } catch {
            self.error = error.displayMessage
        }
    }
}
