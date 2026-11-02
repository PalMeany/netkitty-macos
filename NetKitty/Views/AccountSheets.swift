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

/// The steps every credential flow shares: nothing commits until the user says they saved
/// what is on screen, and an unconfirmed commit never reads as a plain failure.
struct CommitSteps: View {
    let step: CommitStep
    let issued: IssuedSecrets?
    @Binding var saved: Bool
    let note: String?
    let confirm: String
    let working: Bool
    let error: String?
    let onCommit: () -> Void
    let onDiscard: () -> Void
    let onStopTrying: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch step {
            case .saveCredentials:
                Text("Save these now").font(.title2.weight(.semibold))
                if let issued {
                    IssuedSecretsBody(issued: issued, saved: $saved)
                }
                if let note {
                    Text(verbatim: note)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                FormError(message: error)
                HStack {
                    if working { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("Cancel", role: .cancel, action: onDiscard)
                        .keyboardShortcut(.cancelAction)
                        .disabled(working)
                    Button(confirm, action: onCommit)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!saved || working)
                        .accessibilityIdentifier("secretsDone")
                }
            case .retryCommit:
                Text("We couldn’t confirm that").font(.title2.weight(.semibold))
                Text(
                    "The server may not have made the change yet. Trying again is safe, and it "
                        + "sends exactly the same change. Keep what you saved."
                )
                .fixedSize(horizontal: false, vertical: true)
                retryButtons
            case .waitAndRetry(let retryAfter):
                Text("Try again shortly").font(.title2.weight(.semibold))
                Text(verbatim: RateLimit.message(retryAfter: retryAfter))
                    .fixedSize(horizontal: false, vertical: true)
                Text(
                    "Nothing went wrong. Trying again sends exactly the same change, so keep "
                        + "what you saved."
                )
                .fixedSize(horizontal: false, vertical: true)
                retryButtons
            case .checkBySigningIn:
                Text("Try signing in").font(.title2.weight(.semibold))
                Text(
                    "NetKitty couldn’t confirm whether the server made the change. Sign in with "
                        + "the new credentials you saved. If that’s refused, nothing changed, "
                        + "and your old credentials still work."
                )
                .fixedSize(horizontal: false, vertical: true)
                FormError(message: error)
                HStack {
                    Spacer()
                    Button("Sign In…") {
                        app.credentialFlow = .confirmChange(
                            needsSecretKey: issued?.secretKey != nil
                        )
                    }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("checkSignIn")
                }
            }
        }
        .padding(24)
    }

    private var retryButtons: some View {
        HStack {
            if working { ProgressView().controlSize(.small) }
            Button("Stop Trying", action: onStopTrying)
                .disabled(working)
                .help("Find out later by signing in with what you saved.")
            Spacer()
            Button("Try Again", action: onCommit)
                .keyboardShortcut(.defaultAction)
                .disabled(working)
                .accessibilityIdentifier("retryCommit")
        }
    }
}

/// Shows why a finished flow needs a word, or closes at once if it doesn't.
struct FinishedStep: View {
    let notice: String?
    let onDone: () -> Void

    var body: some View {
        if let notice {
            VStack(alignment: .leading, spacing: 16) {
                Text("Done").font(.title2.weight(.semibold))
                Text(verbatim: notice)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("OK", action: onDone)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(24)
        } else {
            Color.clear.frame(height: 1).onAppear(perform: onDone)
        }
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
    /// The title of the safe alternative, or nil where it can't help.
    let detachTitle: String?
    let detachNote: String
    let onDetach: () -> Void
    let onConfirm: () -> Void
    @Environment(AppModel.self) private var app

    /// Detaching needs the vault open.
    private var canDetach: Bool { detachTitle != nil && app.status?.unlocked == true }

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "This Mac already has a vault", isPresented: $isPresented, titleVisibility: .visible
        ) {
            if canDetach, let detachTitle {
                Button(detachTitle, action: onDetach)
            }
            Button("Remove Vault and \(action)", role: .destructive, action: onConfirm)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                verbatim: "It belongs to another account, or to no account, and vaults can’t be "
                    + "merged. Removing it loses any changes that were not synced, for good. "
                    + "Anything already synced to its own account stays there."
                    + (canDetach ? " " + detachNote : "")
            )
        }
    }
}

extension View {
    func localVaultDialog(
        isPresented: Binding<Bool>, action: String, detachTitle: String?, detachNote: String,
        onDetach: @escaping () -> Void, onConfirm: @escaping () -> Void
    ) -> some View {
        modifier(
            LocalVaultDialog(
                isPresented: isPresented, action: action, detachTitle: detachTitle,
                detachNote: detachNote, onDetach: onDetach, onConfirm: onConfirm
            ))
    }
}

struct SignInSheet: View {
    /// Finding out whether a change landed. A refusal then means it did not.
    var confirmingChange = false
    var startsWithSecretKey = false
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismissSheet
    @State private var email = ""
    @State private var password = ""
    @State private var secretKey = ""
    @State private var showSecretKey = false
    @State private var error: String?
    @State private var working = false
    @State private var vaultExists = false
    @State private var kdfChanged = false

    private func dismiss() {
        switch app.credentialFlow {
        case .signIn?, .confirmChange?: app.credentialFlow = nil
        default: break
        }
        dismissSheet()
    }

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
                    Text(
                        confirmingChange
                            ? "Sign in with what you saved"
                            : "Sign in to \(app.status?.serverUrl ?? "")"
                    )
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
        .onAppear {
            if startsWithSecretKey { showSecretKey = true }
        }
        .localVaultDialog(
            isPresented: $vaultExists, action: "Sign In",
            detachTitle: "Keep Items, Leave Old Account",
            detachNote: "Keeping the items won’t let you sign in here: signing in to an existing "
                + "account is still refused while a vault is on this Mac. You could then create "
                + "a new account with them.",
            onDetach: {
                Task {
                    do {
                        try await app.detachFromServer()
                        self.error = VaultDetached.message
                    } catch {
                        self.error = error.displayMessage
                    }
                }
            },
            onConfirm: {
                Task {
                    do {
                        try await app.removeVaultFromDevice()
                        await signIn()
                    } catch {
                        self.error = error.displayMessage
                    }
                }
            }
        )
        .alert("This account’s sign-in settings changed", isPresented: $kdfChanged) {
            Button("I Changed It") {
                Task {
                    do {
                        try app.acceptKdfChange()
                        await signIn()
                    } catch {
                        self.error = error.displayMessage
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "This is expected if you changed your password or recovered this account on "
                    + "another device. If you didn’t, it’s suspicious: a server could do this to "
                    + "make your password easier to guess, so don’t continue. Nothing has been "
                    + "sent yet."
            )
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
            error = "This account uses a secret key. Enter the one you saved to continue."
        } catch CoreError.LocalVaultExists {
            vaultExists = true
        } catch CoreError.KdfChanged {
            kdfChanged = true
        } catch CoreError.WrongCredentials where confirmingChange {
            error = "That was refused, so nothing changed. Your old credentials still work, "
                + "and you can start over with them."
        } catch {
            self.error = error.displayMessage
        }
    }
}

struct SecurityModePicker: View {
    @Binding var security: AccountSecurity?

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
            .tag(AccountSecurity?.some(.password))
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
            .tag(AccountSecurity?.some(.passwordAndSecretKey))
        }
        .pickerStyle(.radioGroup)
        .labelsHidden()
        .accessibilityIdentifier("securityMode")
    }
}

struct RegisterSteps: View {
    @Bindable var flow: RegisterFlow
    @Environment(AppModel.self) private var app
    @State private var server: ServerInfo?

    private func dismiss() {
        let flow = self.flow
        let leaving = flow.step
        // Dropping the flow drops its pending object, which undoes everything so far.
        app.credentialFlow = nil
        if leaving == .verifyEmail || leaving == .enterSecretKey {
            Task { await flow.leaveVerification() }
        }
    }

    private var closed: Bool { server?.registration == "closed" }
    private var needsInvite: Bool { server?.registration == "invite" }

    var body: some View {
        VStack(spacing: 0) {
            switch flow.step {
            case .details: details
            case .commit(let step):
                CommitSteps(
                    step: step, issued: flow.issued, saved: $flow.savedConfirmed,
                    note: flow.usesSecretKey ? RegisterFlow.secretKeyNote : nil,
                    confirm: "Finish", working: flow.isWorking, error: flow.error,
                    onCommit: { Task { await flow.commit() } }, onDiscard: dismiss,
                    onStopTrying: { flow.stopTrying() }
                )
            case .verifyEmail: verifyEmail
            case .enterSecretKey: enterSecretKey
            case .finished: FinishedStep(notice: flow.notice, onDone: dismiss)
            }
        }
        .sheetForm(width: 520)
        .interactiveDismissDisabled(flow.commitStep != nil)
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
        .localVaultDialog(
            isPresented: $flow.needsVaultRemoval, action: "Continue",
            detachTitle: "Keep Items and Create Account",
            detachNote: "You can keep every item instead, and register them under this new "
                + "address. They leave the old account behind.",
            onDetach: { Task { await flow.detachAndPrepare() } },
            onConfirm: { Task { await flow.removeVaultAndPrepare() } }
        )
    }

    private var details: some View {
        Group {
            Form {
                Section {
                    TextField("Email", text: $flow.email)
                        .textContentType(.username)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("email")
                    SecureField("Password", text: $flow.newPassword)
                        .textContentType(.newPassword)
                        .accessibilityIdentifier("password")
                    SecureField("Confirm password", text: $flow.confirmPassword)
                        .textContentType(.newPassword)
                        .accessibilityIdentifier("confirmPassword")
                    if needsInvite {
                        TextField("Invite code", text: $flow.inviteCode)
                    }
                } header: {
                    Text("Create an account on \(app.status?.serverUrl ?? "")")
                } footer: {
                    if let problem = AccountEmail.problem(with: flow.email) ?? flow.passwordProblem {
                        Text(verbatim: problem).foregroundStyle(.red)
                    }
                }
                Section("How your vault is protected") {
                    SecurityModePicker(security: $flow.security)
                }
                if closed {
                    FormError(message: "This server is not accepting new accounts.")
                }
                if flow.error != nil { FormError(message: flow.error) }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(minHeight: 400)
            SheetButtons(
                confirm: "Create Account", enabled: flow.canSubmit && !closed,
                working: flow.isWorking, onCancel: { dismiss() }
            ) {
                Task { await flow.prepare() }
            }
        }
    }

    private var verifyEmail: some View {
        Group {
            Form {
                Section {
                    TextField("Token", text: $flow.verificationToken)
                        .autocorrectionDisabled()
                } header: {
                    Text("Confirm your email")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(
                            "Enter the token from the email this server sent you. If you opened "
                                + "the link in it instead, close this and sign in."
                        )
                        if flow.usesSecretKey {
                            Text(verbatim: RegisterFlow.verificationSecretKeyNote)
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Section {
                    HStack {
                        Button("Resend Email") { Task { await flow.resendVerification() } }
                            .disabled(flow.isWorking)
                            .accessibilityIdentifier("resendVerification")
                        Button("Use a Different Address") {
                            Task { await flow.useDifferentAddress() }
                        }
                        .disabled(flow.isWorking)
                        .help("Your items stay on this Mac, and the old address is left behind.")
                    }
                    if let notice = flow.resendNotice {
                        Text(verbatim: notice)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                if flow.error != nil { FormError(message: flow.error) }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(minHeight: 270)
            SheetButtons(
                confirm: "Confirm", enabled: !flow.verificationToken.isEmpty,
                working: flow.isWorking, onCancel: { dismiss() }
            ) {
                Task { await flow.verify() }
            }
        }
    }

    private var enterSecretKey: some View {
        Group {
            Form {
                Section {
                    SecureField(
                        "Secret key", text: $flow.secretKey, prompt: Text(verbatim: "NK1-…")
                    )
                    .accessibilityIdentifier("secretKey")
                } header: {
                    Text("Your email is confirmed")
                } footer: {
                    Text(
                        "Type the secret key you saved when you created the account. This is "
                            + "your first sign-in, so this Mac doesn’t have it yet. It keeps the "
                            + "key from here on."
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                if flow.error != nil { FormError(message: flow.error) }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(minHeight: 200)
            SheetButtons(
                confirm: "Sign In", enabled: flow.canFinishWithSecretKey,
                working: flow.isWorking, onCancel: { dismiss() }
            ) {
                Task { await flow.finishWithSecretKey() }
            }
        }
    }
}

struct RecoverSteps: View {
    @Bindable var flow: RecoveryFlow
    @Environment(AppModel.self) private var app

    private func dismiss() {
        app.credentialFlow = nil
    }

    var body: some View {
        VStack(spacing: 0) {
            switch flow.step {
            case .code: code
            case .newPassword: newPassword
            case .commit(let step):
                CommitSteps(
                    step: step, issued: flow.issued, saved: $flow.savedConfirmed,
                    note: "Your old recovery code stops working once you finish.",
                    confirm: "Finish Recovery", working: flow.isWorking, error: flow.error,
                    onCommit: { Task { await flow.commit() } }, onDiscard: dismiss,
                    onStopTrying: { flow.stopTrying() }
                )
            case .finished: finished
            }
        }
        .sheetForm(width: 520)
        .interactiveDismissDisabled(flow.commitStep != nil)
        .localVaultDialog(
            isPresented: $flow.needsVaultRemoval, action: "Recover",
            detachTitle: "Keep Items, Leave Old Account",
            detachNote: "Keeping the items won’t let you recover here: recovery is still refused "
                + "while a vault is on this Mac. You could then create a new account with them.",
            onDetach: { Task { await flow.detach() } },
            onConfirm: { Task { await flow.removeVaultAndBegin() } }
        )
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
                working: flow.isWorking, onCancel: { dismiss() }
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
                confirm: "Continue", enabled: flow.canChoosePassword, working: flow.isWorking,
                onCancel: { dismiss() }
            ) {
                Task { await flow.prepare() }
            }
        }
    }

    private var finished: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 36))
                .foregroundStyle(.green)
            Text("Your account is recovered").font(.title2.weight(.semibold))
            Text("Every other device has been signed out.")
                .foregroundStyle(.secondary)
            if let notice = flow.notice {
                Text(verbatim: notice)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}
