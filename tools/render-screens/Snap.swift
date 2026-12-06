import AppKit
import SwiftUI

/// Renders the redesigned screens to PNG with fake data, with no window and no network
/// beyond TEST-NET addresses that nothing answers.
@main
struct Snap {
    @MainActor
    static func main() async throws {
        _ = NSApplication.shared
        NKRendering.flat = true
        let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("nk-snap-data-\(UUID())")
        defer { try? FileManager.default.removeItem(at: data) }

        let environment = AppEnvironment(
            dataDirectory: data, secretStore: MemorySecretStore(), defaults: MemoryPreferences(),
            usesKeychain: false, seedPath: nil)
        let app = AppModel(environment: environment)
        app.start()
        try await app.createLocalVault()
        try seed(app)
        let sessions = SessionManager(app: app)
        // A saved workspace, for the palette's Workspaces section.
        // No local shell in it: opening one here would start a real shell.
        if let web = app.vault.hosts.first(where: { $0.label == "web-1" }),
            let db = app.vault.hosts.first(where: { $0.label == "db" }),
            let edge = app.vault.hosts.first(where: { $0.label == "edge" })
        {
            sessions.workspaces.save(
                name: "Production",
                root: .split(
                    .horizontal, ratio: 0.5, .leaf(WorkspacePane(hostId: web.itemId)),
                    .split(.vertical, ratio: 0.5, .leaf(WorkspacePane(hostId: db.itemId)),
                           .leaf(WorkspacePane(hostId: edge.itemId)))))
        }

        let size = CGSize(width: 1400, height: 860)
        for dark in [true, false] {
            let suffix = dark ? "dark" : "light"
            render(window(app, sessions, dark: dark) { MainView() }, "01-hosts-\(suffix)", size, dark)
            // Before the vault: the first launch, and the lock screen.
            // These have no tab bar: the window shows them alone.
            for (screen, name) in [(AnyView(WelcomeView()), "00-welcome"), (AnyView(UnlockView()), "00b-unlock")] {
                render(
                    screen.environment(app).environment(sessions).environment(\.colorScheme, dark ? .dark : .light),
                    "\(name)-\(suffix)", size, dark)
            }
            let host = app.vault.hosts.first { $0.label == "web-1" }!
            render(window(app, sessions, dark: dark) {
                HStack(spacing: 0) {
                    VaultSidebar(section: .constant(.hosts))
                    Divider().overlay(NK.Palette.subtleBorder)
                    HostsScreen(groupId: .constant(nil), inspected: .constant(.host(host)))
                    Divider().overlay(NK.Palette.subtleBorder)
                    HostInspector(record: host, username: nil, connectWhenSaved: false) {}
                }
            }, "02-inspector-\(suffix)", size, dark)
            render(window(app, sessions, dark: dark) {
                HStack(spacing: 0) {
                    VaultSidebar(section: .constant(.hosts))
                    Divider().overlay(NK.Palette.subtleBorder)
                    HostsScreen(groupId: .constant(nil), inspected: .constant(.host(.draft())))
                    Divider().overlay(NK.Palette.subtleBorder)
                    HostInspector(record: .draft(), username: nil, connectWhenSaved: false) {}
                }
            }, "02b-new-host-\(suffix)", size, dark)
            // Show more open: keepalive, startup snippet, the host's theme and notes.
            render(window(app, sessions, dark: dark) {
                HStack(spacing: 0) {
                    VaultSidebar(section: .constant(.hosts))
                    Divider().overlay(NK.Palette.subtleBorder)
                    HostsScreen(groupId: .constant(nil), inspected: .constant(.host(host)))
                    Divider().overlay(NK.Palette.subtleBorder)
                    HostInspector(record: host, username: nil, connectWhenSaved: false, showMore: true) {}
                }
            }, "02c-show-more-\(suffix)", size, dark)
            // Show more on a host behind jump hosts and a proxy, with its environment and
            // charset: the inspector alone, tall enough for all of it.
            let routed = app.vault.hosts.first { $0.label == "app-internal" }!
            render(
                HostInspector(record: routed, username: nil, connectWhenSaved: false, showMore: true) {}
                    .environment(app).environment(sessions).environment(\.colorScheme, dark ? .dark : .light),
                "02d-host-route-\(suffix)", CGSize(width: NK.size.inspectorWidth, height: 1500), dark)
            // Telnet and Mosh hosts: the protocol picker, Telnet's port and note, and Mosh's
            // server command with whether mosh-client is on this Mac.
            for (label, name) in [("core-switch", "02e-telnet-host"), ("dev-box", "02f-mosh-host")] {
                let record = app.vault.hosts.first { $0.label == label }!
                render(
                    HostInspector(record: record, username: nil, connectWhenSaved: false, showMore: true) {}
                        .environment(app).environment(sessions).environment(\.colorScheme, dark ? .dark : .light),
                    "\(name)-\(suffix)", CGSize(width: NK.size.inspectorWidth, height: 1100), dark)
            }
            // The Serial sheet, with made-up ports: nothing is listed or opened for real.
            let fakePorts = [
                SerialPortRecord(
                    path: "/dev/cu.usbserial-1410", kind: .usb, vendorId: 0x0403, productId: 0x6001,
                    serialNumber: nil, manufacturer: "FTDI", product: "FT232R USB UART"),
                SerialPortRecord(
                    path: "/dev/cu.usbmodem101", kind: .usb, vendorId: nil, productId: nil, serialNumber: nil,
                    manufacturer: nil, product: nil),
            ]
            render(
                SerialSheet(request: SerialSheetRequest(), lister: { fakePorts })
                    .environment(app).environment(sessions).environment(\.colorScheme, dark ? .dark : .light),
                "02g-serial-sheet-\(suffix)", CGSize(width: 480, height: 640), dark)
            if let saved = app.vault.serialHosts.first {
                render(
                    SerialSheet(request: SerialSheetRequest(existing: saved), lister: { [] })
                        .environment(app).environment(sessions).environment(\.colorScheme, dark ? .dark : .light),
                    "02h-serial-edit-\(suffix)", CGSize(width: 480, height: 640), dark)
            }
            // A group opened, with its path, and the hosts as a list.
            let production = app.vault.groups.first { $0.name == "Production" }?.id
            render(window(app, sessions, dark: dark) {
                HStack(spacing: 0) {
                    VaultSidebar(section: .constant(.hosts))
                    Divider().overlay(NK.Palette.subtleBorder)
                    HostsScreen(groupId: .constant(production), inspected: .constant(nil))
                }
            }, "01b-group-\(suffix)", size, dark)
            UserDefaults.standard.set(HostsLayout.list.rawValue, forKey: "hostsLayout")
            render(window(app, sessions, dark: dark) { MainView() }, "01c-hosts-list-\(suffix)", size, dark)
            UserDefaults.standard.removeObject(forKey: "hostsLayout")
            render(window(app, sessions, dark: dark) {
                ZStack(alignment: .top) {
                    MainView()
                    Color.black.opacity(0.06)
                    CommandPalette(mode: .hosts) {}.padding(.top, 130)
                }
            }, "03-palette-\(suffix)", size, dark)
            render(window(app, sessions, dark: dark) {
                ZStack(alignment: .top) {
                    MainView()
                    Color.black.opacity(0.06)
                    CommandPalette(mode: .jump) {}.padding(.top, 130)
                }
            }, "04-jump-\(suffix)", size, dark)
            let snippet = app.vault.snippets.first { $0.label == "Restart nginx" }!
            render(window(app, sessions, dark: dark) {
                HStack(spacing: 0) {
                    VaultSidebar(section: .constant(.snippets))
                    Divider().overlay(NK.Palette.subtleBorder)
                    SnippetsScreen(editing: snippet)
                }
            }, "11-snippets-\(suffix)", size, dark)
            let key = app.vault.sshKeys.first!
            render(window(app, sessions, dark: dark) {
                HStack(spacing: 0) {
                    VaultSidebar(section: .constant(.keychain))
                    Divider().overlay(NK.Palette.subtleBorder)
                    KeychainScreen(inspected: .key(key))
                }
            }, "12-keychain-\(suffix)", size, dark)
            render(window(app, sessions, dark: dark) {
                HStack(spacing: 0) {
                    VaultSidebar(section: .constant(.keychain))
                    Divider().overlay(NK.Palette.subtleBorder)
                    KeychainScreen(inspected: .newKey(importing: true))
                }
            }, "12b-new-key-\(suffix)", size, dark)
            let certified = app.vault.sshKeys.first { $0.label == "Bastion cert" }!
            render(window(app, sessions, dark: dark) {
                HStack(spacing: 0) {
                    VaultSidebar(section: .constant(.keychain))
                    Divider().overlay(NK.Palette.subtleBorder)
                    KeychainScreen(inspected: .key(certified))
                }
            }, "12c-key-certificate-\(suffix)", size, dark)
            render(window(app, sessions, dark: dark) {
                HStack(spacing: 0) {
                    VaultSidebar(section: .constant(.keychain))
                    Divider().overlay(NK.Palette.subtleBorder)
                    KeychainScreen()
                    Divider().overlay(NK.Palette.subtleBorder)
                    NewKeyInspector(importing: false, type: .ecdsaP384) { _ in }
                }
            }, "12d-generate-type-\(suffix)", size, dark)
            // A key made on a FIDO2 security key, and what the token asks for.
            render(window(app, sessions, dark: dark) {
                HStack(spacing: 0) {
                    VaultSidebar(section: .constant(.keychain))
                    Divider().overlay(NK.Palette.subtleBorder)
                    KeychainScreen()
                    Divider().overlay(NK.Palette.subtleBorder)
                    NewKeyInspector(importing: false, securityKey: true, securityKeysSupported: true) { _ in }
                }
            }, "12f-generate-security-key-\(suffix)", size, dark)
            let tokenRequest = SecurityKeyRequest(
                purpose: .signIn, host: "bastion.example", port: 22, username: "deploy", jumpIndex: nil,
                keyFingerprint: "SHA256:q3Xc2pVu9k1LmRk0b7Zt1yJ8nWfQx4hS6dE2aGvP0oc")
            for (prompt, name) in [
                (SecurityKeyPrompt.touch(tokenRequest), "12g-security-key-touch"),
                (SecurityKeyPrompt.pin(tokenRequest, retry: true), "12h-security-key-pin"),
            ] {
                render(
                    ZStack {
                        NK.Palette.app
                        SecurityKeyCard(prompt: prompt, prompts: SecurityKeyPrompts())
                    }
                    .environment(app).environment(sessions).environment(\.colorScheme, dark ? .dark : .light),
                    "\(name)-\(suffix)", CGSize(width: 480, height: 420), dark)
            }
            render(window(app, sessions, dark: dark) {
                HStack(spacing: 0) {
                    VaultSidebar(section: .constant(.keychain))
                    Divider().overlay(NK.Palette.subtleBorder)
                    KeychainScreen()
                    Divider().overlay(NK.Palette.subtleBorder)
                    InspectorPanel(title: "Key", onClose: {}) {} content: {
                        KeyCertificateSection(
                            keyId: key.itemId, readOnly: false, editing: true,
                            text: RenderFixtures.foreverCertificate)
                    } footer: {}
                }
            }, "12e-certificate-paste-\(suffix)", size, dark)
            let rule = app.vault.forwards.first!
            render(window(app, sessions, dark: dark) {
                HStack(spacing: 0) {
                    VaultSidebar(section: .constant(.forwards))
                    Divider().overlay(NK.Palette.subtleBorder)
                    ForwardsView(editing: rule)
                }
            }, "13-forwards-\(suffix)", size, dark)
            render(window(app, sessions, dark: dark) {
                HStack(spacing: 0) {
                    VaultSidebar(section: .constant(.knownHosts))
                    Divider().overlay(NK.Palette.subtleBorder)
                    KnownHostsView()
                }
            }, "14-known-hosts-\(suffix)", size, dark)
            // Importing known_hosts: the review, then what happened.
            let knownFile = """
                # work
                192.0.2.11 \(RenderFixtures.hostKeyA)
                192.0.2.12 \(RenderFixtures.hostKeyA)
                [192.0.2.12]:2222 \(RenderFixtures.hostKeyB)
                git.example.com \(RenderFixtures.hostKeyB)
                @cert-authority *.example.com \(RenderFixtures.hostKeyA)
                """
            if let parse = try? app.vault.parseKnownHosts(contents: knownFile) {
                let request = KnownHostsImportRequest(
                    fileName: "known_hosts", review: KnownHostsReview(parse, trusted: app.vault.knownHosts))
                render(
                    KnownHostsImportSheet(request: request).environment(app)
                        .environment(\.colorScheme, dark ? .dark : .light),
                    "14b-known-hosts-review-\(suffix)", CGSize(width: 620, height: 520), dark)
                let entries = parse.entries
                let result = KnownHostsImport(
                    imported: Array(entries.dropFirst()), alreadyTrusted: 0,
                    conflicts: [KnownHostConflict(
                        line: entries[0].line, host: entries[0].host, port: entries[0].port,
                        algorithm: entries[0].algorithm,
                        trustedFingerprint: "SHA256:q3Xc2pVu9k1Lr7mN0bT4yH6sDfG8aZeW5",
                        fileFingerprint: entries[0].fingerprintSha256)],
                    invalid: [ImportSkip(line: 9, reason: "the key does not read as ssh-ed25519")])
                render(
                    KnownHostsImportSheet(request: request, result: result).environment(app)
                        .environment(\.colorScheme, dark ? .dark : .light),
                    "14c-known-hosts-imported-\(suffix)", CGSize(width: 620, height: 520), dark)
            }
            // Importing ~/.ssh/config: the review, then the report. Nothing is read from disk.
            let sshConfig = """
                Host *
                  IdentityFile ~/.ssh/id_ed25519
                Host bastion
                  HostName 192.0.2.1
                  User jump
                Host db
                  HostName 10.0.0.5
                  Port 2222
                  User postgres
                  ProxyJump bastion
                  LocalForward 15432 localhost:5432
                  SetEnv APP_ENV=prod
                Host web-1
                  HostName 192.0.2.11
                  User root
                Host lab
                  HostName 192.0.2.40
                  ProxyCommand nc %h %p
                  ForwardAgent yes
                Host *.internal
                  User ops
                """
            var configReview = SshConfigReview(
                parseSshConfig(contents: sshConfig),
                existing: SshConfigImportFlow.importer(vault: app.vault).savedHosts(), localUser: "me")
            configReview.toggle("bastion")
            let configRequest = SshConfigImportRequest(fileName: "config", review: configReview)
            render(
                SshConfigImportSheet(request: configRequest).environment(app)
                    .environment(\.colorScheme, dark ? .dark : .light),
                "15-ssh-config-review-\(suffix)", CGSize(width: 620, height: 620), dark)
            var configReport = SshConfigImportReport()
            configReport.hostsCreated = ["bastion", "db", "lab"]
            configReport.hostsExisting = ["web-1"]
            configReport.keysImported = ["id_ed25519"]
            configReport.certificates = ["id_ed25519-cert.pub"]
            configReport.identitiesCreated = ["jump · id_ed25519", "postgres · id_ed25519"]
            configReport.forwards = ["db Local 15432 → localhost:5432"]
            configReport.problems = ["Key id_work could not be imported. If it has a passphrase, import it in Keychain and pick it for the host."]
            render(
                SshConfigImportSheet(request: configRequest, report: configReport).environment(app)
                    .environment(\.colorScheme, dark ? .dark : .light),
                "15b-ssh-config-imported-\(suffix)", CGSize(width: 620, height: 520), dark)
            // The New Rule wizard: the kind with its picture, for each kind, then the fields
            // with what is missing.
            for kind in ForwardForm.Kind.allCases where dark || kind == .local {
                var draft = PortForwardRecord.draft(hostId: rule.hostId)
                draft.kind = kind.rawValue
                if kind != .local { draft.bindPort = kind == .remote ? 8080 : 1080 }
                render(window(app, sessions, dark: dark) {
                    HStack(spacing: 0) {
                        VaultSidebar(section: .constant(.forwards))
                        Divider().overlay(NK.Palette.subtleBorder)
                        ForwardsView(editing: draft)
                    }
                }, "13c-wizard-\(kind.rawValue)-\(suffix)", size, dark)
            }
            var halfDone = PortForwardRecord.draft(hostId: rule.hostId)
            halfDone.bindPort = 15432
            render(window(app, sessions, dark: dark) {
                HStack(spacing: 0) {
                    VaultSidebar(section: .constant(.forwards))
                    Divider().overlay(NK.Palette.subtleBorder)
                    ForwardsView()
                    Divider().overlay(NK.Palette.subtleBorder)
                    ForwardInspector(record: halfDone, step: .details, showsProblems: true) {}
                }
            }, "13d-wizard-fields-\(suffix)", size, dark)
            // Logs: a day of connections, ended in every way a connection ends.
            let logStart = Date().addingTimeInterval(-3 * 3600)
            func entry(
                _ label: String, _ minutesAgo: Double, up: Double?, _ outcome: ConnectionRecord.Outcome,
                reason: String? = nil, channels: [ConnectionRecord.Channel] = [.shell], quick: Bool = false
            ) -> ConnectionRecord {
                let host = quick ? nil : app.vault.hosts.first { $0.label == label }
                let start = logStart.addingTimeInterval(-minutesAgo * 60)
                return ConnectionRecord(
                    id: UUID(), hostId: host?.itemId ?? "", hostLabel: quick ? "me@198.51.100.7" : label,
                    address: host.map(ConnectionPool.target) ?? "198.51.100.7",
                    username: host.flatMap { app.vault.resolvedIdentity(for: $0)?.username } ?? "me",
                    quickConnect: quick ? "me@198.51.100.7" : nil, startedAt: start,
                    connectedAt: up == nil ? nil : start + 3,
                    endedAt: outcome == .connected || up == nil && outcome != .failed ? nil
                        : start + (up ?? 0) * 60 + 3,
                    outcome: outcome, reason: reason, channels: channels)
            }
            app.history.setRecordsForRendering([
                entry("web-1", -170, up: 0, .connected, channels: [.shell, .sftp]),
                entry("db", 10, up: 42, .disconnected),
                entry("edge", 70, up: nil, .failed, reason: "Permission denied (publickey, password)."),
                entry("nas", 150, up: 1, .disconnected, channels: [.sftp]),
                entry("bastion", 600, up: 1_250, .dropped),
                entry("mail", 900, up: nil, .failed, reason: "The host key has changed"),
                entry("web-1", 1_500, up: nil, .cancelled, quick: true),
                entry("build-runner", 2_900, up: 95, .interrupted),
            ])
            render(window(app, sessions, dark: dark) {
                HStack(spacing: 0) {
                    VaultSidebar(section: .constant(.logs))
                    Divider().overlay(NK.Palette.subtleBorder)
                    LogsScreen()
                }
            }, "16-logs-\(suffix)", size, dark)
            app.history.setRecordsForRendering([])
            render(window(app, sessions, dark: dark) {
                HStack(spacing: 0) {
                    VaultSidebar(section: .constant(.logs))
                    Divider().overlay(NK.Palette.subtleBorder)
                    LogsScreen()
                }
            }, "16b-logs-empty-\(suffix)", size, dark)
            // The other sections as lists, each keeping its own choice, sorted Z–a.
            for section in [VaultViewSection.keychain, .snippets, .forwards, .knownHosts] {
                UserDefaults.standard.set(VaultLayout.list.rawValue, forKey: section.layoutKey)
                UserDefaults.standard.set(HostSort.nameDescending.rawValue, forKey: section.sortKey)
            }
            render(window(app, sessions, dark: dark) {
                HStack(spacing: 0) {
                    VaultSidebar(section: .constant(.keychain))
                    Divider().overlay(NK.Palette.subtleBorder)
                    KeychainScreen()
                }
            }, "12c-keychain-list-\(suffix)", size, dark)
            render(window(app, sessions, dark: dark) {
                HStack(spacing: 0) {
                    VaultSidebar(section: .constant(.snippets))
                    Divider().overlay(NK.Palette.subtleBorder)
                    SnippetsScreen()
                }
            }, "11b-snippets-list-\(suffix)", size, dark)
            render(window(app, sessions, dark: dark) {
                HStack(spacing: 0) {
                    VaultSidebar(section: .constant(.forwards))
                    Divider().overlay(NK.Palette.subtleBorder)
                    ForwardsView(editing: rule)
                }
            }, "13b-forwards-list-\(suffix)", size, dark)
            render(window(app, sessions, dark: dark) {
                HStack(spacing: 0) {
                    VaultSidebar(section: .constant(.knownHosts))
                    Divider().overlay(NK.Palette.subtleBorder)
                    KnownHostsView()
                }
            }, "14b-known-hosts-list-\(suffix)", size, dark)
            for section in [VaultViewSection.keychain, .snippets, .forwards, .knownHosts] {
                UserDefaults.standard.removeObject(forKey: section.layoutKey)
                UserDefaults.standard.removeObject(forKey: section.sortKey)
            }
            for (page, name) in [(SettingsPage.terminal, "15-settings"), (.shortcuts, "15b-settings-shortcuts"),
                                 (.account, "15c-settings-account"), (.security, "15d-settings-security"),
                                 (.ai, "15f-settings-ai")] {
                render(
                    SettingsView(page: page).environment(app).environment(sessions)
                        .environment(\.colorScheme, dark ? .dark : .light),
                    "\(name)-\(suffix)", CGSize(width: 980, height: 640), dark)
            }
            // The terminal page's cards for autocomplete, session logs and AI, whole.
            render(
                VStack(spacing: NK.space.lg) {
                    AutocompleteSettingsCard()
                    SessionLogSettingsCard()
                }
                .frame(width: 560)
                .padding(NK.space.xxl)
                .background(NK.Palette.app)
                .environment(app).environment(sessions)
                .environment(\.colorScheme, dark ? .dark : .light),
                "15e-settings-terminal-extras-\(suffix)", CGSize(width: 608, height: 640), dark)
            // The whole shortcuts table, which is taller than the Settings window.
            render(
                VStack(spacing: NK.space.lg) { ShortcutsSettings() }
                    .frame(width: 560)
                    .padding(NK.space.xxl)
                    .background(NK.Palette.app)
                    .environment(\.colorScheme, dark ? .dark : .light),
                "15d-shortcuts-table-\(suffix)", CGSize(width: 608, height: 2700), dark)
            // Import Hosts: the client and file step, then the review of a PuTTY export.
            let pickFlow = HostImportFlow()
            pickFlow.source = .mobaXterm
            render(
                ImportHostsSheet(parentGroupId: nil, flow: pickFlow).environment(app)
                    .environment(\.colorScheme, dark ? .dark : .light),
                "17-import-source-\(suffix)", CGSize(width: 760, height: 580), dark)
            let reviewFlow = HostImportFlow()
            reviewFlow.load(Data(snapPuttyExport.utf8), fileName: "putty.reg",
                            existing: HostImportKey.existing(in: app.vault))
            render(
                ImportHostsSheet(parentGroupId: nil, flow: reviewFlow).environment(app)
                    .environment(\.colorScheme, dark ? .dark : .light),
                "17b-import-review-\(suffix)", CGSize(width: 760, height: 580), dark)
            // Cloud Import: an AWS account listed, and the form for a new Azure one. No network.
            let cloud = snapCloudModel()
            render(
                CloudImportSheet(model: cloud).environment(app).environment(\.colorScheme, dark ? .dark : .light),
                "18-cloud-import-\(suffix)", CGSize(width: 900, height: 620), dark)
            render(
                CloudImportSheet(model: snapCloudModel(), adding: true).environment(app)
                    .environment(\.colorScheme, dark ? .dark : .light),
                "18b-cloud-add-\(suffix)", CGSize(width: 900, height: 620), dark)
        }

        // Terminal tabs: the chrome takes the theme's colors.
        for id in ["web-1", "db", "edge"] {
            if let host = app.vault.hosts.first(where: { $0.label == id }) {
                sessions.openTerminal(hostId: host.itemId)
            }
        }
        // web-1 is drawn as a working shell, as its terminal text says.
        let webTab = sessions.orderedTabs.first { $0.title == "web-1" }
        webTab?.terminal.model.setPhaseForRendering(.running)
        // Its tab is the one on screen, so the tab bar matches the terminal text.
        if let webTab { sessions.strip.select(.session(webTab.id)) }
        for themeId in ["netkitty-dark", "netkitty-light", "kanagawa-wave", "rose-pine-dawn"] {
            app.terminalSettings.themeId = themeId
            let theme = TerminalTheme.named(themeId)!
            let chrome = Chrome(ChromePalette.derive(from: theme))
            render(
                window(app, sessions, dark: theme.isDark, chrome: chrome) {
                    ZStack(alignment: .topLeading) {
                        chrome.terminal
                        Text(verbatim: "ubuntu@web-1:~$ ls\nbin  etc  home  srv  var\nubuntu@web-1:~$ ▍")
                            .font(.system(size: 14, design: .monospaced))
                            .foregroundStyle(Color(rgb: theme.foreground))
                            .padding(14)
                    }
                }, "05-terminal-\(themeId)", CGSize(width: 1100, height: 420), theme.isDark)
        }

        // The side panel, on its pages. A key in memory, so that Ask AI shows its form.
        try await app.ai.saveKey("sk-render-only")
        sessions.history.record("sudo systemctl restart nginx", hostLabel: "web-1")
        sessions.history.record("df -h", hostLabel: "db")
        for (page, themeId) in [
            (TerminalPanelPage.appearance, "kanagawa-wave"), (.snippets, "netkitty-dark"),
            (.history, "netkitty-light"), (.search, "netkitty-dark"), (.ai, "netkitty-dark"),
        ] {
            app.terminalSettings.themeId = themeId
            sessions.sidePanel = page
            let theme = TerminalTheme.named(themeId)!
            let chrome = Chrome(ChromePalette.derive(from: theme))
            render(
                window(app, sessions, dark: theme.isDark, chrome: chrome) {
                    HStack(spacing: 0) {
                        ZStack(alignment: .topLeading) {
                            chrome.terminal
                            Text(verbatim: "ubuntu@web-1:~$ ls\nbin  etc  home  srv  var\nubuntu@web-1:~$ ▍")
                                .font(.system(size: 14, design: .monospaced))
                                .foregroundStyle(Color(rgb: theme.foreground))
                                .padding(14)
                        }
                        TerminalSidePanel(tab: sessions.activeTab!)
                            .padding([.top, .bottom, .trailing], 8)
                    }
                    .background(chrome.terminal)
                }, "08-panel-\(page.rawValue)", CGSize(width: 1200, height: 760), theme.isDark)
        }
        // Autocomplete under the cursor, with the record button lit in the panel.
        if let webTab {
            let model = webTab.terminal.model
            let recorder = SessionRecorder(
                folder: FileManager.default.temporaryDirectory.appendingPathComponent("nk-snap-logs-\(UUID())"),
                hostLabel: "web-1", plainText: true)
            model.startRecording(recorder)
            webTab.terminal.autocomplete.setForRendering(
                Autocomplete.commandSuggestions(
                    input: "git s", session: ["git status"], history: ["git stash pop", "git show HEAD"])
                    + Autocomplete.pathSuggestions(
                        [("scripts", true), ("src", true), ("setup.py", false)],
                        request: Autocomplete.PathRequest(directory: "", typedName: "s", foldersOnly: false))
                    .prefix(2),
                anchor: CGPoint(x: 148, y: 66), aiPending: true)
            for themeId in ["netkitty-dark", "netkitty-light"] {
                app.terminalSettings.themeId = themeId
                sessions.sidePanel = .snippets
                let theme = TerminalTheme.named(themeId)!
                let chrome = Chrome(ChromePalette.derive(from: theme))
                render(
                    window(app, sessions, dark: theme.isDark, chrome: chrome) {
                        HStack(spacing: 0) {
                            ZStack(alignment: .topLeading) {
                                chrome.terminal
                                Text(verbatim: "ubuntu@web-1:~$ ls\nbin  etc  home  srv  var\nubuntu@web-1:~$ git s▍")
                                    .font(.system(size: 14, design: .monospaced))
                                    .foregroundStyle(Color(rgb: theme.foreground))
                                    .padding(14)
                                AutocompleteOverlay(controller: webTab.terminal.autocomplete)
                            }
                            TerminalSidePanel(tab: webTab).padding([.top, .bottom, .trailing], 8)
                        }
                        .background(chrome.terminal)
                    }, "08d-autocomplete-\(themeId)", CGSize(width: 1200, height: 520), theme.isDark)
            }
            webTab.terminal.autocomplete.setForRendering([], anchor: .zero)
            model.stopRecording()
        }
        // The History page with the host's own history read from the server.
        if let webTab {
            let fixture = ShellHistory.parseZsh(Data("""
                : 1780000000:0;cd /srv/app
                : 1780000100:0;git pull --rebase
                : 1780000200:0;docker compose up -d --build\\
                  --remove-orphans
                : 1780000300:0;journalctl -u app -f
                : 1780000400:0;df -h

                """.utf8))
            app.hostHistory.setStateForRendering(
                .loaded(ShellHistory.Loaded(
                    entries: ShellHistory.merge([(fixture, nil)]), files: [".zsh_history"], skipped: [])),
                hostId: webTab.terminal.model.hostId)
            app.terminalSettings.themeId = "netkitty-dark"
            sessions.sidePanel = .history
            let theme = TerminalTheme.named("netkitty-dark")!
            let chrome = Chrome(ChromePalette.derive(from: theme))
            render(
                window(app, sessions, dark: true, chrome: chrome) {
                    HStack(spacing: 0) {
                        chrome.terminal
                        TerminalSidePanel(tab: webTab).padding([.top, .bottom, .trailing], 8)
                    }
                    .background(chrome.terminal)
                }, "08c-panel-history-server", CGSize(width: 1200, height: 760), true)
            app.hostHistory.clear()
        }
        // The connection screen in web-1's tab: half way, asking about the host key, and failed.
        sessions.sidePanel = nil
        if let tab = sessions.orderedTabs.first(where: { $0.title == "web-1" }) {
            sessions.strip.select(.session(tab.id))
        }
        let web = app.vault.hosts.first { $0.label == "web-1" }!
        let start = Date(timeIntervalSince1970: 1_780_000_000)
        let fingerprint = "SHA256:q3Xc2pVu9k1Lr7mN0bT4yH6sDfG8aZeW5"
        // The bell rang in a tab in the background: its tab shows a bell.
        _ = sessions.orderedTabs.first { $0.terminal.model.hostLabel == "edge" }?
            .terminal.model.bellRang(.sound, shown: false)
        for dark in [true, false] {
            let suffix = dark ? "dark" : "light"
            app.terminalSettings.themeId = dark ? "netkitty-dark" : "netkitty-light"
            webTab?.terminal.model.setPhaseForRendering(.connecting)
            let theme = TerminalTheme.named(app.terminalSettings.themeId)!
            let chrome = Chrome(ChromePalette.derive(from: theme))
            var log = ConnectionLog()
            log.begin(target: ConnectionPool.target(web), now: start)
            log.newHostKey(fingerprint: fingerprint, now: start + 1)
            render(window(app, sessions, dark: dark, chrome: chrome) {
                ZStack {
                    ConnectionProgressView(hostId: web.itemId, title: "web-1", log: log, failure: nil)
                    PromptScrim()
                    NewHostKeySheet(
                        key: PresentedHostKey(
                            host: web.address, port: web.port, algorithm: "ssh-ed25519", publicKey: "",
                            fingerprintSha256: fingerprint)
                    ) { _ in }
                }
            }, "06b-host-key-\(suffix)", size, dark)
            log.hostKeyAnswered(trusted: true, now: start + 4)
            log.authPrompt(asking: "a password", now: start + 4)
            render(window(app, sessions, dark: dark, chrome: chrome) {
                ConnectionProgressView(hostId: web.itemId, title: "web-1", log: log, failure: nil)
            }, "06-connecting-\(suffix)", size, dark)
            log.fail("Permission denied (publickey, password).", now: start + 9)
            webTab?.terminal.model.setPhaseForRendering(.failed("Permission denied (publickey, password)."))
            render(window(app, sessions, dark: dark, chrome: chrome) {
                ConnectionProgressView(
                    hostId: web.itemId, title: "web-1", log: log,
                    failure: "Permission denied (publickey, password).")
            }, "07-connection-failed-\(suffix)", size, dark)

            // Through jump hosts: the route above the steps, the hop that asks named on
            // its prompt, and the hop that failed marked.
            let routed = app.vault.hosts.first { $0.label == "app-internal" }!
            let route = app.vault.route(jumpIds: routed.jumpHostIds, destinationId: routed.itemId, proxy: routed.proxy)
            var hopLog = ConnectionLog()
            hopLog.begin(target: ConnectionPool.target(routed), now: start)
            hopLog.authPrompt(asking: "a password", hop: route.name(forJumpIndex: 0, destination: routed.label), now: start + 1)
            render(window(app, sessions, dark: dark, chrome: chrome) {
                ZStack {
                    ConnectionProgressView(
                        hostId: routed.itemId, title: routed.label, log: hopLog, failure: nil, route: route)
                    PromptScrim()
                    AuthPromptSheet(
                        request: AuthPromptRequest(
                            kind: .password, host: route.hops[0].address, port: 22, username: "deploy", name: "",
                            instructions: "", fields: [AuthPromptField(text: "Password:", echo: false)], jumpIndex: 0),
                        hop: route.name(forJumpIndex: 0, destination: routed.label)) { _ in }
                }
            }, "07b-jump-prompt-\(suffix)", size, dark)
            hopLog.fail("Jump host 2 (192.0.2.12) failed: connection refused.", now: start + 5)
            render(window(app, sessions, dark: dark, chrome: chrome) {
                ConnectionProgressView(
                    hostId: routed.itemId, title: routed.label, log: hopLog,
                    failure: "Jump host 2 (192.0.2.12) failed: connection refused.", route: route, failedAt: .jump(1))
            }, "07c-jump-failed-\(suffix)", size, dark)
            var warned = ConnectionLog()
            warned.begin(target: ConnectionPool.target(routed), now: start)
            warned.connected(now: start + 2)
            warned.core(ConnectionLogEntry(level: .info, message: "Through jump host 1, 192.0.2.16:22"), now: start + 2)
            warned.opening("a shell", now: start + 2)
            warned.opened("The shell", now: start + 3)
            warned.core(ConnectionLogEntry(level: .warning, message: "The server refused the environment variable LC_PROJECT"), now: start + 3)
            warned.core(ConnectionLogEntry(level: .warning, message: "The server refused agent forwarding. Connecting without it"), now: start + 3)
            render(window(app, sessions, dark: dark, chrome: chrome) {
                ConnectionProgressView(
                    hostId: routed.itemId, title: routed.label, log: warned, failure: "Shown with its log.", route: route)
            }, "07d-warnings-\(suffix)", size, dark)

            // The bar under a dropped session: counting down to the next try, and given up.
            render(
                VStack(spacing: 0) {
                    Spacer()
                    SessionEndedBar(
                        text: "The connection dropped. Reconnecting in 5 s…",
                        detail: "Connection refused.", countingDown: true, onReconnect: {})
                    Spacer()
                    SessionEndedBar(
                        text: "The connection dropped. Could not reconnect after 8 tries.", onReconnect: {})
                }
                .background(chrome.terminal)
                .environment(\.chrome, chrome)
                .environment(\.colorScheme, dark ? .dark : .light),
                "08b-reconnect-\(suffix)", CGSize(width: 900, height: 220), dark)
        }

        // The SFTP tab: the local pane (on a scratch folder, not the real home) and the
        // remote pane connecting.
        let scratch = data.appendingPathComponent("Local/projects", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        sessions.local.navigate(to: scratch)
        if let web = app.vault.hosts.first(where: { $0.label == "web-1" }) {
            sessions.openFiles(hostId: web.itemId)
        }
        for dark in [true, false] {
            render(window(app, sessions, dark: dark) { SftpTabView() }, "10-sftp-\(dark ? "dark" : "light")", size, dark)
        }
        // The local pane filtered to nothing. The table itself is an ImageRenderer placeholder.
        for name in ["deploy.sh", "notes.md", "Makefile", ".env", "backup.tar.gz", "README"] {
            try Data("x".utf8).write(to: scratch.appendingPathComponent(name))
        }
        try FileManager.default.createDirectory(
            at: scratch.appendingPathComponent("src", isDirectory: true), withIntermediateDirectories: true)
        sessions.local.navigate(to: scratch)
        render(window(app, sessions, dark: true) {
            LocalPaneView(model: sessions.local, filter: "invoice")
        }, "10c-sftp-local-no-match", CGSize(width: 700, height: 500), true)

        // Host to host: db on the left, edge on the right, both listing fake folders. The
        // tables are ImageRenderer placeholders; the headers, switchers and paths are real.
        if let db = app.vault.hosts.first(where: { $0.label == "db" }),
            let edge = app.vault.hosts.first(where: { $0.label == "edge" }),
            let left = sessions.panes.show(.host(db.itemId), on: .left),
            let right = sessions.panes.show(.host(edge.itemId), on: .right)
        {
            await left.attach(sftp: RenderSftp(home: "/var/backups/postgres"))
            await right.attach(sftp: RenderSftp(home: "/srv/restore"))
            for dark in [true, false] {
                render(window(app, sessions, dark: dark) { SftpTabView() }, "10d-sftp-host-to-host-\(dark ? "dark" : "light")", size, dark)
            }
            // A pane waiting for a pick, with Local and the hosts in its title menu.
            sessions.panes.show(nil, on: .left)
            render(window(app, sessions, dark: true) { SftpTabView() }, "10e-sftp-pane-picker", size, true)
            sessions.panes.show(.local, on: .left)
        }
        sessions.strip.select(.session(sessions.orderedTabs.last!.id))

        // A split tab, broadcasting. The panes are still connecting to TEST-NET hosts.
        sessions.sidePanel = nil
        app.terminalSettings.themeId = "netkitty-dark"
        if let db = app.vault.hosts.first(where: { $0.label == "db" }) {
            sessions.split(.horizontal, hostId: db.itemId)
        }
        sessions.toggleBroadcast()
        let splitTheme = TerminalTheme.named("netkitty-dark")!
        let splitChrome = Chrome(ChromePalette.derive(from: splitTheme))
        render(
            window(app, sessions, dark: true, chrome: splitChrome) {
                SessionPanesView(tab: sessions.activeTab!).background(splitChrome.terminal)
            }, "09-split-broadcast", CGSize(width: 1400, height: 760), true)

        // Two by two: web-1 and db on top, each split down, the middle divider dragged.
        sessions.toggleBroadcast()
        if let tab = sessions.activeTab, tab.layout.panes.count == 2 {
            let (left, right) = (tab.layout.panes[0], tab.layout.panes[1])
            tab.focus(left)
            if let edge = app.vault.hosts.first(where: { $0.label == "edge" }) {
                sessions.split(.vertical, hostId: edge.itemId)
            }
            tab.focus(right)
            if let bastion = app.vault.hosts.first(where: { $0.label == "bastion" }) {
                sessions.split(.vertical, hostId: bastion.itemId)
            }
            tab.setRatio(0.58, at: [])
            tab.focus(left)
            tab.orderedPanes.forEach { $0.model.setPhaseForRendering(.running) }
        }
        render(
            window(app, sessions, dark: true, chrome: splitChrome) {
                SessionPanesView(tab: sessions.activeTab!).background(splitChrome.terminal)
            }, "09b-split-grid", CGSize(width: 1400, height: 760), true)

        // A tab dragged over the grid's top right pane, on its right edge; and over a single
        // pane, on its bottom edge.
        if let tab = sessions.activeTab {
            let target = tab.layout.panes[2]
            render(
                window(app, sessions, dark: true, chrome: splitChrome) {
                    SessionPanesView(tab: tab, dropPreview: PaneDrop(pane: target, target: .edge(.right)))
                        .background(splitChrome.terminal)
                }, "09c-drop-zone-split", CGSize(width: 1400, height: 760), true)
        }
        if let single = sessions.orderedTabs.first(where: { !$0.layout.isSplit }) {
            render(
                window(app, sessions, dark: true, chrome: splitChrome) {
                    SessionPanesView(
                        tab: single, dropPreview: PaneDrop(pane: single.layout.focused, target: .edge(.down))
                    )
                    .background(splitChrome.terminal)
                }, "09d-drop-zone-single", CGSize(width: 1400, height: 760), true)
        }

        // A workspace whose third host was deleted: two panes open, with a note.
        if let workspace = sessions.workspaces.workspaces.first {
            let gone = WorkspaceTree.split(
                .vertical, ratio: 0.5, workspace.root, .leaf(WorkspacePane(hostId: "deleted-host")))
            if let tab = sessions.openSaved(SavedTab(title: workspace.name, root: gone), title: workspace.name) {
                tab.orderedPanes.forEach { $0.model.setPhaseForRendering(.running) }
                render(
                    window(app, sessions, dark: true, chrome: splitChrome) {
                        SessionPanesView(tab: tab).background(splitChrome.terminal)
                    }, "09e-workspace-note", CGSize(width: 1400, height: 760), true)
            }
        }

        // Teams: a personal vault, a team vault this account edits and one it only reads.
        // The vault list and the teams come from a fake; the items are real.
        sessions.strip.select(.vaults)
        let teamsFake = RenderTeams()
        var opsHost = HostRecord.draft()
        opsHost.label = "ops-db"
        opsHost.address = "192.0.2.80"
        opsHost.tags = ["debian"]
        let opsDb = try app.vault.save(opsHost)
        opsHost.id = nil
        opsHost.label = "ops-gateway"
        opsHost.address = "192.0.2.81"
        opsHost.tags = ["ubuntu"]
        let opsGateway = try app.vault.save(opsHost)
        for host in app.vault.hosts { teamsFake.itemVaults[host.itemId] = "p" }
        for group in app.vault.groups { teamsFake.itemVaults[group.itemId] = "p" }
        teamsFake.itemVaults[opsDb] = "ops"
        teamsFake.itemVaults[opsGateway] = "ops"
        // web-1 was shared with Ops.
        if var web = app.vault.hosts.first(where: { $0.label == "web-1" }) {
            web.extraJson = #"{"shared_copies":[{"vault_id":"ops","item_id":"x"}]}"#
            try app.vault.save(web)
        }
        app.vault.directory = teamsFake
        app.teams.backend = teamsFake
        app.teams.isSignedIn = { true }
        app.vault.reloadVaults()
        await app.teams.refresh()
        for dark in [true, false] {
            let suffix = dark ? "dark" : "light"
            try app.vault.selectVault("p")
            render(window(app, sessions, dark: dark) { MainView() }, "30-vaults-personal-shared-\(suffix)", size, dark)
            try app.vault.selectVault("ops")
            render(window(app, sessions, dark: dark) { MainView() }, "30b-vaults-team-\(suffix)", size, dark)
        }
        try app.vault.selectVault("audit")
        render(window(app, sessions, dark: true) { MainView() }, "30c-vaults-read-only", size, true)
        try app.vault.selectVault("p")
        app.teams.record(TeamSyncSummary(
            confirmed: 0, keysTaken: 0, rekeyed: 0, rotated: 0, removedVaults: 0,
            refused: ["t-ops: a member's key did not match their proof"]))
        render(window(app, sessions, dark: true) { MainView() }, "30d-team-refusal", size, true)
        app.teams.dismissRefusals()

        let teamPreview = TeamPreview(
            members: [
                TeamMemberRecord(accountId: "a1", email: "ann@example.com", role: .owner, pending: false, publicKey: "q2Xv7bPz0LmK4tR", verified: true),
                TeamMemberRecord(accountId: "a2", email: "you@example.com", role: .admin, pending: false, publicKey: "Zt8yHc1Wn5Qs3dE", verified: true),
                TeamMemberRecord(accountId: "a3", email: "bob@example.com", role: .member, pending: false, publicKey: "Lm0Pk9Vb2Xc7Ja1", verified: false),
                TeamMemberRecord(accountId: "a4", email: "cara@example.com", role: .readOnly, pending: true, publicKey: "", verified: false),
            ],
            invites: [TeamInviteRecord(id: "i1", email: "dan@example.com", role: .member, expiresAt: "2026-12-13T10:00:00Z")],
            issuedLink: "https://sync.example/team-invite#t-ops.Kq7XyZ0aBcDeFgHiJ.sEcReTfRaGmEnT")
        for dark in [true, false] {
            // The sheet's content in full: the sheet itself scrolls at 620pt.
            render(
                TeamsManagementView(selectedTeamId: "t-ops", preview: teamPreview)
                    .padding(20).frame(maxHeight: .infinity, alignment: .top).background(NK.Palette.app)
                    .environment(app).environment(sessions).environment(\.colorScheme, dark ? .dark : .light),
                "31-teams-\(dark ? "dark" : "light")", CGSize(width: 640, height: 1640), dark)
        }
        render(
            SettingsView(page: .teams).environment(app).environment(sessions).environment(\.colorScheme, .dark),
            "31b-settings-teams", CGSize(width: 980, height: 640), true)
        render(
            ShareHostSheet(hostId: app.vault.hosts.first { $0.label == "db" }!.itemId, initialTeamId: "t-ops")
                .environment(app).environment(sessions).environment(\.colorScheme, .dark),
            "32-share-host", CGSize(width: 520, height: 470), true)
        // A server without teams, and a local vault.
        teamsFake.unsupported = true
        await app.teams.refresh()
        render(
            TeamsSheet().environment(app).environment(sessions).environment(\.colorScheme, .dark),
            "31c-teams-unsupported", CGSize(width: 640, height: 620), true)
        app.teams.isSignedIn = { false }
        render(
            TeamsSheet().environment(app).environment(sessions).environment(\.colorScheme, .light),
            "31d-teams-signed-out", CGSize(width: 640, height: 620), false)

        // Multiplayer: the choices before sharing, a live share with two viewers, and Join.
        app.teams.isSignedIn = { true }
        app.multiplayer.backend = teamsFake
        teamsFake.unsupported = false
        await app.teams.refresh()
        if let pane = sessions.orderedTabs.first(where: { !$0.terminal.model.isLocal })?.terminal {
            pane.model.setPhaseForRendering(.running)
            let paneId = pane.model.id
            var options = ShareSettings()
            options.typing = .chosen
            options.grants = [TerminalShareGrant(accountId: "a3", canType: true)]
            render(
                VStack {
                    ShareOptionsForm(
                        settings: .constant(options),
                        members: [
                            TeamMemberRecord(accountId: "a1", email: "ann@example.com", role: .owner, pending: false, publicKey: "", verified: true),
                            TeamMemberRecord(accountId: "a3", email: "bob@example.com", role: .member, pending: false, publicKey: "", verified: true),
                        ]
                    )
                    .padding(20)
                    Spacer(minLength: 0)
                }
                .background(NK.Palette.app)
                .environment(app).environment(sessions).environment(\.colorScheme, .dark),
                "33-share-session-options", CGSize(width: 560, height: 760), true)
            render(
                ShareSessionSheet(paneId: paneId)
                    .environment(app).environment(sessions).environment(\.colorScheme, .light),
                "33b-share-session-sheet", CGSize(width: 560, height: 640), false)
            let share = sessions.startSharing(paneId: paneId, settings: ShareSettings(allowLink: true, expiry: .oneHour, typing: .chosen))
            for _ in 0..<100 where share?.isLive != true { try? await Task.sleep(for: .milliseconds(10)) }
            share?.handle(.presence([
                ParticipantRecord(id: "owner", isOwner: true, accountId: "me", email: "you@example.com", canType: true),
                ParticipantRecord(id: "p1", isOwner: false, accountId: "a1", email: "ann@example.com", canType: true),
                ParticipantRecord(id: "p2", isOwner: false, accountId: "a3", email: "bob@example.com", canType: false),
            ]))
            for dark in [true, false] {
                render(
                    ShareSessionSheet(paneId: paneId)
                        .frame(maxHeight: .infinity, alignment: .top).background(NK.Palette.app)
                        .environment(app).environment(sessions).environment(\.colorScheme, dark ? .dark : .light),
                    "33c-share-session-live-\(dark ? "dark" : "light")", CGSize(width: 560, height: 640), dark)
            }
            let theme = TerminalTheme.named("netkitty-dark")!
            render(
                window(app, sessions, dark: true, chrome: Chrome(ChromePalette.derive(from: theme))) { Color.black },
                "33d-shared-tab", CGSize(width: 1400, height: 120), true)
            share?.stop()
        }
        render(
            JoinSessionSheet(previewOffered: [
                OfferedTerminalShare(id: "s9", ownerAccountId: "a1", isOwner: false, canType: false, ownerOnline: true, expiresAt: "")
            ])
            .environment(app).environment(sessions).environment(\.colorScheme, .dark),
            "34-join-session", CGSize(width: 520, height: 360), true)
        app.teams.isSignedIn = { false }

        print("rendered to \(out.path)")

        func render<V: View>(_ view: V, _ name: String, _ size: CGSize, _ dark: Bool) {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            NSAppearance.current = NSApp.appearance
            let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
            renderer.scale = 2
            guard let image = renderer.cgImage else { return print("failed: \(name)") }
            let bitmap = NSBitmapImageRep(cgImage: image)
            let png = bitmap.representation(using: .png, properties: [:])!
            try? png.write(to: out.appendingPathComponent("\(name).png"))
        }
    }

    /// A stand-in for the window: the tab bar where the title bar is, then the content.
    @MainActor
    static func window<Content: View>(
        _ app: AppModel, _ sessions: SessionManager, dark: Bool, chrome: Chrome = .ui,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach([Color.red, .yellow, .green], id: \.self) {
                        Circle().fill($0.opacity(0.85)).frame(width: 12, height: 12)
                    }
                }
                .frame(width: 70)
                TabBarView(onNewTab: {})
                // The window's toolbar buttons: the side panel's in a terminal tab, then Lock.
                if chrome != .ui, sessions.activeTab?.isLive == true {
                    Button {} label: { Image(systemName: "sidebar.right") }
                        .buttonStyle(ChromeIconButtonStyle(isActive: sessions.sidePanel != nil))
                }
                Image(systemName: "lock").foregroundStyle(chrome.secondaryText).padding(.trailing, 12)
            }
            .frame(height: 40)
            .background(chrome.background)
            content()
        }
        .environment(app)
        .environment(sessions)
        .environment(\.chrome, chrome)
        .environment(\.colorScheme, dark ? .dark : .light)
    }

    @MainActor
    static func seed(_ app: AppModel) throws {
        var identity = IdentityRecord.draft()
        identity.label = "deploy"
        identity.username = "deploy"
        let deploy = try app.vault.save(identity)
        identity.label = "root"
        identity.username = "root"
        identity.id = nil
        let root = try app.vault.save(identity)
        try app.vault.generateKey(label: "MacBook")
        try app.vault.generateKey(label: "CI deploy")
        // A throwaway test key with an expired certificate, from NetKittyTests/Fixtures.swift.
        let certified = try app.vault.importKey(
            label: "Bastion cert", privateOpenssh: RenderFixtures.key, passphrase: nil)
        try app.vault.setCertificate(keyId: certified, certificateOpenssh: RenderFixtures.expiredCertificate)

        func group(_ name: String, parent: String? = nil) throws -> String {
            var record = GroupRecord.draft(parentId: parent)
            record.name = name
            record.defaultIdentityId = deploy
            return try app.vault.save(record)
        }
        let prod = try group("Production")
        let eu = try group("EU", parent: prod)
        let staging = try group("Staging")
        _ = try group("Home lab")

        var n = 10
        func host(_ label: String, group: String?, tags: [String], identity: String? = nil) throws {
            n += 1
            var record = HostRecord.draft(groupId: group)
            record.label = label
            record.address = "192.0.2.\(n)"
            record.tags = tags
            record.identityId = identity
            try app.vault.save(record)
        }
        try host("web-1", group: nil, tags: ["ubuntu", "nginx"], identity: root)
        try host("db", group: nil, tags: ["debian", "postgres"], identity: root)
        try host("edge", group: nil, tags: ["alpine"], identity: deploy)
        try host("build-runner", group: nil, tags: ["ubuntu", "ci"], identity: deploy)
        try host("arch workstation", group: nil, tags: ["arch"], identity: root)
        try host("bastion", group: nil, tags: ["debian"], identity: deploy)
        try host("mail", group: nil, tags: ["centos"], identity: root)
        try host("nas", group: nil, tags: ["freebsd"], identity: root)
        try host("api-eu-1", group: eu, tags: ["ubuntu"])
        try host("api-eu-2", group: eu, tags: ["ubuntu"])
        try host("web-staging", group: staging, tags: ["ubuntu"])
        try host("web-prod", group: prod, tags: ["ubuntu"])

        // A saved serial console. Saving opens nothing.
        var console = SerialHostRecord(id: nil, label: "Switch console", path: "/dev/cu.usbserial-1410", baudRate: 115_200)
        console.localEcho = true
        try app.vault.save(console)

        // A Telnet switch on its own port, and a Mosh host with its own mosh-server.
        do {
            var telnet = HostRecord.draft()
            telnet.label = "core-switch"
            telnet.address = "192.0.2.40"
            telnet.tags = ["cisco"]
            telnet.hostProtocol = .telnet
            telnet.telnetPort = 2323
            try app.vault.save(telnet)
            var mosh = HostRecord.draft()
            mosh.label = "dev-box"
            mosh.address = "192.0.2.41"
            mosh.tags = ["ubuntu"]
            mosh.identityId = deploy
            mosh.hostProtocol = .mosh
            mosh.moshServer = "/opt/homebrew/bin/mosh-server"
            try app.vault.save(mosh)
        }

        // A host behind two jump hosts and a proxy, with its own environment and charset.
        if let bastion = app.vault.hosts.first(where: { $0.label == "bastion" }),
            let db = app.vault.hosts.first(where: { $0.label == "db" })
        {
            var record = HostRecord.draft(groupId: eu)
            record.label = "app-internal"
            record.address = "10.20.0.7"
            record.identityId = deploy
            record.jumpHostIds = [bastion.itemId, db.itemId]
            record.agentForwarding = true
            record.proxy = HostProxyRecord(kind: "socks5", host: "proxy.example", port: 1080, username: "ops", password: nil)
            record.env = [HostEnvVar(name: "LANG", value: "ru_RU.KOI8-R"), HostEnvVar(name: "LC_PROJECT", value: "billing")]
            record.charset = "KOI8-R"
            record.backspace = "ctrl_h"
            try app.vault.save(record)
        }

        if let db = app.vault.hosts.first(where: { $0.label == "db" }) {
            var rule = PortForwardRecord.draft(hostId: db.itemId)
            rule.label = "Postgres"
            rule.bindPort = 15432
            rule.destAddress = "127.0.0.1"
            rule.destPort = 5432
            try app.vault.save(rule)
            var socks = PortForwardRecord.draft(hostId: db.itemId)
            socks.label = "SOCKS via db"
            socks.kind = "dynamic"
            socks.bindPort = 1080
            try app.vault.save(socks)
        }
        try app.vault.replaceKnownHost(PresentedHostKey(
            host: "192.0.2.11", port: 22, algorithm: "ssh-ed25519", publicKey: "AAAAC3NzaC1lZDI1NTE5AAAAIExample",
            fingerprintSha256: "SHA256:q3Xc2pVu9k1Lr7mN0bT4yH6sDfG8aZeW5"))

        for (label, script, tags) in [
            ("Disk usage", "df -h", ["ops"]),
            ("Restart nginx", "sudo systemctl restart nginx\nsudo systemctl status nginx", ["web"]),
            ("Tail syslog", "sudo journalctl -f -n 100", []),
        ] {
            var snippet = SnippetRecord.draft()
            snippet.label = label
            snippet.package = label == "Disk usage" ? nil : "Web"
            snippet.script = script
            snippet.tags = tags
            if label == "Restart nginx" {
                snippet.targetHostIds = app.vault.hosts.filter { ["web-1", "web-prod"].contains($0.label) }.map(\.itemId)
            }
            try app.vault.save(snippet)
        }
    }
}

/// A server for renders: lists a few files in its home, and does nothing else.
final class RenderSftp: SftpSessionProtocol, @unchecked Sendable {
    let home: String

    init(home: String) { self.home = home }

    func canonicalize(path: String) async throws -> String { home }

    func list(path: String) async throws -> [RemoteEntry] {
        let items: [(String, RemoteEntryKind, UInt64?)] = [
            ("daily", .directory, nil), ("weekly", .directory, nil),
            ("billing-2026-12-01.dump", .file, 734_003_200), ("billing-2026-12-02.dump", .file, 741_351_424),
            ("restore.sh", .file, 2_048), (".pgpass", .file, 64),
        ]
        return items.map { name, kind, size in
            RemoteEntry(
                name: name, path: RemotePath.join(path, name), kind: kind, size: size,
                permissions: kind == .directory ? 0o755 : 0o640, modifiedSecs: 1_796_000_000,
                unsafeName: false)
        }
    }

    func stat(path: String) async throws -> RemoteEntry {
        RemoteEntry(
            name: "x", path: path, kind: .directory, size: nil, permissions: nil, modifiedSecs: nil,
            unsafeName: false)
    }
    func mkdir(path: String) async throws {}
    func rename(from: String, to: String) async throws {}
    func delete(path: String) async throws {}
    func chmod(path: String, mode: UInt32) async throws {}
    func close() async throws {}
    func upload(localPath: String, remotePath: String, delegate: TransferDelegate?, cancel: CancelHandle?) async throws -> UInt64 { 0 }
    func download(remotePath: String, localPath: String, delegate: TransferDelegate?, cancel: CancelHandle?) async throws -> UInt64 { 0 }
}

/// A throwaway test key and its expired certificate, copied from NetKittyTests/Fixtures.swift.
/// They sign in nowhere.
enum RenderFixtures {
    static let key = """
        -----BEGIN OPENSSH PRIVATE KEY-----
        b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
        QyNTUxOQAAACD3f31zqY7Bcm3O25N/KHQmH4FugZg2AGmi4Cy42GfOzgAAAJBm/+2nZv/t
        pwAAAAtzc2gtZWQyNTUxOQAAACD3f31zqY7Bcm3O25N/KHQmH4FugZg2AGmi4Cy42GfOzg
        AAAEBNa3cwB2CLDIWtVsWQGLakirNGYSXEb39A1qwMUGqhtPd/fXOpjsFybc7bk38odCYf
        gW6BmDYAaaLgLLjYZ87OAAAAB2ZpeHR1cmUBAgMEBQY=
        -----END OPENSSH PRIVATE KEY-----
        """

    static let expiredCertificate = "ssh-ed25519-cert-v01@openssh.com AAAAIHNzaC1lZDI1NTE5LWNlcnQtdjAxQG9wZW5zc2guY29tAAAAIM5wBOi9+sWAemaKoYp2dqlUlCGm83VfnC3xWcHlxVBAAAAAIPd/fXOpjsFybc7bk38odCYfgW6BmDYAaaLgLLjYZ87OAAAAAAAAAAcAAAABAAAACmZpeHR1cmUtaWQAAAASAAAABmRlcGxveQAAAARyb290AAAAAF4LttAAAAAAXjSVUAAAAAAAAACCAAAAFXBlcm1pdC1YMTEtZm9yd2FyZGluZwAAAAAAAAAXcGVybWl0LWFnZW50LWZvcndhcmRpbmcAAAAAAAAAFnBlcm1pdC1wb3J0LWZvcndhcmRpbmcAAAAAAAAACnBlcm1pdC1wdHkAAAAAAAAADnBlcm1pdC11c2VyLXJjAAAAAAAAAAAAAAAzAAAAC3NzaC1lZDI1NTE5AAAAIDo7A4Jn9OnFCyOHKh1XUAliYpNvU5B+36c2r5H6nrpXAAAAUwAAAAtzc2gtZWQyNTUxOQAAAECmdy1AnR4ucFGA/UUVfkKJjduJJxrxgadgS56k04oKduznwB8KvoKzEXYb1zA1uBFoYeMrYTOmu7Q5G6RnwmkA fixture"

    static let hostKeyA = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGp4yrtFmF7fCm0sMbvD0YptRq4SRgVEYp3LB+mEzFLE"
    static let hostKeyB = "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBFwbHshiDqvkcAoC6amrosqXPwNnXoOImQW8OsKozJ6WnXb3yhM0ONc8lAbljrAV2iA3eeVbGOA5WtNi0UxlSNk="

    static let foreverCertificate = "ssh-ed25519-cert-v01@openssh.com AAAAIHNzaC1lZDI1NTE5LWNlcnQtdjAxQG9wZW5zc2guY29tAAAAIDaLBIdQLDk61Qb0SX81Sy3DMC/eGrLlmxMZmewZhtJCAAAAIPd/fXOpjsFybc7bk38odCYfgW6BmDYAaaLgLLjYZ87OAAAAAAAAAAgAAAABAAAACmZpeHR1cmUtaWQAAAAAAAAAAAAAAAD//////////wAAAAAAAACCAAAAFXBlcm1pdC1YMTEtZm9yd2FyZGluZwAAAAAAAAAXcGVybWl0LWFnZW50LWZvcndhcmRpbmcAAAAAAAAAFnBlcm1pdC1wb3J0LWZvcndhcmRpbmcAAAAAAAAACnBlcm1pdC1wdHkAAAAAAAAADnBlcm1pdC11c2VyLXJjAAAAAAAAAAAAAAAzAAAAC3NzaC1lZDI1NTE5AAAAIDo7A4Jn9OnFCyOHKh1XUAliYpNvU5B+36c2r5H6nrpXAAAAUwAAAAtzc2gtZWQyNTUxOQAAAEA7WNGK4YsM798pAQFwx5d/9aHsepf0wTzdFW+B6RYPeTjY6VSZGlwj0xsPcN79n7me4LEKwaerBk//KdPqsLwH fixture"
}

/// A PuTTY export for the Import Hosts render: one host already in the seed vault, a
/// telnet switch and a serial console.
let snapPuttyExport = #"""
    Windows Registry Editor Version 5.00

    [HKEY_CURRENT_USER\Software\SimonTatham\PuTTY\Sessions\web-1]
    "HostName"="192.0.2.11"
    "PortNumber"=dword:00000016
    "UserName"="root"

    [HKEY_CURRENT_USER\Software\SimonTatham\PuTTY\Sessions\Build%20box]
    "HostName"="build.example.com"
    "PortNumber"=dword:00000016
    "UserName"="ci"
    "PublicKeyFile"="C:\\Users\\me\\.ssh\\ci.ppk"

    [HKEY_CURRENT_USER\Software\SimonTatham\PuTTY\Sessions\Staging%20API]
    "HostName"="deploy@203.0.113.40"
    "PortNumber"=dword:000008ae

    [HKEY_CURRENT_USER\Software\SimonTatham\PuTTY\Sessions\Core%20switch]
    "HostName"="192.0.2.1"
    "Protocol"="telnet"
    "PortNumber"=dword:00000017

    [HKEY_CURRENT_USER\Software\SimonTatham\PuTTY\Sessions\UPS%20console]
    "Protocol"="serial"
    "SerialLine"="COM3"
    "SerialSpeed"=dword:00002580
    """#

/// Cloud Import never reaches a network in the render script.
struct SnapNoNetwork: HTTPClient {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        throw CloudError.network(host: request.url?.host ?? "", reason: "the render script has no network")
    }
}

@MainActor
func snapCloudModel() -> CloudImportModel {
    let model = CloudImportModel(
        store: CloudAccountStore(defaults: MemoryPreferences(), secrets: MemorySecretStore()), client: SnapNoNetwork())
    var digitalOcean = CloudAccountForm()
    digitalOcean.provider = .digitalOcean
    digitalOcean.name = "Side projects"
    digitalOcean.token = "example"
    model.add(digitalOcean)
    var aws = CloudAccountForm()
    aws.name = "Production"
    aws.accessKeyId = "AKIDEXAMPLE"
    aws.secretAccessKey = "example"
    aws.regions = "eu-west-1, us-east-1"
    model.add(aws)
    model.showForRendering(
        [
            CloudInstance(id: "i-0a1", name: "api-eu-1", region: "eu-west-1", publicAddress: "203.0.113.21",
                          privateAddress: "10.0.1.21", state: "running", username: "ubuntu", keyName: "deploy",
                          image: "ubuntu/images/hvm-ssd/ubuntu-noble-24.04-amd64-server"),
            CloudInstance(id: "i-0a2", name: "api-eu-2", region: "eu-west-1", publicAddress: "203.0.113.22",
                          privateAddress: "10.0.1.22", state: "running", username: "ubuntu", keyName: "deploy",
                          image: "ubuntu/images/hvm-ssd/ubuntu-noble-24.04-amd64-server"),
            CloudInstance(id: "i-0b1", name: "batch", region: "eu-west-1", publicAddress: nil,
                          privateAddress: "10.0.2.5", state: "stopped", username: "ec2-user", keyName: nil,
                          image: "al2023-ami-2023.6-kernel-6.1-x86_64"),
            CloudInstance(id: "i-0c1", name: "", region: "us-east-1", publicAddress: "198.51.100.40",
                          privateAddress: "172.31.4.9", state: "running", username: nil, keyName: nil,
                          image: "my-golden-image"),
            CloudInstance(id: "i-0d1", name: "ad-1", region: "us-east-1", publicAddress: "198.51.100.41",
                          privateAddress: "172.31.4.10", state: "running", username: nil, keyName: nil,
                          image: "Windows_Server-2022", isWindows: true),
        ],
        imported: ["i-0a1"], status: "Updated 1 address.")
    return model
}

/// Teams for renders: three vaults and three teams, from memory.
final class RenderTeams: TeamsBackend, @unchecked Sendable {
    var itemVaults: [String: String] = [:]
    var defaultVault: String?
    var unsupported = false

    func listVaults() throws -> [VaultRecord] {
        [
            VaultRecord(id: "p", name: nil, role: "owner", writable: true, isDefault: defaultVault == nil),
            VaultRecord(id: "ops", name: "Ops", role: "editor", writable: true, isDefault: defaultVault == "ops"),
            VaultRecord(id: "audit", name: "Audit", role: "viewer", writable: false, isDefault: false),
        ]
    }

    func setDefaultVault(vaultId: String?) throws { defaultVault = vaultId }
    func itemVault(itemId: String) throws -> String? { itemVaults[itemId] }

    func listTeams() async throws -> [TeamRecord] {
        if unsupported { throw CoreError.Server(status: 404, code: "not_found", message: "not found", retryAfterSecs: nil) }
        return [
            TeamRecord(id: "t-ops", vaultId: "ops", name: "Ops", role: .admin, pending: false, keyEpoch: 3, rotationDue: false),
            TeamRecord(id: "t-audit", vaultId: "audit", name: "Audit", role: .readOnly, pending: false, keyEpoch: 1, rotationDue: false),
            TeamRecord(id: "t-new", vaultId: "new", name: nil, role: .member, pending: true, keyEpoch: 0, rotationDue: false),
        ]
    }

    func createTeam(name: String) async throws -> TeamRecord { throw CoreError.Cancelled }
    func inviteToTeam(teamId: String, email: String, role: TeamRoleKind) async throws -> String { "" }
    func acceptTeamInvite(link: String) async throws -> String { "" }
    func listTeamMembers(teamId: String) async throws -> [TeamMemberRecord] { [] }
    func listTeamInvites(teamId: String) async throws -> [TeamInviteRecord] { [] }
    func revokeTeamInvite(teamId: String, inviteId: String) async throws {}
    func setTeamRole(teamId: String, accountId: String, role: TeamRoleKind) async throws {}
    func removeTeamMember(teamId: String, accountId: String) async throws -> UInt64 { 0 }
    func leaveTeam(teamId: String) async throws {}
    func deleteTeam(teamId: String) async throws {}
    func syncTeams() async throws -> TeamSyncSummary {
        TeamSyncSummary(confirmed: 0, keysTaken: 0, rekeyed: 0, rotated: 0, removedVaults: 0, refused: [])
    }
    func shareHost(hostId: String, teamId: String, withCredentials: Bool) async throws -> SharedHostRecord {
        throw CoreError.Cancelled
    }
    func startShare(options: TerminalShareOptions, delegate: MultiplayerDelegate) async throws -> MultiplayerSessionProtocol {
        RenderShareSession()
    }
    func joinShare(link: String, delegate: MultiplayerDelegate) async throws -> MultiplayerSessionProtocol {
        throw CoreError.Cancelled
    }
    func joinShare(shareId: String, delegate: MultiplayerDelegate) async throws -> MultiplayerSessionProtocol {
        throw CoreError.Cancelled
    }
    func listTerminalShares() async throws -> [OfferedTerminalShare] { [] }
}

/// A share for renders: a link, and nothing goes anywhere.
final class RenderShareSession: MultiplayerSessionProtocol, @unchecked Sendable {
    func allowInput(allow: Bool) {}
    func isOwner() -> Bool { true }
    func kick(participantId: String) {}
    func link() -> String? { "https://sync.example/terminal-share#7c1e9a.Jn4Lq0ZsXwV2.k3YtR8uEiOpA" }
    func resize(cols: UInt16, rows: UInt16) {}
    func sendInput(bytes: Data) {}
    func sendOutput(bytes: Data) {}
    func setCanType(participantId: String, canType: Bool) {}
    func shareId() -> String { "7c1e9a" }
    func stop() {}
}
