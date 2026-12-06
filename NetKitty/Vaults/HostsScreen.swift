import SwiftUI

/// The name the render script and older code use for the Hosts view choice.
typealias HostsLayout = VaultLayout

/// The Hosts section, as Termius lays it out: the omnibox, the section toolbar, then groups
/// and hosts as cards. Single click selects, double click connects (or opens a group).
struct HostsScreen: View {
    @Binding var groupId: String?
    @Binding var inspected: Inspected?
    @Environment(AppModel.self) private var app
    @Environment(SessionManager.self) private var sessions
    @AppStorage(VaultViewSection.hosts.layoutKey) private var layout: VaultLayout = .grid
    @AppStorage(VaultViewSection.hosts.sortKey) private var sort: HostSort = .nameAscending
    @State private var search = ""
    @State private var tagFilter: Set<String> = []
    @State private var selection: String?
    @State private var deleting: [HostRecord] = []
    @State private var deletingGroup: GroupRecord?
    @State private var error: String?
    @State private var importingConfig: SshConfigImportRequest?
    @State private var serialSheet: SerialSheetRequest?
    @State private var deletingSerial: SerialHostRecord?
    @FocusState private var searchFocused: Bool

    /// A read-only team vault is in view: everything stays, nothing changes.
    private var viewOnly: Bool { app.vault.isViewReadOnly }

    private var listing: HostListing {
        app.vault.listing(in: groupId, search: search, tags: tagFilter, sort: sort)
    }

    /// What Enter connects to without a saved host. A bare name counts only when no saved
    /// host matches it, so typing to search never turns into a connection.
    private var quickTarget: QuickConnectTarget? {
        QuickConnectTarget.parse(search, allowsBareName: listing.hosts.isEmpty && listing.groups.isEmpty)
    }

    var body: some View {
        @Bindable var requests = MainWindowRequests.shared
        let listing = self.listing
        VStack(spacing: 0) {
            // Omnibox and toolbar share one band, as in Termius; the grid scrolls below it.
            VStack(spacing: NK.space.sm) {
                omnibox
                toolbar
            }
            .padding(.horizontal, NK.space.xl)
            .padding(.top, NK.space.md)
            .padding(.bottom, NK.space.sm)
            .background(NK.Palette.sidebar)
            .overlay(alignment: .bottom) {
                Rectangle().fill(NK.Palette.subtleBorder).frame(height: 1)
            }
            NKScrollView {
                VStack(alignment: .leading, spacing: NK.space.md) {
                    if groupId != nil { breadcrumbs }
                    if !listing.groups.isEmpty {
                        GridSectionTitle(title: "Groups")
                        cards(groups: listing.groups)
                    }
                    if !listing.hosts.isEmpty || inspected?.isNewHost == true {
                        GridSectionTitle(title: "Hosts")
                            .padding(.top, listing.groups.isEmpty ? 0 : NK.space.lg)
                        cards(hosts: listing.hosts)
                    }
                    if !listing.serials.isEmpty {
                        GridSectionTitle(title: "Serial")
                            .padding(.top, listing.groups.isEmpty && listing.hosts.isEmpty ? 0 : NK.space.lg)
                        cards(serials: listing.serials)
                    }
                    if listing.groups.isEmpty && listing.hosts.isEmpty && listing.serials.isEmpty
                        && inspected?.isNewHost != true
                    {
                        emptyState.frame(minHeight: 360)
                    }
                    FormError(message: error)
                }
                .padding(.horizontal, NK.space.xl)
                .padding(.bottom, NK.space.xxl)
            }
            .contentShape(Rectangle())
            .onTapGesture { selection = nil }
            .focusable()
            .focusEffectDisabled()
            .onKeyPress(.return) { actOnSelection(.connect) }
            .onKeyPress(.delete) { actOnSelection(.remove) }
            .onKeyPress(characters: CharacterSet(charactersIn: "eE")) { _ in actOnSelection(.edit) }
        }
        .background(NK.Palette.app)
        .onChange(of: requests.newHost) { _, requested in
            if requested {
                requests.newHost = false
                inspected = .host(.draft(groupId: groupId))
            }
        }
        .onChange(of: requests.newGroup) { _, requested in
            if requested {
                requests.newGroup = false
                inspected = .group(.draft(parentId: groupId))
            }
        }
        .onChange(of: requests.importSshConfig) { _, requested in
            if requested {
                requests.importSshConfig = false
                importSshConfig()
            }
        }
        .sheet(item: $importingConfig) { SshConfigImportSheet(request: $0) }
        .sheet(item: $serialSheet) { SerialSheet(request: $0) }
        .alert(
            "Delete this serial connection?",
            isPresented: Binding(get: { deletingSerial != nil }, set: { if !$0 { deletingSerial = nil } }),
            presenting: deletingSerial
        ) { serial in
            Button("Delete", role: .destructive) { run { try app.vault.delete(serial.itemId) } }
        } message: { _ in
            Text("This removes it from every device that syncs with this vault.")
        }
        .onChange(of: requests.quickConnect) { _, target in
            if let target {
                requests.quickConnect = nil
                quickConnect(target)
            }
        }
        .onChange(of: requests.focusSearch) { _, requested in
            if requested {
                requests.focusSearch = false
                searchFocused = true
            }
        }
        .seedsOmnibox($search)
        .hostImportSheets(groupId: groupId)
        .onAppear {
            if requests.focusSearch {
                requests.focusSearch = false
                searchFocused = true
            }
            // Asked for from another tab or section, before this screen was on.
            if requests.newHost {
                requests.newHost = false
                inspected = .host(.draft(groupId: groupId))
            } else if requests.newGroup {
                requests.newGroup = false
                inspected = .group(.draft(parentId: groupId))
            } else if requests.importSshConfig {
                requests.importSshConfig = false
                importSshConfig()
            }
        }
        .alert(
            deleting.count == 1 ? "Delete this host?" : "Delete \(deleting.count) hosts?",
            isPresented: Binding(get: { !deleting.isEmpty }, set: { if !$0 { deleting = [] } })
        ) {
            Button("Delete", role: .destructive) { deleteHosts() }
        } message: {
            Text("This removes it from every device that syncs with this vault.")
        }
        .alert(
            "Delete this group?",
            isPresented: Binding(
                get: { deletingGroup != nil }, set: { if !$0 { deletingGroup = nil } }),
            presenting: deletingGroup
        ) { group in
            Button("Delete", role: .destructive) { delete(group) }
        } message: { _ in
            Text("Its hosts stay in the vault.")
        }
    }

    // MARK: Omnibox

    private var omnibox: some View {
        // Nothing typed, nothing to connect to: a group with one host does not light it up.
        let typed = !search.trimmingCharacters(in: .whitespaces).isEmpty
        let ready = quickTarget != nil || (typed && listing.hosts.count == 1)
        return HStack(spacing: NK.space.sm) {
            TextField("Find a host or ssh user@hostname…", text: $search)
                .textFieldStyle(.plain)
                .font(NK.Fonts.body)
                .focused($searchFocused)
                .onSubmit(connectFromOmnibox)
                .accessibilityIdentifier("omnibox")
            if !search.isEmpty {
                Button {
                    search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(NK.Palette.tertiaryText)
            }
            if let target = quickTarget {
                Button("Save as Host") { saveAsHost(target) }
                    .buttonStyle(.plain)
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
                    .help("Make a host from \(target.label) instead of connecting")
                    .accessibilityIdentifier("omniboxSaveHost")
            }
            Button("Connect", action: connectFromOmnibox)
                .buttonStyle(OmniboxConnectStyle(ready: ready))
                .disabled(!ready)
                .accessibilityIdentifier("omniboxConnect")
        }
        .padding(.leading, NK.space.md)
        .padding(.trailing, 4)
        .frame(height: NK.size.omnibox)
        .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(NK.Palette.selected))
    }

    /// One matching host connects. An address opens a new host with it filled in, which
    /// the inspector saves as soon as it is valid.
    private func connectFromOmnibox() {
        let typed = !search.trimmingCharacters(in: .whitespaces).isEmpty
        if quickTarget == nil, typed, listing.hosts.count == 1, let host = listing.hosts.first {
            sessions.openTerminal(hostId: host.itemId)
            return
        }
        guard let target = quickTarget else { return }
        quickConnect(target)
        search = ""
    }

    /// Connects at once, in a new tab, as Termius does; nothing is saved.
    private func quickConnect(_ target: QuickConnectTarget) {
        error = sessions.openQuickConnect(target)
    }

    /// The other way: a new host with the address filled in, for the inspector to save.
    private func saveAsHost(_ target: QuickConnectTarget) {
        var draft = HostRecord.draft(groupId: groupId)
        draft.label = target.host
        draft.address = target.host
        draft.port = target.port
        if let user = target.username {
            draft.identityId = app.vault.identities.first { $0.username == user }?.id
        }
        inspected = .host(draft, username: target.username, connectWhenSaved: false)
        search = ""
    }

    // MARK: Toolbar

    /// Picks an SSH config, then reviews it in a sheet. Nothing is read before the pick.
    private func importSshConfig() {
        Task { @MainActor in
            do {
                importingConfig = try await SshConfigFilePicker.choose(vault: app.vault)
                error = nil
            } catch {
                self.error = error.displayMessage
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: NK.space.sm) {
            NKSplitButton(title: "New host", identifier: "addHost") {
                inspected = .host(.draft(groupId: groupId))
            } menu: {
                Button("New Host") { inspected = .host(.draft(groupId: groupId)) }
                Button("New Group") { inspected = .group(.draft(parentId: groupId)) }
                Divider()
                Button("Import from SSH Config…", action: importSshConfig)
                Button("Import Hosts…") { MainWindowRequests.shared.importHosts = true }
                Button("Cloud Import…") { MainWindowRequests.shared.cloudImport = true }
            }
            .disabled(viewOnly)
            Button {
                sessions.openLocalTerminal()
            } label: {
                Label("Terminal", systemImage: "apple.terminal")
            }
            .buttonStyle(NKToolbarButtonStyle())
            .help("Local Terminal (⌘L)")
            .accessibilityIdentifier("localTerminal")
            Button {
                serialSheet = SerialSheetRequest(groupId: groupId)
            } label: {
                Label("Serial", systemImage: "cable.connector")
            }
            .buttonStyle(NKToolbarButtonStyle())
            .help("Connect to a serial port")
            .accessibilityIdentifier("serial")
            Spacer()
            VaultViewControls(
                layout: $layout, sort: $sort, tags: app.vault.allTags, tagFilter: $tagFilter,
                identifier: "hosts")
        }
        .frame(height: 36)
    }

    // MARK: Breadcrumbs

    private var breadcrumbs: some View {
        HStack(spacing: 6) {
            Button("All hosts") { groupId = nil }
                .buttonStyle(.plain)
                .foregroundStyle(NK.Palette.accent)
            ForEach(app.vault.groupPath(to: groupId), id: \.itemId) { group in
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(NK.Palette.tertiaryText)
                if group.id == groupId {
                    // The group you are in is quiet; the links back are the ones to click.
                    Text(verbatim: group.name).foregroundStyle(NK.Palette.secondaryText)
                } else {
                    Button(group.name) { groupId = group.id }
                        .buttonStyle(.plain)
                        .foregroundStyle(NK.Palette.accent)
                }
            }
        }
        .font(NK.Fonts.body)
        .padding(.top, NK.space.sm)
    }

    // MARK: Cards

    private var columns: [GridItem] {
        layout == .grid
            ? [GridItem(.adaptive(minimum: NK.size.cardMinWidth), spacing: NK.space.md)]
            : [GridItem(.flexible())]
    }

    private func cards(groups: [GroupRecord]) -> some View {
        LazyVGrid(columns: columns, spacing: layout == .grid ? NK.space.md : 2) {
            ForEach(groups, id: \.itemId) { group in
                let count = app.vault.hostCount(inGroup: group.itemId)
                let subtitle = count == 1 ? "1 Host" : "\(count) Hosts"
                Group {
                    if layout == .grid {
                        VaultCard(
                            title: group.name, subtitle: subtitle,
                            isSelected: isMarked(group.id), locked: group.readOnly,
                            onEdit: { inspected = .group(group) }
                        ) {
                            SymbolBadge(symbol: "square.grid.2x2.fill")
                        }
                    } else {
                        VaultRow(
                            title: group.name, subtitle: subtitle,
                            isSelected: isMarked(group.id), locked: group.readOnly,
                            onEdit: { inspected = .group(group) }
                        ) {
                            SymbolBadge(symbol: "square.grid.2x2.fill", size: NK.size.cardIcon)
                        }
                    }
                }
                .onTapGesture(count: 2) { groupId = group.id }
                .simultaneousGesture(TapGesture().onEnded { selection = group.id })
                .contextMenu {
                    Button("Open", systemImage: "arrow.right.circle") { groupId = group.id }
                    Group {
                        Button("Edit Group", systemImage: "pencil") { inspected = .group(group) }
                            .disabled(group.readOnly)
                        Button("New Subgroup", systemImage: "square.grid.2x2") {
                            inspected = .group(.draft(parentId: group.itemId))
                        }
                        Button("New Host in Group", systemImage: "plus") {
                            inspected = .host(.draft(groupId: group.itemId))
                        }
                        Divider()
                        Button("Delete Group…", systemImage: "trash", role: .destructive) { deletingGroup = group }
                    }
                    .disabled(viewOnly)
                }
                .accessibilityIdentifier("groupCard")
            }
        }
    }

    /// A card is marked while it is selected or open in the inspector.
    private func isMarked(_ id: String?) -> Bool {
        guard let id else { return false }
        return selection == id || inspected?.itemId == id
    }

    private func cards(hosts: [HostRecord]) -> some View {
        LazyVGrid(columns: columns, spacing: layout == .grid ? NK.space.md : 2) {
            if inspected?.isNewHost == true {
                // The new host's card or row, in the current view, while the inspector fills it in.
                if layout == .grid {
                    VaultCard(
                        title: "Enter IP or Hostname…", subtitle: "ssh", isSelected: true,
                        showsEdit: false, isPlaceholder: true, onEdit: {}
                    ) {
                        SymbolBadge(symbol: "server.rack")
                    }
                } else {
                    VaultRow(
                        title: "Enter IP or Hostname…", subtitle: "ssh", isSelected: true,
                        showsEdit: false, isPlaceholder: true, onEdit: {}
                    ) {
                        SymbolBadge(symbol: "server.rack", size: NK.size.cardIcon)
                    }
                }
            }
            ForEach(hosts, id: \.itemId) { host in
                Group {
                    if layout == .grid {
                        VaultCard(
                            title: host.label, subtitle: app.vault.subtitle(for: host),
                            isSelected: isMarked(host.id), showsEdit: !viewOnly, locked: host.readOnly,
                            teamBadge: app.vault.teamBadge(for: host),
                            onEdit: { inspected = .host(host) }
                        ) {
                            OSBadge(hostLabel: host.label, tags: host.tags)
                        }
                    } else {
                        VaultRow(
                            title: host.label, subtitle: app.vault.subtitle(for: host),
                            detail: host.tags.joined(separator: ", "),
                            isSelected: isMarked(host.id), showsEdit: !viewOnly, locked: host.readOnly,
                            teamBadge: app.vault.teamBadge(for: host),
                            onEdit: { inspected = .host(host) }
                        ) {
                            OSBadge(hostLabel: host.label, tags: host.tags, size: NK.size.cardIcon)
                        }
                    }
                }
                .onTapGesture(count: 2) { sessions.openTerminal(hostId: host.itemId) }
                .simultaneousGesture(TapGesture().onEnded { selection = host.id })
                .contextMenu { menu(for: host) }
                .help("\(host.address):\(host.port)")
                // Double-click connects; VoiceOver and scripts get the same as named actions.
                // One element, so the id and the actions are the card's, not its texts'.
                .accessibilityElement(children: .combine)
                .accessibilityAction(named: "Connect") { sessions.openTerminal(hostId: host.itemId) }
                .accessibilityAction(named: "Edit") { inspected = .host(host) }
                .accessibilityIdentifier("hostCard")
            }
        }
    }

    private func cards(serials: [SerialHostRecord]) -> some View {
        LazyVGrid(columns: columns, spacing: layout == .grid ? NK.space.md : 2) {
            ForEach(serials, id: \.itemId) { serial in
                Group {
                    if layout == .grid {
                        VaultCard(
                            title: serial.label, subtitle: serial.subtitle,
                            isSelected: isMarked(serial.id), locked: serial.readOnly,
                            onEdit: { serialSheet = SerialSheetRequest(existing: serial) }
                        ) {
                            SymbolBadge(symbol: "cable.connector")
                        }
                    } else {
                        VaultRow(
                            title: serial.label, subtitle: serial.subtitle, detail: serial.path,
                            isSelected: isMarked(serial.id), locked: serial.readOnly,
                            onEdit: { serialSheet = SerialSheetRequest(existing: serial) }
                        ) {
                            SymbolBadge(symbol: "cable.connector", size: NK.size.cardIcon)
                        }
                    }
                }
                .onTapGesture(count: 2) { sessions.openTerminal(hostId: serial.itemId) }
                .simultaneousGesture(TapGesture().onEnded { selection = serial.id })
                .contextMenu {
                    Button("Connect", systemImage: "bolt.horizontal") { sessions.openTerminal(hostId: serial.itemId) }
                    Button("Edit", systemImage: "pencil") { serialSheet = SerialSheetRequest(existing: serial) }
                        .disabled(serial.readOnly)
                    Divider()
                    Button("Remove", systemImage: "trash", role: .destructive) { deletingSerial = serial }
                }
                .help(serial.path)
                .accessibilityElement(children: .combine)
                .accessibilityAction(named: "Connect") { sessions.openTerminal(hostId: serial.itemId) }
                .accessibilityAction(named: "Edit") { serialSheet = SerialSheetRequest(existing: serial) }
                .accessibilityIdentifier("serialCard")
            }
        }
    }

    @ViewBuilder
    private func menu(for host: HostRecord) -> some View {
        Button("Connect", systemImage: "bolt.horizontal") { sessions.openTerminal(hostId: host.itemId) }
        Button("Open in SFTP", systemImage: "folder") { sessions.openFiles(hostId: host.itemId) }
            .disabled(!host.hostProtocol.hasSsh)
        Divider()
        Button("Edit Host Details", systemImage: "pencil") { inspected = .host(host) }
            .disabled(host.readOnly || viewOnly)
        Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(host) }
            .disabled(viewOnly)
        Menu("Move to", systemImage: "arrow.turn.down.right") {
            Button("No Group") { move(host, to: nil) }
            ForEach(app.vault.groups, id: \.itemId) { group in
                Button(group.name) { move(host, to: group.id) }
            }
        }
        .disabled(host.readOnly || viewOnly)
        ShareHostMenuItem(host: host)
        Button("Copy Address", systemImage: "doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(
                host.port == 22 ? host.address : "\(host.address):\(host.port)", forType: .string)
        }
        Divider()
        Button("Remove", systemImage: "trash", role: .destructive) { deleting = [host] }
            .disabled(viewOnly)
    }

    @ViewBuilder
    private var emptyState: some View {
        if !search.isEmpty || !tagFilter.isEmpty {
            NKEmptyState(
                symbol: "magnifyingglass", title: "No matching hosts",
                message: quickTarget != nil
                    ? "Press Return to connect to \(quickTarget!.label) without saving it." : "Try another name, address or tag.")
        } else if viewOnly {
            NKEmptyState(
                symbol: "server.rack", title: "No hosts here yet",
                message: "This team vault has no hosts, and you can only read it.")
        } else {
            NKEmptyState(
                symbol: "server.rack", title: groupId == nil ? "Create your first host" : "This group is empty",
                message: "Add a host to connect to it, browse its files or forward ports."
            ) {
                Button("New Host") { inspected = .host(.draft(groupId: groupId)) }
                    .buttonStyle(NKPrimaryButtonStyle())
                    .fixedSize()
                    .disabled(viewOnly)
            }
        }
    }

    // MARK: Keys on the selected card

    private enum CardAction { case connect, edit, remove }

    /// ↵ connects, E opens the details and ⌫ removes, on the selected host or group.
    private func actOnSelection(_ action: CardAction) -> KeyPress.Result {
        guard let id = selection else { return .ignored }
        if let host = app.vault.host(id) {
            switch action {
            case .connect: sessions.openTerminal(hostId: id)
            case .edit: if !viewOnly { inspected = .host(host) }
            case .remove: if !viewOnly { deleting = [host] }
            }
            return .handled
        }
        if let serial = app.vault.serialHost(id) {
            switch action {
            case .connect: sessions.openTerminal(hostId: id)
            case .edit: serialSheet = SerialSheetRequest(existing: serial)
            case .remove: deletingSerial = serial
            }
            return .handled
        }
        if let group = app.vault.group(id) {
            switch action {
            case .connect: groupId = id
            case .edit: if !viewOnly { inspected = .group(group) }
            case .remove: if !viewOnly { deletingGroup = group }
            }
            return .handled
        }
        return .ignored
    }

    // MARK: Edits

    private func duplicate(_ host: HostRecord) {
        var copy = host
        copy.id = nil
        copy.label = "\(host.label) copy"
        run { inspected = .host(app.vault.host(try app.vault.save(copy)) ?? copy) }
    }

    private func move(_ host: HostRecord, to group: String?) {
        var moved = host
        moved.groupId = group
        run { try app.vault.save(moved) }
    }

    private func deleteHosts() {
        run {
            for host in deleting { try app.vault.delete(host.itemId) }
            selection = nil
        }
        deleting = []
    }

    private func delete(_ group: GroupRecord) {
        run {
            try app.vault.delete(group.itemId)
            if groupId == group.id { groupId = group.parentId }
        }
    }

    private func run(_ action: () throws -> Void) {
        do {
            try action()
            error = nil
        } catch {
            self.error = error.displayMessage
        }
    }
}

/// The Connect button inside the omnibox: quiet until there is something to connect to.
private struct OmniboxConnectStyle: ButtonStyle {
    let ready: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(NK.Fonts.bodyMedium)
            .foregroundStyle(ready ? NK.Palette.onAccent : NK.Palette.tertiaryText)
            .padding(.horizontal, NK.space.md)
            .frame(height: NK.size.omnibox - 8)
            .background(
                RoundedRectangle(cornerRadius: NK.radius.sm)
                    .fill(ready ? NK.Palette.accentFill : NK.Palette.hover)
            )
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// A scripted run puts its quick-connect line in the omnibox through the seed file, since a
/// UI test may not type. Nothing in a Release build.
private struct OmniboxSeed: ViewModifier {
    @Binding var search: String
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        #if DEBUG
            content.onChange(of: app.seedOmnibox, initial: true) { _, text in
                guard let text else { return }
                app.seedOmnibox = nil
                search = text
            }
        #else
            content
        #endif
    }
}

private extension View {
    func seedsOmnibox(_ search: Binding<String>) -> some View {
        modifier(OmniboxSeed(search: search))
    }
}
