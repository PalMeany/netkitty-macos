import LocalAuthentication
import SwiftUI

enum SettingsPage: String, CaseIterable, Identifiable {
    case account, teams, security, terminal, ai, shortcuts

    var id: String { rawValue }

    var title: String {
        switch self {
        case .account: "Account"
        case .teams: "Teams"
        case .security: "Security"
        case .terminal: "Terminal"
        case .ai: "AI"
        case .shortcuts: "Shortcuts"
        }
    }

    var symbol: String {
        switch self {
        case .account: "person.crop.circle"
        case .teams: "person.2"
        case .security: "lock"
        case .terminal: "terminal"
        case .ai: "sparkles"
        case .shortcuts: "command"
        }
    }
}

/// Settings as Termius lays them out: pages on the left, the theme at their foot, and
/// cards of rows on the right.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var page: SettingsPage

    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "dev"
        let build = info?["CFBundleVersion"] as? String
        return build.map { "\(short) (\($0))" } ?? short
    }

    init(page: SettingsPage = .terminal) {
        _page = State(initialValue: page)
    }

    var body: some View {
        @Bindable var appearance = app.appearance
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(SettingsPage.allCases) { item in
                    SettingsNavItem(page: item, isSelected: page == item) { page = item }
                }
                Divider().overlay(NK.Palette.subtleBorder).padding(.vertical, NK.space.sm)
                HStack {
                    Text("Theme").font(NK.Fonts.body).foregroundStyle(NK.Palette.text)
                    Spacer()
                    NKInlineMenu(
                        selection: $appearance.mode,
                        options: AppearanceSetting.Mode.allCases.map { ($0, $0.title) })
                }
                .padding(.horizontal, NK.space.md)
                Spacer()
                Text(verbatim: "NetKitty \(Self.version)")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.tertiaryText)
                    .padding(.horizontal, NK.space.md)
                    .accessibilityIdentifier("appVersion")
            }
            .padding(NK.space.md)
            // Clear of the window buttons: the page runs up under the title bar.
            .padding(.top, 28)
            .frame(width: 210)
            .frame(maxHeight: .infinity)
            .background(NK.Palette.sidebar)
            Divider().overlay(NK.Palette.subtleBorder)
            Group {
                switch page {
                case .account: AccountSettings()
                case .teams: SettingsCards { TeamsManagementView() }
                case .security: SettingsCards { SecuritySettings() }
                case .terminal: SettingsCards { TerminalSettingsView() }
                case .ai: SettingsCards { AISettingsView() }
                case .shortcuts: SettingsCards { ShortcutsSettings() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(NK.Palette.app)
        }
        // Up under the title bar, so that it is not a separate white band over the page.
        .ignoresSafeArea(.container, edges: .top)
        .frame(width: 980, height: 640)
        .settingsTitleBarHidden()
    }
}

private extension View {
    /// No title and no bar behind it; the sidebar already says which page this is.
    @ViewBuilder
    func settingsTitleBarHidden() -> some View {
        if #available(macOS 15.0, *) {
            self.toolbar(removing: .title)
                .toolbarBackground(.hidden, for: .windowToolbar)
        } else {
            self.toolbarBackground(.hidden, for: .windowToolbar)
        }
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
    var title: String? = nil
    var footer: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: NK.space.md) {
            if let title {
                Text(verbatim: title).font(NK.Fonts.title).foregroundStyle(NK.Palette.text)
            }
            content
            if let footer {
                Text(verbatim: footer).font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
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
                NKInlineMenu(selection: $autoLock.minutes, options: AutoLock.choices.map { ($0.minutes, $0.title) })
            }
            SettingsRow(title: "Lock when the Mac sleeps or the screen locks") {
                Toggle("", isOn: $autoLock.lockOnSleep).toggleStyle(.switch).labelsHidden().tint(NK.Palette.accentFill)
            }
        }
        SettingsCard(title: "Keys") {
            SettingsRow(title: "Where keys are kept", detail: keychainLine) { EmptyView() }
        }
        ReopenTabsCard()
    }
}

/// Reopen tabs on launch: which hosts were open and how they were split, never what was on
/// screen. Here because the list of hosts waits for the vault to unlock.
private struct ReopenTabsCard: View {
    @Environment(SessionManager.self) private var sessions

    var body: some View {
        @Bindable var store = sessions.workspaces
        SettingsCard(title: "Tabs") {
            SettingsRow(
                title: "Reopen tabs on launch",
                detail: "After you unlock, the tabs and splits you had open come back and connect. "
                    + "Only hosts and layouts are kept, never what was on screen."
            ) {
                Toggle("", isOn: $store.reopenTabs).toggleStyle(.switch).labelsHidden().tint(NK.Palette.accentFill)
            }
        }
    }
}

private struct TerminalSettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        @Bindable var settings = app.terminalSettings
        SettingsCard(title: "Terminal settings") {
            SettingsRow(title: "Autoreconnect", detail: "When a connection drops, try again after 1, 2, 5, 10 and 30 seconds.") {
                SettingsSwitch(isOn: $settings.autoReconnect, identifier: "autoReconnect")
            }
            SettingsRow(title: "Select text to copy & Right click to paste") {
                SettingsSwitch(isOn: $settings.selectToCopy, identifier: "selectToCopy")
            }
            SettingsRow(title: "Bell", detail: "A tab in the background shows a bell when it rings.") {
                NKInlineMenu(selection: $settings.bell, options: BellMode.allCases.map { ($0, $0.title) })
                    .accessibilityIdentifier("bell")
            }
            SettingsRow(title: "Use Option as Meta key", detail: "Option-letter sends Esc-letter, as Emacs and readline expect.") {
                SettingsSwitch(isOn: $settings.optionAsMeta, identifier: "optionAsMeta")
            }
            SettingsRow(title: "Use bright colors for bold text") {
                SettingsSwitch(isOn: $settings.boldIsBright, identifier: "boldIsBright")
            }
            SettingsRow(title: "Terminal emulation type", detail: "For new connections.") {
                NKInlineMenu(selection: $settings.terminalType, options: TerminalSettings.terminalTypes.map { ($0, $0) })
                    .accessibilityIdentifier("terminalType")
            }
            SettingsRow(title: "Scrollback") {
                NKInlineMenu(
                    selection: $settings.scrollback,
                    options: [(1_000, "1,000 lines"), (10_000, "10,000 lines"), (50_000, "50,000 lines")])
            }
        }
        AutocompleteSettingsCard()
        SessionLogSettingsCard()
        SettingsCard(title: "Cursor") {
            SettingsRow(title: "Style") {
                CursorShapePicker(selection: $settings.cursorShape)
            }
            SettingsRow(title: "Blink") {
                SettingsSwitch(isOn: $settings.cursorBlink, identifier: "cursorBlink")
            }
        }
        SettingsCard(title: "Font", footer: "Source Code Pro comes with NetKitty, under the SIL Open Font License 1.1.") {
            NKPickerField(
                symbol: "textformat", prompt: "Font",
                selection: Binding(
                    get: { settings.fontName.isEmpty ? nil : settings.fontName },
                    set: { settings.fontName = $0 ?? "" }),
                options: TerminalSettings.monospacedFamilies.map { ($0, TerminalSettings.fontTitle($0)) },
                noneTitle: "System Monospaced", label: "", noneIsChoice: true)
                .accessibilityIdentifier("fontFamily")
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
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: NK.space.sm), GridItem(.flexible(), spacing: NK.space.sm)],
                spacing: NK.space.sm
            ) {
                ThemeCard(
                    name: "Match System",
                    theme: settings.theme(darkAppearance: scheme == .dark),
                    selected: settings.themeId == TerminalTheme.systemId,
                    isSystem: true
                ) { settings.themeId = TerminalTheme.systemId }
                ForEach(TerminalTheme.catalog) { theme in
                    ThemeCard(name: theme.name, theme: theme, selected: settings.themeId == theme.id) {
                        settings.themeId = theme.id
                    }
                }
            }
            HStack(spacing: NK.space.sm) {
                Text("The tab bar and side panel take this theme’s colors in a terminal tab. Change it live from a terminal’s side panel (⌘.).")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
            }
        }
    }
}

/// A switch at the right of a settings row, in the accent.
private struct SettingsSwitch: View {
    @Binding var isOn: Bool
    let identifier: String

    var body: some View {
        Toggle("", isOn: $isOn)
            .toggleStyle(.switch)
            .labelsHidden()
            .tint(NK.Palette.accentFill)
            .accessibilityIdentifier(identifier)
    }
}

/// Block, underline and bar as three small cards that draw the cursor, the chosen one in
/// the accent.
private struct CursorShapePicker: View {
    @Binding var selection: CursorShape

    var body: some View {
        HStack(spacing: NK.space.xs) {
            ForEach(CursorShape.allCases, id: \.self) { shape in
                let selected = selection == shape
                Button {
                    selection = shape
                } label: {
                    HStack(spacing: NK.space.xs) {
                        CursorGlyph(shape: shape, color: selected ? NK.Palette.accent : NK.Palette.secondaryText)
                        Text(verbatim: shape.title).font(NK.Fonts.body)
                    }
                    .foregroundStyle(selected ? NK.Palette.text : NK.Palette.secondaryText)
                    .padding(.horizontal, NK.space.sm)
                    .frame(height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: NK.radius.md)
                            .fill(selected ? NK.Palette.selected : .clear))
                    .overlay(
                        RoundedRectangle(cornerRadius: NK.radius.md)
                            .strokeBorder(selected ? NK.Palette.accent : NK.Palette.subtleBorder))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(shape.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Cursor style")
        .accessibilityIdentifier("cursorStyle")
    }
}

/// A letter cell with the cursor drawn in it.
private struct CursorGlyph: View {
    let shape: CursorShape
    let color: Color

    var body: some View {
        ZStack(alignment: shape == .bar ? .leading : .bottom) {
            Color.clear
            switch shape {
            case .block: RoundedRectangle(cornerRadius: 1).fill(color)
            case .underline: Rectangle().fill(color).frame(height: 2)
            case .bar: Rectangle().fill(color).frame(width: 2)
            }
        }
        .frame(width: 8, height: 14)
        .accessibilityHidden(true)
    }
}

/// A page in the Settings sidebar, lit under the pointer as the Vaults sidebar is.
private struct SettingsNavItem: View {
    let page: SettingsPage
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Label(page.title, systemImage: page.symbol)
                .font(NK.Fonts.body)
                .foregroundStyle(NK.Palette.text)
                .padding(.horizontal, NK.space.md)
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: NK.radius.md)
                        .fill(isSelected ? NK.Palette.selected : (hovering ? NK.Palette.hover : .clear)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A terminal theme as a card: its colours, its name and a mark when it is in use.
private struct ThemeCard: View {
    let name: String
    let theme: TerminalTheme
    let selected: Bool
    var isSystem = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: NK.space.md) {
                if isSystem { SystemThemeSwatch() } else { ThemeSwatch(theme: theme) }
                Text(verbatim: name)
                    .font(NK.Fonts.body)
                    .foregroundStyle(NK.Palette.text)
                    .lineLimit(1)
                Spacer(minLength: NK.space.sm)
                if selected {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(NK.Palette.accent)
                }
            }
            .padding(NK.space.sm)
            .background(RoundedRectangle(cornerRadius: NK.radius.lg).fill(hovering ? NK.Palette.hover : NK.Palette.surface))
            .overlay(
                RoundedRectangle(cornerRadius: NK.radius.lg)
                    .strokeBorder(selected ? NK.Palette.accent : NK.Palette.subtleBorder, lineWidth: selected ? 2 : 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A shortcut as separate keycaps, as Termius draws them: ⇧⌘] is three caps. A family of
/// keys reads "⌘ + 1…9"; an action with no key says None.
private struct ShortcutKeys: View {
    let shortcut: Shortcut

    var body: some View {
        HStack(spacing: 4) {
            if let first = shortcut.combos.first {
                if let family = shortcut.familyKey {
                    ForEach(first.modifierCaps, id: \.self) { ShortcutCap(text: $0) }
                    Text(verbatim: "+").foregroundStyle(NK.Palette.tertiaryText).padding(.horizontal, 2)
                    Text(verbatim: family).foregroundStyle(NK.Palette.secondaryText)
                } else {
                    ForEach(Array(first.caps.enumerated()), id: \.offset) { _, cap in ShortcutCap(text: cap) }
                }
            } else {
                Text("None").foregroundStyle(NK.Palette.tertiaryText)
            }
        }
        .font(NK.Fonts.body)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        guard let first = shortcut.combos.first else { return "None" }
        if let family = shortcut.familyKey { return first.modifierCaps.joined() + " " + family }
        return first.text
    }
}

/// One key of a shortcut.
private struct ShortcutCap: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(NK.Fonts.bodyMedium)
            .foregroundStyle(NK.Palette.text)
            .frame(minWidth: 24, minHeight: 24)
            .padding(.horizontal, text.count > 1 ? 4 : 0)
            .background(RoundedRectangle(cornerRadius: NK.radius.sm).fill(NK.Palette.selected))
    }
}

/// Every key of the app, from the same list the menus take theirs from.
struct ShortcutsSettings: View {
    var body: some View {
        ForEach(Shortcuts.groups, id: \.group) { section in
            SettingsCard(title: section.group.title) {
                HStack(spacing: NK.space.md) {
                    Text("Shortcut").frame(width: 180, alignment: .leading)
                    Text("Action")
                    Spacer()
                }
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.tertiaryText)
                ForEach(section.shortcuts) { shortcut in
                    HStack(spacing: NK.space.md) {
                        ShortcutKeys(shortcut: shortcut).frame(width: 180, alignment: .leading)
                        Text(verbatim: shortcut.title).font(NK.Fonts.body).foregroundStyle(NK.Palette.text)
                        Spacer()
                    }
                    .frame(minHeight: 30)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("shortcut-\(shortcut.action.rawValue)")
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
        SettingsCards {
            if signedIn, app.isLocked {
                SettingsCard(title: "Account") {
                    Text("Unlock NetKitty to manage your account.")
                        .font(NK.Fonts.body)
                        .foregroundStyle(NK.Palette.secondaryText)
                }
            } else if signedIn {
                accountSection
                devicesSection
                SettingsCard(title: "Sign-in") {
                    SettingsRow(title: "Password") {
                        Button("Change…") { present(.changePassword(ChangePasswordFlow(app: app))) }
                            .buttonStyle(NKToolbarButtonStyle(prominent: true))
                    }
                    SettingsRow(title: "This Mac", detail: "The vault stays here and keeps working offline.") {
                        Button("Sign Out…") { confirmSignOut = true }
                            .buttonStyle(NKToolbarButtonStyle(prominent: true))
                    }
                    SettingsRow(title: "Leave the account", detail: "Keep the vault on this Mac without the account.") {
                        Button("Leave…") { confirmDetach = true }
                            .buttonStyle(NKToolbarButtonStyle(prominent: true))
                    }
                }
                SettingsCard(
                    title: "Secret key",
                    footer: "Only for an account that stopped using a secret key on another device. "
                        + "A key held here is always used when signing in."
                ) {
                    SettingsRow(title: "Forget the secret key on this Mac") {
                        Button("Forget…") { confirmClearKey = true }
                            .buttonStyle(NKToolbarButtonStyle(prominent: true))
                    }
                }
                SettingsCard(title: "Danger zone") {
                    SettingsRow(title: "Delete the account", detail: "Removes it from the server for every device.") {
                        Button("Delete Account…", role: .destructive) { deletingAccount = true }
                            .buttonStyle(NKChipButtonStyle(tint: NK.Palette.danger))
                    }
                }
            } else {
                SettingsCard(title: "Account") {
                    Text("Sign in to sync this vault across your devices. It stays encrypted.")
                        .font(NK.Fonts.body)
                        .foregroundStyle(NK.Palette.secondaryText)
                    HStack {
                        Button("Sign In…") { present(.signIn) }
                            .buttonStyle(NKPrimaryButtonStyle())
                        Button("Create Account…") { present(.register(RegisterFlow(app: app))) }
                            .buttonStyle(NKToolbarButtonStyle(prominent: true))
                        Button("Recover…") { present(.recover(RecoveryFlow(app: app))) }
                            .buttonStyle(NKToolbarButtonStyle(prominent: true))
                    }
                    .disabled(app.isLocked)
                }
                serverSection
            }
            if app.status?.hasVault == true {
                SettingsCard(title: "This Mac") {
                    SettingsRow(title: "Remove the vault from this Mac", detail: "It stays on your other devices and the server.") {
                        Button("Remove…", role: .destructive) { confirmRemove = true }
                            .buttonStyle(NKChipButtonStyle(tint: NK.Palette.danger))
                    }
                }
            }
            if error != nil { FormError(message: error) }
        }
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
        SettingsCard(title: "Account") {
            SettingsRow(title: "Email") { Text(verbatim: app.status?.email ?? "").font(NK.Fonts.body).foregroundStyle(NK.Palette.secondaryText) }
            SettingsRow(title: "Server") { Text(verbatim: app.status?.serverUrl ?? "").font(NK.Fonts.body).foregroundStyle(NK.Palette.secondaryText) }
            if let account {
                SettingsRow(title: "Stored") {
                    Text(
                        verbatim: ByteCountFormatter.string(
                            fromByteCount: Int64(clamping: account.usageBytes), countStyle: .file
                        ))
                    .font(NK.Fonts.body)
                    .foregroundStyle(NK.Palette.secondaryText)
                }
                if !account.emailVerified {
                    Text("This email address has not been confirmed.")
                        .foregroundStyle(NK.Palette.warning)
                }
            }
        }
    }

    private var devicesSection: some View {
        SettingsCard(title: "Devices") {
            ForEach(devices, id: \.id) { device in
                SettingsRow(title: device.name, detail: device.current ? "This Mac" : "\(device.platform)") {
                    if !device.current {
                        Button("Sign Out…") { revoking = device }
                            .buttonStyle(NKToolbarButtonStyle(prominent: true))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var serverSection: some View {
        if let form {
            SettingsCard(title: "Sync server") {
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
        NKField(symbol: "server.rack", prompt: "Server URL", text: $form.url, identifier: "serverUrl")
        SettingsRow(title: "Allow plain HTTP", detail: "Only on a network you trust.") {
            Toggle("Allow plain HTTP on a trusted network", isOn: $form.allowInsecure)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(NK.Palette.accentFill)
        }
        HStack(spacing: NK.space.sm) {
            Button("Check and Use") {
                Task { saved = await form.apply(to: app) }
            }
            .buttonStyle(NKPrimaryButtonStyle())
            .disabled(form.trimmedUrl.isEmpty || form.isChecking)
            Button("Reset to Default") {
                form.url = defaultServerUrl()
                form.allowInsecure = false
            }
            .buttonStyle(NKToolbarButtonStyle(prominent: true))
            if form.isChecking {
                Text("Checking…").font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
            } else if saved, let info = form.info {
                Text(verbatim: "Using \(info.name)").font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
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
