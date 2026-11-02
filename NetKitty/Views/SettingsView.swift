import LocalAuthentication
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
            AccountSettings()
                .tabItem { Label("Account", systemImage: "person.crop.circle") }
            TerminalSettingsView()
                .tabItem { Label("Terminal", systemImage: "terminal") }
        }
        .frame(width: 560)
    }
}

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var app

    private var keychainLine: String {
        guard app.environment.usesKeychain else { return "In memory, for this test run only." }
        switch app.keychainMode {
        case .dataProtection:
            let context = LAContext()
            var error: NSError?
            let biometrics = context.canEvaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics, error: &error
            )
            return biometrics
                ? "In the Keychain, protected by Touch ID."
                : "In the Keychain, protected by your login password."
        case .loginKeychain:
            return "In the login keychain, without Touch ID. This is a development build."
        case nil:
            return "This build can’t reach the Keychain, because it has no team signature."
        }
    }

    var body: some View {
        @Bindable var autoLock = app.autoLock
        Form {
            Section("Security") {
                Picker("Lock after", selection: $autoLock.minutes) {
                    ForEach(AutoLock.choices, id: \.minutes) { choice in
                        Text(verbatim: choice.title).tag(choice.minutes)
                    }
                }
                Toggle("Lock when the Mac sleeps or the screen locks", isOn: $autoLock.lockOnSleep)
                LabeledContent("Keys are kept") {
                    Text(verbatim: keychainLine)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 220)
    }
}

private struct TerminalSettingsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var settings = app.terminalSettings
        Form {
            Section("Font") {
                Picker("Family", selection: $settings.fontName) {
                    Text("System Monospaced").tag("")
                    ForEach(TerminalSettings.monospacedFamilies, id: \.self) { family in
                        Text(verbatim: family).tag(family)
                    }
                }
                Stepper(
                    "Size: \(Int(settings.fontSize))", value: $settings.fontSize,
                    in: TerminalSettings.fontSizes
                )
            }
            Section("Appearance") {
                Picker("Theme", selection: $settings.themeId) {
                    Text("Match System").tag(TerminalTheme.systemId)
                    ForEach(TerminalTheme.named) { theme in
                        Text(verbatim: theme.name).tag(theme.id)
                    }
                }
            }
            Section("Behavior") {
                Toggle("Use Option as Meta key", isOn: $settings.optionAsMeta)
                Picker("Scrollback", selection: $settings.scrollback) {
                    Text("1,000 lines").tag(1_000)
                    Text("10,000 lines").tag(10_000)
                    Text("50,000 lines").tag(50_000)
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 400)
    }
}

private struct AccountSettings: View {
    @Environment(AppModel.self) private var app
    @State private var deletingAccount = false
    @Environment(\.openWindow) private var openWindow
    @State private var account: AccountRecord?
    @State private var devices: [DeviceRecord] = []
    @State private var revoking: DeviceRecord?
    @State private var confirmSignOut = false
    @State private var confirmRemove = false
    @State private var confirmDetach = false
    @State private var confirmClearKey = false
    @State private var error: String?
    @State private var form: ServerForm?

    private var signedIn: Bool { app.status?.signedIn == true }

    var body: some View {
        Form {
            if signedIn, app.isLocked {
                Section("Account") {
                    Text("Unlock NetKitty to manage your account.")
                        .foregroundStyle(.secondary)
                }
            } else if signedIn {
                accountSection
                devicesSection
                Section {
                    Button("Change Password…") {
                        present(.changePassword(ChangePasswordFlow(app: app)))
                    }
                    Button("Sign Out…") { confirmSignOut = true }
                    Button("Leave Account, Keep Vault…") { confirmDetach = true }
                    Button("Delete Account…", role: .destructive) { deletingAccount = true }
                }
                Section {
                    Button("Forget Secret Key on This Mac…") { confirmClearKey = true }
                } footer: {
                    Text(
                        "Only for an account that stopped using a secret key on another device. "
                            + "A key held here is always used when signing in."
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
            } else {
                Section("Account") {
                    Text("Sign in to sync this vault across your devices. It stays encrypted.")
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Sign In…") { present(.signIn) }
                        Button("Create Account…") { present(.register(RegisterFlow(app: app))) }
                        Button("Recover…") { present(.recover(RecoveryFlow(app: app))) }
                    }
                    .disabled(app.isLocked)
                }
                serverSection
            }
            if app.status?.hasVault == true {
                Section {
                    Button("Remove Vault from This Mac…", role: .destructive) {
                        confirmRemove = true
                    }
                }
            }
            if error != nil { FormError(message: error) }
        }
        .formStyle(.grouped)
        .frame(height: 460)
        .task(id: "\(signedIn) \(app.isLocked)") { await load() }
        .onAppear {
            form = ServerForm(
                url: app.status?.serverUrl ?? defaultServerUrl(),
                allowInsecure: app.environment.defaults.bool(
                    forKey: DefaultsKey.allowInsecureServer
                )
            )
        }
        .sheet(isPresented: $deletingAccount) { DeleteAccountSheet() }
        .confirmationDialog(
            "Sign out of NetKitty?", isPresented: $confirmSignOut, titleVisibility: .visible
        ) {
            Button("Sign Out") {
                run { try await app.signOut() }
            }
        } message: {
            Text("The vault stays on this Mac and keeps working offline. Sync stops.")
        }
        .confirmationDialog(
            "Keep the vault and leave this account?", isPresented: $confirmDetach,
            titleVisibility: .visible
        ) {
            Button("Keep Vault and Leave Account") {
                run { try await app.detachFromServer() }
            }
        } message: {
            Text(verbatim: LeaveAccount.explanation)
        }
        .confirmationDialog(
            "Forget the secret key on this Mac?", isPresented: $confirmClearKey,
            titleVisibility: .visible
        ) {
            Button("Forget Secret Key", role: .destructive) {
                run { try app.clearSecretKey() }
            }
        } message: {
            Text(
                "Do this only if your account no longer uses a secret key. If it still does, "
                    + "you’ll need the key you saved to sign in again on this Mac."
            )
        }
        .confirmationDialog(
            "Remove the vault from this Mac?", isPresented: $confirmRemove,
            titleVisibility: .visible
        ) {
            Button("Remove Vault", role: .destructive) {
                run { try await app.removeVaultFromDevice() }
            }
        } message: {
            Text("Changes that were not synced are lost for good.")
        }
        .alert(
            "Sign out this device?",
            isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }),
            presenting: revoking
        ) { device in
            Button("Sign Out Device", role: .destructive) {
                run {
                    try await app.core?.revokeDevice(deviceId: device.id)
                    await load()
                }
            }
        } message: { device in
            Text(verbatim: "\(device.name) will have to sign in again.")
        }
    }

    /// Credential flows run over the main window, which holds their pending state.
    private func present(_ flow: CredentialFlow) {
        openWindow(id: "main")
        app.credentialFlow = flow
    }

    private var accountSection: some View {
        Section("Account") {
            LabeledContent("Email") { Text(verbatim: app.status?.email ?? "") }
            LabeledContent("Server") { Text(verbatim: app.status?.serverUrl ?? "") }
            if let account {
                LabeledContent("Stored") {
                    Text(
                        verbatim: ByteCountFormatter.string(
                            fromByteCount: Int64(clamping: account.usageBytes), countStyle: .file
                        ))
                }
                if !account.emailVerified {
                    Text("This email address has not been confirmed.")
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private var devicesSection: some View {
        Section("Devices") {
            ForEach(devices, id: \.id) { device in
                HStack {
                    VStack(alignment: .leading) {
                        Text(verbatim: device.name)
                        Text(verbatim: device.current ? "This Mac" : "\(device.platform)")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !device.current {
                        Button("Sign Out…") { revoking = device }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var serverSection: some View {
        if let form {
            Section("Sync server") {
                ServerRow(form: form)
            }
        }
    }

    private func load() async {
        guard signedIn, !app.isLocked, let core = app.core else {
            account = nil
            devices = []
            return
        }
        do {
            account = try await core.account()
            devices = try await core.devices()
            error = nil
        } catch {
            self.error = error.displayMessage
        }
    }

    private func run(_ action: @escaping () async throws -> Void) {
        Task {
            do {
                try await action()
                error = nil
            } catch {
                self.error = error.displayMessage
            }
        }
    }
}

private struct ServerRow: View {
    @Bindable var form: ServerForm
    @Environment(AppModel.self) private var app
    @State private var saved = false

    var body: some View {
        TextField("URL", text: $form.url)
            .autocorrectionDisabled()
        Toggle("Allow plain HTTP on a trusted network", isOn: $form.allowInsecure)
        HStack {
            Button("Check and Use") {
                Task { saved = await form.apply(to: app) }
            }
            .disabled(form.trimmedUrl.isEmpty || form.isChecking)
            Button("Reset to Default") {
                form.url = defaultServerUrl()
                form.allowInsecure = false
            }
            if form.isChecking {
                ProgressView().controlSize(.small)
            } else if saved, let info = form.info {
                Text(verbatim: "Using \(info.name)").foregroundStyle(.secondary)
            }
        }
        if form.error != nil { FormError(message: form.error) }
    }
}

struct ChangePasswordSteps: View {
    @Bindable var flow: ChangePasswordFlow
    @Environment(AppModel.self) private var app

    private func dismiss() {
        app.credentialFlow = nil
    }

    var body: some View {
        VStack(spacing: 0) {
            switch flow.step {
            case .details: details
            case .commit(let step):
                CommitSteps(
                    step: step, issued: flow.issued, saved: $flow.savedConfirmed,
                    note: "Bring this key to every new device.", confirm: "Finish",
                    working: flow.isWorking, error: flow.error,
                    onCommit: { Task { await flow.commit() } }, onDiscard: dismiss,
                    onStopTrying: { flow.stopTrying() }
                )
            case .finished: FinishedStep(notice: flow.notice, onDone: dismiss)
            }
        }
        .sheetForm()
        .interactiveDismissDisabled(flow.commitStep != nil)
    }

    private var details: some View {
        Group {
            Form {
                Section {
                    SecureField("Current password", text: $flow.currentPassword)
                        .textContentType(.password)
                    SecureField("New password", text: $flow.newPassword)
                        .textContentType(.newPassword)
                    SecureField("Confirm password", text: $flow.confirmPassword)
                        .textContentType(.newPassword)
                    if let problem = flow.passwordProblem {
                        Text(verbatim: problem).foregroundStyle(.red)
                    }
                }
                Section {
                    SecurityModePicker(security: $flow.security)
                } header: {
                    Text("How your vault is protected")
                } footer: {
                    Text(
                        flow.security == nil
                            ? "NetKitty doesn’t know which one this account uses, so choose. "
                                + "If you use a secret key today, Password only stops using it."
                            : "This starts on what your account uses now. Password only stops "
                                + "using a secret key."
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
                if flow.error != nil { FormError(message: flow.error) }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(minHeight: 360)
            SheetButtons(
                confirm: "Change Password", enabled: flow.canSubmit, working: flow.isWorking,
                onCancel: { dismiss() }
            ) {
                Task { await flow.prepare() }
            }
        }
    }
}

private struct DeleteAccountSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var error: String?
    @State private var working = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                } header: {
                    Text("Delete your account")
                } footer: {
                    Text(
                        "This deletes the account and everything stored on the server, and can’t "
                            + "be undone. The vault stays on this Mac."
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
                if error != nil { FormError(message: error) }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(minHeight: 160)
            SheetButtons(
                confirm: "Delete Account", enabled: !password.isEmpty, working: working,
                destructive: true, onCancel: { dismiss() }, onConfirm: submit
            )
        }
        .sheetForm(width: 440)
    }

    private func submit() {
        Task {
            working = true
            defer { working = false }
            do {
                try await app.deleteAccount(password: password)
                password = ""
                dismiss()
            } catch {
                self.error = error.displayMessage
            }
        }
    }
}
