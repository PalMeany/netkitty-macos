import SwiftUI

struct WelcomeView: View {
    @Environment(AppModel.self) private var app
    @State private var editingServer = false
    @State private var error: String?
    @State private var working = false

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 10) {
                SymbolBadge(symbol: "terminal.fill", color: NK.Palette.accentFill, size: 64)
                Text("Welcome to NetKitty")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(NK.Palette.text)
                Text("SSH, SFTP and port forwarding, with an encrypted vault you control.")
                    .font(NK.Fonts.body)
                    .foregroundStyle(NK.Palette.secondaryText)
            }

            VStack(spacing: 10) {
                Button {
                    Task { await createVault() }
                } label: {
                    Text("Create a Vault on This Mac")
                        .frame(width: 260)
                }
                .buttonStyle(NKPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(working)
                .accessibilityIdentifier("createLocalVault")

                Text("No account needed. You can add one later without losing anything.")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
            }

            HStack(spacing: 16) {
                Button("Sign In…") { app.credentialFlow = .signIn }
                    .accessibilityIdentifier("signIn")
                Button("Create Account…") { app.credentialFlow = .register(RegisterFlow(app: app)) }
                    .accessibilityIdentifier("createAccount")
                Button("Recover Account…") { app.credentialFlow = .recover(RecoveryFlow(app: app)) }
            }
            .buttonStyle(NKToolbarButtonStyle(prominent: true))

            FormError(message: error)

            HStack(spacing: 6) {
                Text("Sync server:")
                Text(verbatim: app.status?.serverUrl ?? "")
                    .textSelection(.enabled)
                Button("Change…") { editingServer = true }
                    .buttonStyle(.plain)
                    .foregroundStyle(NK.Palette.accent)
            }
            .font(NK.Fonts.caption)
            .foregroundStyle(NK.Palette.secondaryText)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NK.Palette.app)
        .sheet(isPresented: $editingServer) { ServerSheet() }
    }

    private func createVault() async {
        working = true
        defer { working = false }
        do {
            try await app.createLocalVault()
        } catch {
            self.error = error.displayMessage
        }
    }
}

struct UnlockView: View {
    @Environment(AppModel.self) private var app
    @State private var signingIn = false
    @State private var confirmRemove = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 18) {
            SymbolBadge(symbol: "lock.fill", size: 64)
            Text("NetKitty is locked")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(NK.Palette.text)

            if app.keyIsMissing {
                Text(verbatim: app.unlockError ?? "")
                    .font(NK.Fonts.body)
                    .foregroundStyle(NK.Palette.text)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                HStack {
                    Button("Sign In…") { signingIn = true }
                        .buttonStyle(NKPrimaryButtonStyle())
                    Button("Remove Vault…", role: .destructive) { confirmRemove = true }
                        .buttonStyle(NKChipButtonStyle(tint: NK.Palette.danger))
                }
            } else {
                Button {
                    Task { await app.unlock() }
                } label: {
                    Label("Unlock", systemImage: "touchid")
                        .frame(width: 160)
                }
                .buttonStyle(NKPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(app.unlockInProgress)
                .accessibilityIdentifier("unlock")
                FormError(message: app.unlockError)
            }
            FormError(message: error)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NK.Palette.app)
        .sheet(isPresented: $signingIn) { SignInSheet() }
        .confirmationDialog(
            "Remove the vault from this Mac?", isPresented: $confirmRemove
        ) {
            Button("Remove Vault", role: .destructive) {
                Task {
                    do {
                        try await app.removeVaultFromDevice()
                    } catch {
                        self.error = error.displayMessage
                    }
                }
            }
        } message: {
            Text("Anything that was not synced is lost for good.")
        }
    }
}
