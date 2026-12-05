import LocalAuthentication
import SwiftUI

enum SettingsPage: String, CaseIterable, Identifiable {
    case account, security, terminal, shortcuts

    var id: String { rawValue }

    var title: String {
        switch self {
        case .account: "Account"
        case .security: "Security"
        case .terminal: "Terminal"
        case .shortcuts: "Shortcuts"
        }
    }

    var symbol: String {
        switch self {
        case .account: "person.crop.circle"
        case .security: "lock"
        case .terminal: "terminal"
        case .shortcuts: "command"
        }
    }
}

/// Settings as Termius lays them out: pages on the left, the theme at their foot, and
/// cards of rows on the right.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var page: SettingsPage = .terminal

    var body: some View {
        @Bindable var appearance = app.appearance
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(SettingsPage.allCases) { item in
                    Button {
                        page = item
                    } label: {
                        Label(item.title, systemImage: item.symbol)
                            .font(NK.Fonts.body)
                            .foregroundStyle(NK.Palette.text)
                            .padding(.horizontal, NK.space.md)
                            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: NK.radius.md)
                                    .fill(page == item ? NK.Palette.selected : .clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(page == item ? .isSelected : [])
                }
                Divider().overlay(NK.Palette.subtleBorder).padding(.vertical, NK.space.sm)
                HStack {
                    Text("Theme").font(NK.Fonts.body).foregroundStyle(NK.Palette.text)
                    Spacer()
                    Picker("Theme", selection: $appearance.mode) {
                        ForEach(AppearanceSetting.Mode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                .padding(.horizontal, NK.space.md)
                Spacer()
            }
            .padding(NK.space.md)
            .frame(width: 210)
            .frame(maxHeight: .infinity)
            .background(NK.Palette.sidebar)
            Divider().overlay(NK.Palette.subtleBorder)
            Group {
                switch page {
                case .account: AccountSettings()
                case .security: SettingsCards { SecuritySettings() }
                case .terminal: SettingsCards { TerminalSettingsView() }
                case .shortcuts: SettingsCards { ShortcutsSettings() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(NK.Palette.app)
        }
        .frame(width: 820, height: 580)
    }
}

/// The scrolling column of cards on a settings page.
private struct SettingsCards<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        NKScrollView {
            VStack(spacing: NK.space.lg) { content }
                .frame(maxWidth: 560)
                .padding(NK.space.xxl)
                .frame(maxWidth: .infinity)
        }
    }
}

/// A card of settings rows with a title.
struct SettingsCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: NK.space.md) {
            Text(verbatim: title).font(NK.Fonts.title).foregroundStyle(NK.Palette.text)
            content
        }
        .padding(NK.space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: NK.radius.xl).fill(NK.Palette.surface))
    }
}

/// One row: a label at the left, its control at the right.
struct SettingsRow<Control: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: NK.space.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(NK.Fonts.bodyMedium).foregroundStyle(NK.Palette.text)
                if let detail {
                    Text(verbatim: detail).font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: NK.space.md)
            control
        }
        .frame(minHeight: 30)
    }
}

private struct SecuritySettings: View {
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
        SettingsCard(title: "Lock") {
            SettingsRow(title: "Lock after") {
                Picker("Lock after", selection: $autoLock.minutes) {
                    ForEach(AutoLock.choices, id: \.minutes) { choice in
                        Text(verbatim: choice.title).tag(choice.minutes)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            SettingsRow(title: "Lock when the Mac sleeps or the screen locks") {
                Toggle("", isOn: $autoLock.lockOnSleep).toggleStyle(.switch).labelsHidden().tint(NK.Palette.accentFill)
            }
        }
        SettingsCard(title: "Keys") {
            SettingsRow(title: "Where keys are kept", detail: keychainLine) { EmptyView() }
        }
    }
}

private struct TerminalSettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        @Bindable var settings = app.terminalSettings
        SettingsCard(title: "Terminal settings") {
            SettingsRow(title: "Use Option as Meta key", detail: "Option-letter sends Esc-letter, as Emacs and readline expect.") {
                Toggle("", isOn: $settings.optionAsMeta).toggleStyle(.switch).labelsHidden().tint(NK.Palette.accentFill)
            }
            SettingsRow(title: "Scrollback") {
                Picker("Scrollback", selection: $settings.scrollback) {
                    Text("1,000 lines").tag(1_000)
                    Text("10,000 lines").tag(10_000)
                    Text("50,000 lines").tag(50_000)
                }
                .labelsHidden()
                .fixedSize()
            }
            SettingsRow(title: "Terminal emulation type") {
                Text("xterm-256color").font(NK.Fonts.body).foregroundStyle(NK.Palette.secondaryText)
            }
        }
        SettingsCard(title: "Font") {
            Picker("Family", selection: $settings.fontName) {
                Text("System Monospaced").tag("")
                ForEach(TerminalSettings.monospacedFamilies, id: \.self) { family in
                    Text(verbatim: family).tag(family)
                }
            }
            .labelsHidden()
            SettingsRow(title: "Text Size") {
                HStack(spacing: 6) {
                    Button { settings.decreaseFont() } label: { Image(systemName: "minus") }
                        .buttonStyle(NKChipButtonStyle())
                    Text(verbatim: "\(Int(settings.fontSize))")
                        .font(NK.Fonts.body.monospacedDigit())
                        .frame(width: 40, height: 28)
                        .background(RoundedRectangle(cornerRadius: NK.radius.md).strokeBorder(NK.Palette.border))
                    Button { settings.increaseFont() } label: { Image(systemName: "plus") }
                        .buttonStyle(NKChipButtonStyle())
                }
            }
        }
        SettingsCard(title: "Theme") {
            Picker("Theme", selection: $settings.themeId) {
                Text("Match System").tag(TerminalTheme.systemId)
                ForEach(TerminalTheme.catalog) { theme in
                    Text(verbatim: theme.name).tag(theme.id)
                }
            }
            .labelsHidden()
            HStack(spacing: NK.space.sm) {
                ThemeSwatch(theme: settings.theme(darkAppearance: scheme == .dark))
                Text("The tab bar and side panel take this theme’s colors in a terminal tab. Change it live from a terminal’s side panel (⌘.).")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
            }
        }
    }
}

/// The keys that matter, in one place, as Termius lists them.
private struct ShortcutsSettings: View {
    private let groups: [(String, [(String, String)])] = [
        ("Tabs", [
            ("New tab", "⌘T"), ("Command palette", "⌘K"), ("Jump to", "⌘J"), ("Close tab or pane", "⌘W"),
            ("Duplicate tab", "⇧⌘D"), ("Next / previous tab", "⇧⌘] / ⇧⌘["), ("Go to tab 1–9", "⌘1 … ⌘9"),
            ("Show Vaults", "⌘0"),
        ]),
        ("Terminal", [
            ("Local terminal", "⌘L"), ("Side panel", "⌘."), ("Find", "⌘F"), ("Split right", "⌘D"),
            ("Split down", "⌥⌘D"), ("Next pane", "⌘]"), ("Broadcast input", "⌘B"), ("Reconnect", "⌘R"),
            ("Bigger / smaller text", "⌘+ / ⌘−"),
        ]),
        ("Vaults", [
            ("New host", "⌘N"), ("New group", "⇧⌘N"), ("Open files", "⇧⌘O"), ("Lock NetKitty", "⌃⌘L"),
        ]),
    ]

    var body: some View {
        ForEach(groups, id: \.0) { group in
            SettingsCard(title: group.0) {
                ForEach(group.1, id: \.0) { item in
                    SettingsRow(title: item.0) { NKKeycap(text: item.1) }
                }
            }
        }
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
        app.present(flow)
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
