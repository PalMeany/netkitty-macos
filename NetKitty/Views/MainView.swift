import SwiftUI

enum SidebarItem: Hashable {
    case hosts(group: String?)
    case identities
    case keys
    case forwards
    case knownHosts
    case conflicts
}

struct MainView: View {
    @Environment(AppModel.self) private var app
    @State private var selection: SidebarItem? = .hosts(group: nil)

    var body: some View {
        NavigationSplitView {
            SidebarView(selection: $selection)
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } detail: {
            Group {
                switch selection ?? .hosts(group: nil) {
                case .hosts(let group): HostsView(groupId: group)
                case .identities: IdentitiesView()
                case .keys: KeysView()
                case .forwards: ForwardsView()
                case .knownHosts: KnownHostsView()
                case .conflicts: ConflictsView()
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let warning = app.sync.integrityWarning {
                    IntegrityBanner(warning: warning) { app.sync.dismissIntegrityWarning() }
                }
            }
        }
    }
}

/// The server replayed or altered data. This must be impossible to miss.
struct IntegrityBanner: View {
    let warning: SyncCenter.IntegrityWarning
    let onDismiss: () -> Void

    private var detail: String {
        var parts: [String] = []
        if warning.replays > 0 {
            parts.append("offered older versions of \(warning.replays) items")
        }
        if warning.tampered > 0 {
            parts.append("sent \(warning.tampered) items that failed their integrity check")
        }
        if warning.unreadableRows > 0 {
            parts.append("sent \(warning.unreadableRows) rows too damaged to read")
        }
        if warning.vaultsRefused > 0 {
            parts.append("listed \(warning.vaultsRefused) vaults that could not be read")
        }
        return "The sync server " + ListFormatter.localizedString(byJoining: parts)
            + ". NetKitty refused them, so your vault is intact, but the server may be "
            + "compromised."
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.shield.fill")
                .font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text("Your sync server may be tampering with data")
                    .font(.headline)
                Text(verbatim: detail)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Dismiss", action: onDismiss)
                .buttonStyle(.bordered)
                .tint(.white)
        }
        .padding(12)
        .foregroundStyle(.white)
        .background(.red)
        .accessibilityIdentifier("integrityWarning")
    }
}

struct GroupNode: Identifiable {
    let group: GroupRecord
    let children: [GroupNode]?
    var id: String { group.itemId }
}

struct SidebarView: View {
    @Binding var selection: SidebarItem?
    @Environment(AppModel.self) private var app
    @State private var editingGroup: GroupRecord?
    @State private var deletingGroup: GroupRecord?
    @State private var error: String?

    private func nodes(parent: String?, seen: Set<String> = []) -> [GroupNode] {
        app.vault.childGroups(of: parent).compactMap { group in
            guard !seen.contains(group.itemId) else { return nil }
            let children = nodes(parent: group.itemId, seen: seen.union([group.itemId]))
            return GroupNode(group: group, children: children.isEmpty ? nil : children)
        }
    }

    var body: some View {
        @Bindable var requests = MainWindowRequests.shared
        List(selection: $selection) {
            Section("Vault") {
                Label("Hosts", systemImage: "server.rack")
                    .tag(SidebarItem.hosts(group: nil))
                    .accessibilityIdentifier("sidebarHosts")
                Label("Identities", systemImage: "person.crop.circle")
                    .tag(SidebarItem.identities)
                Label("SSH Keys", systemImage: "key")
                    .tag(SidebarItem.keys)
                Label("Port Forwards", systemImage: "arrow.left.arrow.right")
                    .tag(SidebarItem.forwards)
                Label("Known Hosts", systemImage: "checkmark.shield")
                    .tag(SidebarItem.knownHosts)
                if !app.vault.conflicts.isEmpty {
                    Label("Conflicts", systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                        .badge(app.vault.conflicts.count)
                        .tag(SidebarItem.conflicts)
                }
            }
            if !app.vault.groups.isEmpty {
                Section("Groups") {
                    OutlineGroup(nodes(parent: nil), children: \.children) { node in
                        Label {
                            Text(verbatim: node.group.name)
                        } icon: {
                            Image(systemName: "folder")
                        }
                        .tag(SidebarItem.hosts(group: node.group.itemId))
                        .contextMenu {
                            Button("Edit Group…") { editingGroup = node.group }
                                .disabled(node.group.readOnly)
                            Button("New Subgroup…") {
                                editingGroup = .draft(parentId: node.group.itemId)
                            }
                            Divider()
                            Button("Delete Group…", role: .destructive) {
                                deletingGroup = node.group
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                FormError(message: error).padding(.horizontal, 12)
                SyncFooter()
            }
        }
        .sheet(item: Binding(
            get: { editingGroup.map(GroupEdit.init) },
            set: { editingGroup = $0?.record }
        )) { edit in
            GroupEditor(record: edit.record)
        }
        .onChange(of: requests.newGroup) { _, requested in
            if requested {
                requests.newGroup = false
                editingGroup = .draft()
            }
        }
        .alert(
            "Delete this group?",
            isPresented: Binding(
                get: { deletingGroup != nil }, set: { if !$0 { deletingGroup = nil } }
            ),
            presenting: deletingGroup
        ) { group in
            Button("Delete", role: .destructive) { delete(group) }
        } message: { _ in
            Text("Its hosts stay in the vault.")
        }
    }

    private func delete(_ group: GroupRecord) {
        do {
            try app.vault.delete(group.itemId)
            error = nil
            if selection == .hosts(group: group.itemId) { selection = .hosts(group: nil) }
        } catch {
            self.error = error.displayMessage
        }
    }
}

struct GroupEdit: Identifiable {
    let id = UUID()
    let record: GroupRecord
}

/// Sync state at the foot of the sidebar.
struct SyncFooter: View {
    @Environment(AppModel.self) private var app
    @State private var confirmDetach = false
    @State private var detachError: String?

    private var line: (text: String, symbol: String) {
        guard app.status?.signedIn == true else {
            return ("Local vault", "internaldrive")
        }
        if app.sync.isSyncing { return ("Syncing…", "arrow.triangle.2.circlepath") }
        if app.sync.isPostponed { return ("Server busy, trying again shortly", "clock") }
        if app.sync.lastError != nil { return ("Sync failed", "exclamationmark.icloud") }
        switch app.sync.liveState {
        case .connected: return ("Up to date", "checkmark.icloud")
        case .polling: return ("Syncing periodically", "icloud")
        case nil: return ("Not syncing", "icloud.slash")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider().padding(.bottom, 2)
            HStack(spacing: 6) {
                Image(systemName: line.symbol)
                Text(verbatim: line.text)
                Spacer()
                if let pending = app.status?.pendingItems, pending > 0 {
                    Text("\(pending) waiting")
                        .foregroundStyle(.tertiary)
                }
                if app.status?.signedIn == true {
                    Button {
                        Task { await app.syncNow() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help("Sync Now")
                    .disabled(app.sync.isSyncing)
                }
            }
            if let error = app.sync.lastError {
                Text(verbatim: error).lineLimit(3)
                    .help(error)
            }
            if app.sync.sessionEnded {
                HStack {
                    Button("Sign In…") { app.present(.signIn) }
                    Button("Keep Vault…") { confirmDetach = true }
                        .help("For an account that no longer exists, or that you can’t sign in to.")
                }
                .accessibilityIdentifier("sessionEnded")
            }
            FormError(message: detachError)
            ForEach(app.sync.problems, id: \.self) { problem in
                Text(verbatim: problem).lineLimit(3)
            }
            if let count = app.status?.itemsNeedingUpdate, count > 0 {
                Text("\(count) items need a newer NetKitty.")
            }
            if app.keychainMode == .loginKeychain {
                Text("Development build: secrets are in the login keychain, without Touch ID.")
                    .foregroundStyle(.orange)
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .confirmationDialog(
            "Keep the vault and leave this account?", isPresented: $confirmDetach,
            titleVisibility: .visible
        ) {
            Button("Keep Vault and Leave Account") {
                Task {
                    do {
                        try await app.detachFromServer()
                        detachError = nil
                    } catch {
                        detachError = error.displayMessage
                    }
                }
            }
        } message: {
            Text(verbatim: LeaveAccount.explanation)
        }
    }
}

/// What leaving an account does, in the words every place that offers it uses.
enum LeaveAccount {
    static let explanation =
        "Everything stays on this Mac, and it stops syncing. You can register it under a new "
        + "address. Signing in to an existing account stays refused while this vault is here, "
        + "because vaults can’t merge."
}

struct ConflictsView: View {
    @Environment(AppModel.self) private var app
    @State private var error: String?

    private func title(_ entry: ConflictEntry) -> String {
        let vault = app.vault
        if let host = vault.host(entry.itemId) { return host.label }
        if let identity = vault.identity(entry.itemId) { return identity.label }
        if let key = vault.sshKey(entry.itemId) { return key.label }
        if let group = vault.group(entry.itemId) { return group.name }
        return entry.kind
    }

    var body: some View {
        List(app.vault.conflicts, id: \.conflictId) { entry in
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title(entry))
                Text(verbatim:
                    "\(entry.kind), kept "
                    + Date(timeIntervalSince1970: Double(entry.recordedAtMs) / 1000)
                    .formatted(date: .abbreviated, time: .shortened)
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                Text(verbatim: entry.direction.summary)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button(entry.direction.restoreTitle) {
                        run { try app.vault.restoreConflict(entry.conflictId) }
                    }
                    .help(entry.direction.restoreHelp)
                    Button(entry.direction.keepTitle) {
                        run { try app.vault.dismissConflict(entry.conflictId) }
                    }
                    .help(entry.direction.keepHelp)
                }
            }
            .padding(.vertical, 2)
        }
        .overlay {
            if app.vault.conflicts.isEmpty {
                ContentUnavailableView("No conflicts", systemImage: "checkmark.circle")
            }
        }
        .safeAreaInset(edge: .bottom) { FormError(message: error).padding(8) }
        .navigationTitle("Conflicts")
        .navigationSubtitle("Two edits met. The later one is current, and the other was kept here.")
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
