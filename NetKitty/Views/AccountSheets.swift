import AppKit
import SwiftUI

/// Copies a secret so that clipboard managers know not to keep it.
func copySecret(_ text: String) {
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(text, forType: .string)
    pasteboard.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
}

struct SecretRow: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            HStack(alignment: .top) {
                Text(verbatim: value)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Copy") { copySecret(value) }
            }
        }
    }
}

/// The two things only the user can keep, shown once.
struct IssuedSecretsSheet: View {
    let issued: IssuedSecrets
    let onDone: () -> Void
    @State private var saved = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Save these now").font(.title2.weight(.semibold))
            IssuedSecretsBody(issued: issued, saved: $saved)
            if issued.verificationPending {
                Text("Check your email to confirm the address, then sign in on this Mac.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Done", action: onDone)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!saved)
                    .accessibilityIdentifier("secretsDone")
            }
        }
        .padding(24)
        .frame(width: 520)
        .interactiveDismissDisabled()
    }
}

struct IssuedSecretsBody: View {
    let issued: IssuedSecrets
    @Binding var saved: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(
                "NetKitty can’t show these again and can’t reset them. Your vault is end-to-end "
                    + "encrypted, so without them a forgotten password means the vault is gone."
            )
            .fixedSize(horizontal: false, vertical: true)
            if let code = issued.recoveryCode {
                SecretRow(title: "Recovery code", value: code)
            }
            if let key = issued.secretKey {
                SecretRow(title: "Secret key", value: key)
                Text("You’ll need the secret key to sign in on another device.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Toggle("I’ve saved these somewhere safe", isOn: $saved)
                .accessibilityIdentifier("secretsSaved")
        }
    }
}

struct ServerSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var form: ServerForm?

    var body: some View {
        VStack(spacing: 0) {
            if let form {
                ServerFields(form: form)
                SheetButtons(
                    confirm: "Use This Server", enabled: !form.trimmedUrl.isEmpty,
                    working: form.isChecking, onCancel: { dismiss() }
                ) {
                    Task {
                        if await form.apply(to: app) { dismiss() }
                    }
                }
            }
        }
        .sheetForm()
        .onAppear {
            form = ServerForm(
                url: app.status?.serverUrl ?? defaultServerUrl(),
                allowInsecure: app.environment.defaults.bool(
                    forKey: DefaultsKey.allowInsecureServer
                )
            )
        }
    }
}

struct ServerFields: View {
    @Bindable var form: ServerForm

    var body: some View {
        Form {
            Section {
                TextField("Server URL", text: $form.url, prompt: Text(verbatim: defaultServerUrl()))
                    .textContentType(.URL)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("serverUrl")
                Toggle("Allow plain HTTP on a trusted network", isOn: $form.allowInsecure)
            } footer: {
                Text(
                    "NetKitty works with any compatible server, including your own. The server "
                        + "only ever stores encrypted data."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            if let info = form.info {
                Section("Server") {
                    LabeledContent("Name") { Text(verbatim: info.name) }
                    LabeledContent("Registration") { Text(verbatim: info.registration) }
                }
            }
            if form.error != nil {
                FormError(message: form.error)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .frame(minHeight: 210)
    }
}

/// `CoreError.LocalVaultExists`, in words the user can decide on.
private struct LocalVaultDialog: ViewModifier {
    @Binding var isPresented: Bool
    let action: String
    let onConfirm: () -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "This Mac already has a vault", isPresented: $isPresented, titleVisibility: .visible
        ) {
            Button("Remove Vault and \(action)", role: .destructive, action: onConfirm)
            Button("Keep Vault", role: .cancel) {}
        } message: {
            Text(
                "It belongs to another account, or to no account, and vaults can’t be merged. "
                    + "To continue, NetKitty has to remove it from this Mac. Any changes that "
                    + "were not synced are lost for good. Anything already synced to its own "
                    + "account stays there."
            )
        }
    }
}

extension View {
    func localVaultDialog(
        isPresented: Binding<Bool>, action: String, onConfirm: @escaping () -> Void
    ) -> some View {
        modifier(LocalVaultDialog(isPresented: isPresented, action: action, onConfirm: onConfirm))
    }
}

struct SignInSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var password = ""
    @State private var secretKey = ""
    @State private var showSecretKey = false
    @State private var error: String?
    @State private var working = false
    @State private var vaultExists = false

    private var secretKeyProblem: Bool {
        showSecretKey && !secretKey.isEmpty && !isValidSecretKey(text: secretKey)
    }

    private var canSubmit: Bool {
        !email.isEmpty && !password.isEmpty && !secretKeyProblem
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Email", text: $email)
                        .textContentType(.username)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("email")
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .accessibilityIdentifier("password")
                    if showSecretKey {
                        SecureField("Secret key", text: $secretKey, prompt: Text(verbatim: "NK1-…"))
                            .accessibilityIdentifier("secretKey")
                    }
                } header: {
                    Text("Sign in to \(app.status?.serverUrl ?? "")")
                } footer: {
                    if !showSecretKey {
                        Button("I have a secret key") { showSecretKey = true }
                            .buttonStyle(.link)
                    } else if secretKeyProblem {
                        Text("That doesn’t look like a secret key.")
                            .foregroundStyle(.red)
                    }
                }
                if error != nil { FormError(message: error) }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(minHeight: 200)
            SheetButtons(
                confirm: "Sign In", enabled: canSubmit, working: working,
                onCancel: { dismiss() }, onConfirm: submit
            )
        }
        .sheetForm()
        .localVaultDialog(isPresented: $vaultExists, action: "Sign In") {
            Task {
                do {
                    try await app.removeVaultFromDevice()
                    await signIn()
                } catch {
                    self.error = error.displayMessage
                }
            }
        }
    }

    private func submit() {
        Task { await signIn() }
    }

    private func signIn() async {
        working = true
        defer { working = false }
        error = nil
        do {
            try await app.signIn(
                email: email, password: password,
                secretKey: showSecretKey && !secretKey.isEmpty ? secretKey : nil
            )
            password = ""
            secretKey = ""
            dismiss()
        } catch CoreError.SecretKeyRequired {
            showSecretKey = true
            error = "This account uses a secret key. Enter it to continue."
        } catch CoreError.LocalVaultExists {
            vaultExists = true
        } catch {
            self.error = error.displayMessage
        }
    }
}

struct SecurityModePicker: View {
    @Binding var security: AccountSecurity

    var body: some View {
        Picker("Security", selection: $security) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Password only")
                Text(
                    "Sign in anywhere with just your password. If the server’s data were ever "
                        + "stolen, your password’s strength is all that protects the vault."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .tag(AccountSecurity.password)
            VStack(alignment: .leading, spacing: 2) {
                Text("Password and secret key")
                Text(
                    "A random key is added to your password, so stolen data can’t be guessed at. "
                        + "You have to bring the key to every new device yourself."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .tag(AccountSecurity.passwordAndSecretKey)
        }
        .pickerStyle(.radioGroup)
        .labelsHidden()
        .accessibilityIdentifier("securityMode")
    }
}

struct RegisterSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var password = ""
    @State private var confirm = ""
    @State private var security: AccountSecurity = .password
    @State private var inviteCode = ""
    @State private var server: ServerInfo?
    @State private var error: String?
    @State private var working = false
    @State private var vaultExists = false

    private var passwordProblem: String? {
        if let problem = PasswordRules.problem(with: password) { return problem }
        if !confirm.isEmpty, confirm != password { return "The passwords do not match." }
        return nil
    }

    private var canSubmit: Bool {
        !email.isEmpty && !password.isEmpty && password == confirm && passwordProblem == nil
    }

    private var closed: Bool { server?.registration == "closed" }
    private var needsInvite: Bool { server?.registration == "invite" }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Email", text: $email)
                        .textContentType(.username)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("email")
                    SecureField("Password", text: $password)
                        .textContentType(.newPassword)
                        .accessibilityIdentifier("password")
                    SecureField("Confirm password", text: $confirm)
                        .textContentType(.newPassword)
                        .accessibilityIdentifier("confirmPassword")
                    if needsInvite {
                        TextField("Invite code", text: $inviteCode)
                    }
                } header: {
                    Text("Create an account on \(app.status?.serverUrl ?? "")")
                } footer: {
                    if let passwordProblem {
                        Text(verbatim: passwordProblem).foregroundStyle(.red)
                    }
                }
                Section("How your vault is protected") {
                    SecurityModePicker(security: $security)
                }
                if closed {
                    FormError(message: "This server is not accepting new accounts.")
                }
                if error != nil { FormError(message: error) }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(minHeight: 400)
            SheetButtons(
                confirm: "Create Account", enabled: canSubmit && !closed, working: working,
                onCancel: { dismiss() }, onConfirm: submit
            )
        }
        .sheetForm(width: 520)
        .task {
            if let url = app.status?.serverUrl {
                server = try? await validateServer(
                    url: url,
                    allowInsecure: app.environment.defaults.bool(
                        forKey: DefaultsKey.allowInsecureServer
                    )
                )
            }
        }
        .localVaultDialog(isPresented: $vaultExists, action: "Continue") {
            Task {
                do {
                    try await app.removeVaultFromDevice()
                    await register()
                } catch {
                    self.error = error.displayMessage
                }
            }
        }
    }

    private func submit() {
        Task { await register() }
    }

    private func register() async {
        working = true
        defer { working = false }
        error = nil
        do {
            try await app.register(
                email: email, password: password, security: security,
                inviteCode: inviteCode.isEmpty ? nil : inviteCode
            )
            password = ""
            confirm = ""
            dismiss()
        } catch CoreError.LocalVaultExists {
            vaultExists = true
        } catch {
            self.error = error.displayMessage
        }
    }
}

struct RecoverSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var flow: RecoveryFlow?

    var body: some View {
        Group {
            if let flow {
                RecoverSteps(flow: flow, dismiss: { dismiss() })
            }
        }
        .onAppear { flow = RecoveryFlow(app: app) }
    }
}

private struct RecoverSteps: View {
    @Bindable var flow: RecoveryFlow
    let dismiss: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            switch flow.step {
            case .code: code
            case .newPassword: newPassword
            case .saveCredentials: saveCredentials
            case .finished: finished
            }
        }
        .sheetForm(width: 520)
        .interactiveDismissDisabled(flow.step == .saveCredentials)
        .localVaultDialog(isPresented: $flow.needsVaultRemoval, action: "Recover") {
            Task { await flow.removeVaultAndBegin() }
        }
    }

    private var code: some View {
        Group {
            Form {
                Section {
                    TextField("Email", text: $flow.email)
                        .textContentType(.username)
                        .autocorrectionDisabled()
                    SecureField("Recovery code", text: $flow.recoveryCode)
                } header: {
                    Text("Recover your account")
                } footer: {
                    Text("This is the code you saved when you created the account.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if flow.error != nil { FormError(message: flow.error) }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(minHeight: 200)
            SheetButtons(
                confirm: "Continue", enabled: !flow.email.isEmpty && flow.codeIsValid,
                working: flow.isWorking, onCancel: dismiss
            ) {
                Task { await flow.begin() }
            }
        }
    }

    private var newPassword: some View {
        Group {
            Form {
                Section("Choose a new password") {
                    SecureField("New password", text: $flow.newPassword)
                        .textContentType(.newPassword)
                    SecureField("Confirm password", text: $flow.confirmPassword)
                        .textContentType(.newPassword)
                    if let problem = flow.passwordProblem {
                        Text(verbatim: problem).foregroundStyle(.red)
                    }
                }
                Section("How your vault is protected") {
                    SecurityModePicker(security: $flow.security)
                }
                if flow.error != nil { FormError(message: flow.error) }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(minHeight: 370)
            SheetButtons(
                confirm: "Continue", enabled: flow.canSetPassword, working: flow.isWorking,
                onCancel: dismiss
            ) {
                Task { await flow.prepare() }
            }
        }
    }

    private var saveCredentials: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Save these now").font(.title2.weight(.semibold))
            if let issued = flow.issued {
                IssuedSecretsBody(issued: issued, saved: $flow.savedConfirmed)
            }
            Text("Your old recovery code stops working once you finish.")
                .font(.callout)
                .foregroundStyle(.secondary)
            FormError(message: flow.error)
            HStack {
                if flow.isWorking { ProgressView().controlSize(.small) }
                Spacer()
                Button("Finish Recovery") {
                    Task { await flow.commit() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!flow.savedConfirmed || flow.isWorking)
            }
        }
        .padding(24)
    }

    private var finished: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 36))
                .foregroundStyle(.green)
            Text("Your account is recovered").font(.title2.weight(.semibold))
            Text("Every other device has been signed out.")
                .foregroundStyle(.secondary)
            Button("Done", action: dismiss)
                .keyboardShortcut(.defaultAction)
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}
