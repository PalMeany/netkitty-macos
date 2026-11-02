import SwiftUI

struct WelcomeView: View {
    private enum Flow: Identifiable {
        case signIn, register, recover, server
        var id: Self { self }
    }

    @Environment(AppModel.self) private var app
    @State private var flow: Flow?
    @State private var error: String?
    @State private var working = false

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 10) {
                Image(systemName: "terminal.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.tint)
                Text("Welcome to NetKitty")
                    .font(.largeTitle.weight(.semibold))
                Text("SSH, SFTP and port forwarding, with an encrypted vault you control.")
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 10) {
                Button {
                    Task { await createVault() }
                } label: {
                    Text("Create a Vault on This Mac")
                        .frame(width: 260)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(working)
                .accessibilityIdentifier("createLocalVault")

                Text("No account needed. You can add one later without losing anything.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 16) {
                Button("Sign In…") { flow = .signIn }
                    .accessibilityIdentifier("signIn")
                Button("Create Account…") { flow = .register }
                    .accessibilityIdentifier("createAccount")
                Button("Recover Account…") { flow = .recover }
            }
            .buttonStyle(.link)

            FormError(message: error)

            HStack(spacing: 6) {
                Text("Sync server:")
                Text(verbatim: app.status?.serverUrl ?? "")
                    .textSelection(.enabled)
                Button("Change…") { flow = .server }
                    .buttonStyle(.link)
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(item: $flow) { flow in
            switch flow {
            case .signIn: SignInSheet()
            case .register: RegisterSheet()
            case .recover: RecoverSheet()
            case .server: ServerSheet()
            }
        }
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
    @State private var showSignIn = false
    @State private var confirmRemove = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.fill")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("NetKitty is locked")
                .font(.title.weight(.semibold))

            if app.keyIsMissing {
                Text(verbatim: app.unlockError ?? "")
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                HStack {
                    Button("Sign In…") { showSignIn = true }
                    Button("Remove Vault…", role: .destructive) { confirmRemove = true }
                }
            } else {
                Button {
                    Task { await app.unlock() }
                } label: {
                    Label("Unlock", systemImage: "touchid")
                        .frame(width: 160)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(app.unlockInProgress)
                .accessibilityIdentifier("unlock")
                FormError(message: app.unlockError)
            }
            FormError(message: error)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: $showSignIn) { SignInSheet() }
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

/// Covers a session window while the app is locked.
struct LockedCover: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.fill")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)
            Text("NetKitty is locked")
                .font(.title2.weight(.semibold))
            Text("This session is still connected.")
                .foregroundStyle(.secondary)
            Button("Unlock") { Task { await app.unlock() } }
                .buttonStyle(.borderedProminent)
                .disabled(app.unlockInProgress)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
