import AppKit
import SwiftUI

/// What the right-hand inspector shows. New items are drafts until they are valid, and a
/// draft nobody filled in disappears when the inspector closes, as in Termius.
enum Inspected: Identifiable {
    case host(HostRecord, username: String? = nil, connectWhenSaved: Bool = false)
    case group(GroupRecord)

    /// The saved item being edited, for highlighting its card. `nil` for a new draft.
    var itemId: String? {
        switch self {
        case .host(let record, _, _): record.id
        case .group(let record): record.id
        }
    }

    var isNewHost: Bool {
        if case .host(let record, _, _) = self { return record.id == nil }
        return false
    }

    var id: String {
        switch self {
        case .host(let record, _, _): "host:" + (record.id ?? "new")
        case .group(let record): "group:" + (record.id ?? "new")
        }
    }
}

// MARK: Building blocks

/// The inspector frame: a title row, scrolling sections, and an optional pinned button.
struct InspectorPanel<Content: View, Footer: View, Menu: View>: View {
    let title: String
    let onClose: () -> Void
    /// A draft has nothing to act on yet, so its ⋯ menu is left out rather than shown empty.
    var showsMenu = true
    @ViewBuilder var menu: Menu
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: NK.space.xs) {
                Text(verbatim: title)
                    .font(NK.Fonts.title)
                    .foregroundStyle(NK.Palette.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if showsMenu {
                    SwiftUI.Menu {
                        menu
                    } label: {
                        Label("More", systemImage: "ellipsis").labelStyle(.iconOnly)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 28)
                    .accessibilityIdentifier("inspectorMore")
                }
                Button(action: onClose) {
                    Image(systemName: "arrow.right.to.line")
                }
                .buttonStyle(NKIconButtonStyle())
                .help("Close")
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("closeInspector")
            }
            .padding(.horizontal, NK.space.lg)
            .frame(height: 52)
            Divider().overlay(NK.Palette.subtleBorder)
            NKScrollView {
                VStack(spacing: NK.space.md) {
                    content
                }
                .padding(.horizontal, NK.space.lg)
                .padding(.vertical, NK.space.lg)
            }
            Divider().overlay(NK.Palette.subtleBorder)
            footer
                .padding(NK.space.lg)
        }
        .frame(width: NK.size.inspectorWidth)
        .frame(maxHeight: .infinity)
        .background(NK.Palette.app)
    }
}

/// A rounded card holding a group of fields.
struct InspectorSection<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: NK.space.sm) {
            if let title {
                Text(verbatim: title)
                    .font(NK.Fonts.bodyMedium)
                    .foregroundStyle(NK.Palette.text)
            }
            content
        }
        .padding(NK.space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: NK.radius.lg).fill(NK.Palette.surface))
    }
}

/// A field with no label: an icon and a placeholder inside, 34pt, as Termius draws them.
struct NKField: View {
    var symbol: String? = nil
    let prompt: String
    @Binding var text: String
    var secure = false
    var identifier: String?
    @State private var revealed = false

    var body: some View {
        HStack(spacing: NK.space.sm) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(NK.Palette.tertiaryText)
                    .frame(width: 16)
            }
            Group {
                if secure && !revealed {
                    SecureField(prompt, text: $text)
                } else {
                    TextField(prompt, text: $text)
                }
            }
            .textFieldStyle(.plain)
            .font(NK.Fonts.body)
            .autocorrectionDisabled()
            .accessibilityIdentifier(identifier ?? prompt)
            if secure {
                Button {
                    revealed.toggle()
                } label: {
                    Image(systemName: revealed ? "eye.slash" : "eye")
                }
                .buttonStyle(.plain)
                .foregroundStyle(NK.Palette.tertiaryText)
                .help(revealed ? "Hide" : "Show")
            }
        }
        .padding(.horizontal, NK.space.sm)
        .frame(height: NK.size.field)
        .background(
            RoundedRectangle(cornerRadius: NK.radius.md).strokeBorder(NK.Palette.border)
        )
    }
}

/// A menu that looks like an `NKField`, for picking a group, identity or key.
struct NKPickerField<Value: Hashable>: View {
    let symbol: String
    let prompt: String
    @Binding var selection: Value?
    let options: [(Value, String)]
    /// The menu item that clears the choice.
    var noneTitle = "None"
    /// The name shown above a chosen value: the prompt by default, none when empty (a
    /// card's title already names the field).
    var label: String? = nil
    /// Set when no choice is itself a setting, such as the system font: it then reads as a
    /// value rather than as a prompt.
    var noneIsChoice = false

    private var current: String? {
        options.first { $0.0 == selection }?.1
    }

    /// A chosen value keeps its field's name above it, as the text fields do.
    var body: some View {
        let title = label ?? prompt.replacingOccurrences(of: " *", with: "")
        FilledLabel(title: title, filled: current != nil && !title.isEmpty) { menu }
    }

    private var accessibilityName: String {
        label.flatMap { $0.isEmpty ? nil : $0 } ?? prompt.replacingOccurrences(of: " *", with: "")
    }

    private var menu: some View {
        Menu {
            Button(noneTitle) { selection = nil }
            Divider()
            ForEach(options, id: \.0) { option in
                Button(option.1) { selection = option.0 }
            }
        } label: {
            HStack(spacing: NK.space.sm) {
                // A Label, not a bare Image: the menu button takes its title from it, so it
                // reads the field's name rather than the symbol's.
                Label(accessibilityName, systemImage: symbol)
                    .labelStyle(.iconOnly)
                    .font(.system(size: 12))
                    .foregroundStyle(NK.Palette.tertiaryText)
                    .frame(width: 16)
                Text(verbatim: current ?? (noneIsChoice ? noneTitle : prompt))
                    .font(NK.Fonts.body)
                    .foregroundStyle(current == nil && !noneIsChoice ? NK.Palette.tertiaryText : NK.Palette.text)
                Spacer()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10))
                    .foregroundStyle(NK.Palette.tertiaryText)
            }
            .padding(.horizontal, NK.space.sm)
            .frame(height: NK.size.field)
            .background(
                RoundedRectangle(cornerRadius: NK.radius.md).strokeBorder(NK.Palette.border)
            )
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .accessibilityLabel(accessibilityName)
        .accessibilityValue(current ?? noneTitle)
        .accessibilityIdentifier("picker." + accessibilityName)
    }
}

/// Tags as chips, with a field to add one.
struct NKTagField: View {
    @Binding var tags: [String]
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: NK.space.xs) {
            if !tags.isEmpty {
                FlowLayout(spacing: 4) {
                    ForEach(tags, id: \.self) { tag in
                        HStack(spacing: 3) {
                            Text(verbatim: tag).font(NK.Fonts.caption)
                            Button {
                                tags.removeAll { $0 == tag }
                            } label: {
                                Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                            }
                            .buttonStyle(.plain)
                        }
                        .foregroundStyle(NK.Palette.text)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(NK.Palette.accentSoft))
                    }
                }
            }
            NKField(symbol: "tag", prompt: "Add a tag and press Return", text: $draft, identifier: "hostTags")
                .onSubmit(add)
        }
    }

    private func add() {
        let tag = draft.trimmingCharacters(in: .whitespaces)
        if !tag.isEmpty, !tags.contains(tag) { tags.append(tag) }
        draft = ""
    }
}

/// Lays chips out left to right, wrapping onto new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 300
        var x: CGFloat = 0
        var y: CGFloat = 0
        var line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 {
                x = 0
                y += line + spacing
                line = 0
            }
            x += size.width + spacing
            line = max(line, size.height)
        }
        return CGSize(width: width, height: y + line)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        var x = bounds.minX
        var y = bounds.minY
        var line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += line + spacing
                line = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}

// MARK: Host

/// Host Details. Every change saves itself once the host has an address and a port; there
/// is no Save button. Username and password typed here go into an identity made for this
/// host, since credentials live in identities.
struct HostInspector: View {
    let onClose: () -> Void
    /// Called when a new host is first written, so that its card takes the draft's place.
    var onSaved: (HostRecord) -> Void = { _ in }
    @Environment(AppModel.self) private var app
    @Environment(SessionManager.self) private var sessions
    @State private var record: HostRecord
    @State private var port: String
    @State private var keepalive: String
    /// The Telnet port as typed; the SSH one is `port`.
    @State private var telnetPort: String
    /// Looked up once per inspector: whether Mosh can run on this Mac.
    @State private var moshClient = MoshClientStatus.detect()
    @State private var username: String
    @State private var password = ""
    @State private var keyId: String?
    /// The proxy and the environment as typed: a half-typed proxy or a bad variable name
    /// waits here rather than reaching the host.
    @State private var proxy: ProxyForm
    @State private var envRows: [EnvVarRow]
    @State private var showMore = false
    @State private var error: String?
    @State private var pendingSave: Task<Void, Never>?
    @State private var confirmDelete = false
    @State private var connected = false
    /// Set while new credentials are typed over an identity the host already has. The
    /// identity stays until a username is typed, so nothing is lost by looking.
    @State private var replacingCredentials = false
    private let connectWhenSaved: Bool

    init(
        record: HostRecord, username: String?, connectWhenSaved: Bool, showMore: Bool = false,
        onSaved: @escaping (HostRecord) -> Void = { _ in },
        onClose: @escaping () -> Void
    ) {
        self.onClose = onClose
        self.onSaved = onSaved
        self.connectWhenSaved = connectWhenSaved
        _showMore = State(initialValue: showMore)
        _record = State(initialValue: record)
        _port = State(initialValue: String(record.port))
        _keepalive = State(initialValue: record.keepaliveSecs.map(String.init) ?? "")
        _telnetPort = State(initialValue: String(record.effectiveTelnetPort))
        _proxy = State(initialValue: ProxyForm(record.proxy))
        _envRows = State(initialValue: record.env.map(EnvVarRow.init))
        _username = State(initialValue: username ?? "")
    }

    private var ownIdentity: IdentityRecord? { app.vault.identity(record.identityId) }
    private var inherited: IdentityRecord? {
        record.identityId == nil ? app.vault.resolvedIdentity(for: record) : nil
    }

    private var parsedPort: UInt16? { UInt16(port).flatMap { $0 > 0 ? $0 : nil } }
    private var parsedTelnetPort: UInt16? { UInt16(telnetPort).flatMap { $0 > 0 ? $0 : nil } }
    private var proto: HostProtocol { record.hostProtocol }

    private var isValid: Bool {
        !record.address.trimmingCharacters(in: .whitespaces).isEmpty && parsedPort != nil
            && (keepalive.isEmpty || UInt32(keepalive) != nil)
            && (proto != .telnet || parsedTelnetPort != nil)
    }

    /// Connect works as soon as the draft is valid and someone can sign in; connecting
    /// saves it first. Telnet signs in at the server's own prompt.
    private var canConnect: Bool {
        isValid && (!proto.usesCredentials || ownIdentity != nil || inherited != nil
            || !username.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    var body: some View {
        InspectorPanel(title: record.id == nil ? "New Host" : "Host Details", onClose: close, showsMenu: record.id != nil) {
            Button("Connect") { connect() }.disabled(!canConnect)
            Button("Open in SFTP") { record.id.map { sessions.openFiles(hostId: $0) } }
                .disabled(record.id == nil || !proto.hasSsh)
            Divider()
            Button("Duplicate", action: duplicate)
                .disabled(record.id == nil || !isValid)
            ShareHostMenuItem(host: record)
            Button("Copy Address") {
                NSPasteboard.general.clearContents()
                // As the card's menu copies it: the port only when it is not 22.
                let address = record.address.trimmingCharacters(in: .whitespaces)
                let port = parsedPort ?? record.port
                NSPasteboard.general.setString(port == 22 ? address : "\(address):\(port)", forType: .string)
            }
            .disabled(record.address.trimmingCharacters(in: .whitespaces).isEmpty)
            Divider()
            Button("Remove Host", role: .destructive) { confirmDelete = true }
                .disabled(record.id == nil || record.readOnly)
        } content: {
            if record.readOnly {
                Label("A newer NetKitty wrote this host. Update to edit it.", systemImage: "lock")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
            }
            Group {
            InspectorSection(title: "Address") {
                HStack(spacing: NK.space.sm) {
                    // A new host with no OS to tell yet has the server badge its draft card has.
                    if record.id == nil, HostOS.guess(label: record.label, tags: record.tags) == .generic {
                        SymbolBadge(symbol: "server.rack", size: NK.size.field)
                    } else {
                        OSBadge(hostLabel: record.label, tags: record.tags, size: NK.size.field)
                    }
                    NKField(prompt: "IP or Hostname", text: $record.address, identifier: "hostAddress")
                }
            }
            InspectorSection(title: "General") {
                FilledLabel(title: "Label", filled: !record.label.isEmpty) {
                    NKField(prompt: "Label", text: $record.label, identifier: "hostLabel")
                }
                NKPickerField(
                    symbol: "square.grid.2x2", prompt: "Parent Group", selection: $record.groupId,
                    options: app.vault.groups.map { ($0.itemId, $0.name) })
                NKTagField(tags: $record.tags)
                BackspacePicker(stored: $record.backspace)
            }
            // The protocol, its port, its credentials and the extra settings share one card,
            // as in Termius.
            InspectorSection {
                ProtocolPicker(selection: $record.hostProtocol)
                if proto == .telnet {
                    PortRow(title: "Telnet on", placeholder: "23", text: $telnetPort, valid: parsedTelnetPort != nil, identifier: "hostTelnetPort")
                    Text("Telnet sends everything unencrypted, passwords too. Sign in at the server’s own prompt.")
                        .font(NK.Fonts.caption)
                        .foregroundStyle(NK.Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("telnetNote")
                } else {
                    PortRow(title: "SSH on", placeholder: "22", text: $port, valid: parsedPort != nil, identifier: "hostPort")
                }
                if proto == .mosh {
                    MoshClientLine(status: moshClient)
                }
                if proto.usesCredentials {
                    Divider().overlay(NK.Palette.subtleBorder).padding(.vertical, 2)
                    credentials
                }
                if showMore && proto == .telnet {
                    Divider().overlay(NK.Palette.subtleBorder).padding(.vertical, 2)
                    NKPickerField(
                        symbol: "curlybraces", prompt: "Startup snippet",
                        selection: $record.startupSnippetId,
                        options: app.vault.snippets.map { ($0.itemId, $0.label.isEmpty ? SnippetText.preview($0.script, limit: 40) : $0.label) })
                        .help("Typed into every new session on this host")
                    ProxyEditor(form: $proxy)
                    CharsetPicker(charset: $record.charset)
                    HostThemePicker(themeId: $record.terminalThemeId)
                    HostSessionLogPicker(logging: $record.sessionLogging)
                    notesField
                } else if showMore {
                    Divider().overlay(NK.Palette.subtleBorder).padding(.vertical, 2)
                    if proto == .mosh {
                        FilledLabel(title: "Mosh server command", filled: record.moshServer != nil) {
                            NKField(
                                symbol: "bolt", prompt: "Mosh server command",
                                text: Binding(
                                    get: { record.moshServer ?? "" },
                                    set: { record.moshServer = $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }),
                                identifier: "hostMoshServer")
                        }
                        .help("How the host starts mosh-server. Empty runs mosh-server from its PATH.")
                    }
                    HostToggleRow(
                        symbol: "person.badge.key", title: "Agent forwarding",
                        detail: record.agentForwarding
                            ? "This host can use the keys in your Mac’s SSH agent. Only for hosts you trust." : nil,
                        isOn: $record.agentForwarding, identifier: "hostAgentForwarding")
                    FilledLabel(title: "Keepalive, seconds", filled: !keepalive.isEmpty) {
                        NKField(symbol: "heart", prompt: "Keepalive, seconds", text: $keepalive)
                    }
                    NKPickerField(
                        symbol: "curlybraces", prompt: "Startup snippet",
                        selection: $record.startupSnippetId,
                        options: app.vault.snippets.map { ($0.itemId, $0.label.isEmpty ? SnippetText.preview($0.script, limit: 40) : $0.label) })
                        .help("Typed into every new shell on this host")
                    HostChainEditor(
                        hostId: record.id, hostLabel: record.label.isEmpty ? record.address : record.label,
                        jumpIds: $record.jumpHostIds, proxy: proxy.resolved(saved: record.proxy))
                    ProxyEditor(form: $proxy)
                    EnvVarsEditor(rows: $envRows)
                    CharsetPicker(charset: $record.charset)
                    HostThemePicker(themeId: $record.terminalThemeId)
                    HostSessionLogPicker(logging: $record.sessionLogging)
                    notesField
                }
                Button {
                    withAnimation(.easeOut(duration: NK.T.Motion.panel)) { showMore.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Text(showMore ? "Show less" : "Show more")
                        Image(systemName: showMore ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .font(NK.Fonts.body)
                    .foregroundStyle(NK.Palette.secondaryText)
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
                .accessibilityIdentifier("hostShowMore")
            }
            }
            .disabled(record.readOnly)
            FormError(message: error)
        } footer: {
            Button("Connect", action: connect)
                .buttonStyle(NKPrimaryButtonStyle(fullWidth: true))
                .disabled(!canConnect)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("inspectorConnect")
        }
        .onChange(of: record) { _, _ in scheduleSave() }
        .onChange(of: port) { _, _ in scheduleSave() }
        .onChange(of: keepalive) { _, _ in scheduleSave() }
        .onChange(of: telnetPort) { _, _ in scheduleSave() }
        .onChange(of: proxy) { _, _ in scheduleSave() }
        .onChange(of: envRows) { _, _ in scheduleSave() }
        // Credentials become an identity only once they are finished (Return, a key picked,
        // Connect or leaving the host): saving them on a pause would make an identity from
        // half a username and hide the password and key fields while they are still wanted.
        .onChange(of: keyId) { _, new in
            if new != nil { commitCredentials() }
        }
        .onDisappear { pendingSave?.cancel(); saveNow() }
        .alert("Remove this host?", isPresented: $confirmDelete) {
            Button("Remove", role: .destructive) { remove() }
        } message: {
            Text("This removes it from every device that syncs with this vault.")
        }
    }

    private var notesField: some View {
        FilledLabel(title: "Notes", filled: record.notes != nil) {
            NKField(
                symbol: "note.text", prompt: "Notes",
                text: Binding(get: { record.notes ?? "" },
                              set: { record.notes = $0.isEmpty ? nil : $0 }))
        }
    }

    @ViewBuilder
    private var credentials: some View {
        VStack(alignment: .leading, spacing: NK.space.sm) {
            Text("Credentials").font(NK.Fonts.bodyMedium).foregroundStyle(NK.Palette.text)
            if let identity = ownIdentity, !replacingCredentials {
                HStack(spacing: NK.space.sm) {
                    Image(systemName: "person.crop.circle").foregroundStyle(NK.Palette.secondaryText)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: identity.username).font(NK.Fonts.body).foregroundStyle(NK.Palette.text)
                        Text(verbatim: "Identity “\(identity.label)” · \(identityKind(identity))").font(NK.Fonts.caption)
                            .foregroundStyle(NK.Palette.secondaryText)
                    }
                    Spacer()
                    Button("Change") { replacingCredentials = true }
                        .buttonStyle(.plain)
                        .foregroundStyle(NK.Palette.accent)
                        .font(NK.Fonts.body)
                        .accessibilityIdentifier("changeCredentials")
                }
            } else {
                if replacingCredentials, let identity = ownIdentity {
                    HStack(spacing: NK.space.sm) {
                        Text(verbatim: "Now “\(identity.label)”. Type a user or pick an identity to replace it.")
                            .font(NK.Fonts.caption)
                            .foregroundStyle(NK.Palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: NK.space.sm)
                        Button("Keep") {
                            replacingCredentials = false
                            username = ""
                            password = ""
                            keyId = nil
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(NK.Palette.accent)
                        .font(NK.Fonts.body)
                        Button("Remove") {
                            replacingCredentials = false
                            record.identityId = nil
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(NK.Palette.danger)
                        .font(NK.Fonts.body)
                    }
                }
                if let inherited {
                    Text(verbatim: "Uses “\(inherited.label)” from its group, unless you enter a user here.")
                        .font(NK.Fonts.caption)
                        .foregroundStyle(NK.Palette.secondaryText)
                }
                NKField(symbol: "person", prompt: "Username", text: $username, identifier: "hostUsername")
                    .onSubmit(commitCredentials)
                NKField(symbol: "key", prompt: "Password", text: $password, secure: true,
                        identifier: "hostPassword")
                    .onSubmit(commitCredentials)
                NKPickerField(
                    symbol: "key.horizontal", prompt: "SSH key", selection: $keyId,
                    options: app.vault.sshKeys.map { ($0.itemId, $0.label) })
                if !app.vault.identities.isEmpty {
                    NKPickerField(
                        symbol: "person.2", prompt: "Or use an identity",
                        selection: Binding(
                            get: { record.identityId },
                            set: { record.identityId = $0; replacingCredentials = false }),
                        options: app.vault.identities.map { ($0.itemId, "\($0.label) (\($0.username))") },
                        label: "Identity")
                }
            }
        }
    }

    /// What an identity signs in with, without showing it.
    private func identityKind(_ identity: IdentityRecord) -> String {
        if let key = app.vault.sshKey(identity.sshKeyId) { return "key “\(key.label)”" }
        return identity.password == nil ? "asks for a password" : "password"
    }

    // MARK: Saving

    private func scheduleSave() {
        guard !record.readOnly else { return }
        pendingSave?.cancel()
        pendingSave = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            saveNow(credentials: false)
        }
    }

    private func commitCredentials() {
        pendingSave?.cancel()
        saveNow()
    }

    /// Writes the host, and with `credentials` an identity for the credentials typed here.
    /// Invalid drafts wait.
    private func saveNow(credentials: Bool = true) {
        guard !record.readOnly, isValid, let parsedPort else { return }
        var host = record
        host.port = parsedPort
        host.address = host.address.trimmingCharacters(in: .whitespaces)
        host.label = host.label.trimmingCharacters(in: .whitespaces)
        if host.label.isEmpty { host.label = host.address }
        host.keepaliveSecs = keepalive.isEmpty ? nil : UInt32(keepalive)
        if host.hostProtocol == .telnet, let telnet = parsedTelnetPort {
            host.telnetPort = telnet == HostRecord.defaultTelnetPort ? nil : telnet
        }
        host.env = EnvVarRow.records(envRows)
        host.proxy = proxy.resolved(saved: app.vault.host(host.itemId)?.proxy ?? record.proxy)
        do {
            let user = username.trimmingCharacters(in: .whitespaces)
            if credentials, host.identityId == nil || replacingCredentials, !user.isEmpty {
                var identity = IdentityRecord.draft()
                identity.label = "\(user)@\(host.label)"
                identity.username = user
                identity.password = password.isEmpty ? nil : password
                identity.sshKeyId = keyId
                host.identityId = try app.vault.save(identity)
                username = ""
                password = ""
                keyId = nil
                replacingCredentials = false
            }
            guard host != app.vault.host(host.itemId) || host.id == nil else {
                error = nil
                return
            }
            let isNew = host.id == nil
            let id = try app.vault.save(host)
            host.id = id
            if record.id == nil || record.identityId != host.identityId || record.label != host.label {
                record = host
            }
            if isNew { onSaved(host) }
            error = nil
            // A host made from the omnibox connects once, as soon as it can.
            if connectWhenSaved, canConnect { connectOnce() }
        } catch {
            self.error = error.displayMessage
        }
    }

    private func connectOnce() {
        guard !connected else { return }
        connected = true
        connect()
    }

    private func connect() {
        pendingSave?.cancel()
        saveNow()
        guard let id = record.id, canConnect else { return }
        sessions.openTerminal(hostId: id)
    }

    private func close() {
        pendingSave?.cancel()
        saveNow()
        onClose()
    }

    /// A copy of this host, opened in the inspector, as the card's Duplicate does.
    private func duplicate() {
        pendingSave?.cancel()
        saveNow()
        guard let id = record.id, let saved = app.vault.host(id) else { return }
        var copy = saved
        copy.id = nil
        copy.label = "\(saved.label) copy"
        do {
            let id = try app.vault.save(copy)
            MainWindowRequests.shared.editHost = id
        } catch {
            self.error = error.displayMessage
        }
    }

    private func remove() {
        do {
            if let id = record.id { try app.vault.delete(id) }
            pendingSave?.cancel()
            onClose()
        } catch {
            self.error = error.displayMessage
        }
    }
}

// MARK: Group

/// Group details: name, parent and the identity its hosts inherit. Saves itself too.
struct GroupInspector: View {
    let onClose: () -> Void
    @Environment(AppModel.self) private var app
    @State private var record: GroupRecord
    @State private var error: String?
    @State private var pendingSave: Task<Void, Never>?

    init(record: GroupRecord, onClose: @escaping () -> Void) {
        self.onClose = onClose
        _record = State(initialValue: record)
    }

    var body: some View {
        InspectorPanel(title: record.id == nil ? "New Group" : "Group Details", onClose: close, showsMenu: record.id != nil) {
            Button("Remove Group", role: .destructive) { remove() }
                .disabled(record.id == nil || record.readOnly)
        } content: {
            InspectorSection(title: "General") {
                FilledLabel(title: "Name", filled: !record.name.isEmpty) {
                    NKField(symbol: "square.grid.2x2", prompt: "Name", text: $record.name, identifier: "groupName")
                }
                NKPickerField(
                    symbol: "arrow.turn.left.up", prompt: "Parent Group", selection: $record.parentId,
                    options: app.vault.groups.filter { $0.id != record.id }.map { ($0.itemId, $0.name) })
            }
            InspectorSection(title: "Default credentials") {
                Text("Hosts in this group use this identity unless they set their own.")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
                NKPickerField(
                    symbol: "person", prompt: "Identity", selection: $record.defaultIdentityId,
                    options: app.vault.identities.map { ($0.itemId, "\($0.label) (\($0.username))") })
            }
            FormError(message: error)
        } footer: {
            EmptyView()
        }
        .onChange(of: record.name) { _, _ in scheduleSave() }
        .onChange(of: record.parentId) { _, _ in scheduleSave() }
        .onChange(of: record.defaultIdentityId) { _, _ in scheduleSave() }
        .onDisappear { pendingSave?.cancel(); saveNow() }
    }

    private func scheduleSave() {
        guard !record.readOnly else { return }
        pendingSave?.cancel()
        pendingSave = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            saveNow()
        }
    }

    private func saveNow() {
        let name = record.name.trimmingCharacters(in: .whitespaces)
        guard !record.readOnly, !name.isEmpty else { return }
        var group = record
        group.name = name
        if let existing = app.vault.group(group.id), existing == group { return }
        do {
            group.id = try app.vault.save(group)
            if record.id == nil { record.id = group.id }
            error = nil
        } catch {
            self.error = error.displayMessage
        }
    }

    private func close() {
        pendingSave?.cancel()
        saveNow()
        onClose()
    }

    private func remove() {
        do {
            if let id = record.id { try app.vault.delete(id) }
            pendingSave?.cancel()
            onClose()
        } catch {
            self.error = error.displayMessage
        }
    }
}

/// A host's own terminal theme, as Termius offers under Show more: the default from
/// Settings, or any theme, each with its colours.
private struct HostThemePicker: View {
    @Binding var themeId: String?
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var scheme

    private var name: String {
        themeId.flatMap(TerminalTheme.named)?.name ?? "Default from Settings"
    }

    /// One row, as Termius draws it: the theme's colours, its name, and the menu of themes.
    var body: some View {
        Menu {
            Button("Default from Settings") { themeId = nil }
            Divider()
            ForEach(TerminalTheme.catalog) { theme in
                Button(theme.name) { themeId = theme.id }
            }
        } label: {
            HStack(spacing: NK.space.md) {
                ThemeSwatch(theme: app.terminalSettings.theme(darkAppearance: scheme == .dark, hostThemeId: themeId))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Terminal theme").font(NK.Fonts.micro).foregroundStyle(NK.Palette.secondaryText)
                    Text(verbatim: name).font(NK.Fonts.body).foregroundStyle(NK.Palette.text)
                }
                Spacer()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10))
                    .foregroundStyle(NK.Palette.tertiaryText)
            }
            .padding(.horizontal, 6)
            .frame(height: 52)
            .background(RoundedRectangle(cornerRadius: NK.radius.md).strokeBorder(NK.Palette.border))
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .accessibilityIdentifier("hostTheme")
    }
}

