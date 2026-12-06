import SwiftUI

enum VaultSection: Hashable {
    case hosts, keychain, forwards, snippets, knownHosts, logs, conflicts
}

/// The Vaults tab: the section sidebar, the section, and the inspector on the right.
struct MainView: View {
    @Environment(AppModel.self) private var app
    @State private var section: VaultSection = .hosts
    @State private var groupId: String?
    @State private var inspected: Inspected?
    /// The id a draft host open in the inspector was saved as.
    @State private var savedDraftId: String?

    var body: some View {
        HStack(spacing: 0) {
            VaultSidebar(section: $section)
            Divider().overlay(NK.Palette.subtleBorder)
            VStack(spacing: 0) {
                if let warning = app.sync.integrityWarning {
                    IntegrityBanner(warning: warning) { app.sync.dismissIntegrityWarning() }
                }
                if !app.teams.refusals.isEmpty { TeamRefusalBanner() }
                if app.vault.isViewReadOnly { ReadOnlyVaultNote() }
                Group {
                    switch section {
                    case .hosts: HostsScreen(groupId: $groupId, inspected: $inspected)
                    case .keychain: KeychainScreen()
                    case .forwards: ForwardsView()
                    case .snippets: SnippetsScreen()
                    case .knownHosts: KnownHostsView()
                    case .logs: LogsScreen()
                    case .conflicts: ConflictsView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let inspected, section == .hosts {
                Divider().overlay(NK.Palette.subtleBorder)
                inspector(for: inspected)
                    // A draft keeps its inspector once it is saved, so what is typed stays.
                    .id(inspected.id == savedDraftId ? "host:new" : inspected.id)
                    .transition(.move(edge: .trailing))
            }
        }
        .background(NK.Palette.app)
        .animation(.easeOut(duration: NK.T.Motion.panel), value: inspected?.id)
        .onChange(of: section) { _, _ in inspected = nil }
        .onChange(of: inspected?.id) { _, id in
            if id != savedDraftId { savedDraftId = nil }
        }
        .onChange(of: MainWindowRequests.shared.section) { _, requested in
            if let requested {
                MainWindowRequests.shared.section = nil
                // Going somewhere from the menu closes an open palette, as picking from it does.
                MainWindowRequests.shared.palette = nil
                section = requested
            }
        }
        .onChange(of: MainWindowRequests.shared.editHost) { _, hostId in
            if let hostId { edit(hostId) }
        }
        .onAppear {
            if let requested = MainWindowRequests.shared.section {
                MainWindowRequests.shared.section = nil
                MainWindowRequests.shared.palette = nil
                section = requested
            }
            if let hostId = MainWindowRequests.shared.editHost { edit(hostId) }
        }
    }

    /// Opens a host in the inspector. Changing the section clears the inspector, so that
    /// waits for the change to land.
    private func edit(_ hostId: String) {
        MainWindowRequests.shared.editHost = nil
        guard let host = app.vault.host(hostId) else { return }
        if section != .hosts {
            section = .hosts
            Task { @MainActor in inspected = .host(host) }
        } else {
            inspected = .host(host)
        }
    }

    @ViewBuilder
    private func inspector(for item: Inspected) -> some View {
        switch item {
        case .host(let record, let username, let connect):
            HostInspector(
                record: record, username: username, connectWhenSaved: connect,
                onSaved: { saved in
                    // The saved host's card takes the place of the draft's.
                    savedDraftId = "host:" + saved.itemId
                    inspected = .host(saved, connectWhenSaved: connect)
                }
            ) {
                inspected = nil
            }
        case .group(let record):
            GroupInspector(record: record) { inspected = nil }
        }
    }
}

/// The section list on the left of Vaults, with sync state at its foot.
struct VaultSidebar: View {
    @Binding var section: VaultSection
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            VaultScopeHeader()
            item(.hosts, "Hosts", "server.rack", id: "sidebarHosts")
            item(.keychain, "Keychain", "key", id: "sidebarKeychain")
            item(.forwards, "Port Forwarding", "arrow.left.arrow.right", id: "sidebarForwards")
            item(.snippets, "Snippets", "curlybraces", id: "sidebarSnippets")
            item(.knownHosts, "Known Hosts", "checkmark.shield", id: "sidebarKnownHosts")
            item(.logs, "Logs", "clock", id: "sidebarLogs")
            if !app.vault.conflicts.isEmpty {
                item(.conflicts, "Conflicts", "exclamationmark.arrow.triangle.2.circlepath",
                     badge: app.vault.conflicts.count, id: "sidebarConflicts")
            }
            Spacer()
            SyncFooter()
        }
        .padding(.top, NK.space.md)
        .padding(.bottom, NK.space.sm)
        .padding(.horizontal, NK.space.sm)
        .frame(width: NK.size.sidebarWidth)
        .frame(maxHeight: .infinity)
        .background(NK.Palette.sidebar)
    }

    private func item(
        _ target: VaultSection, _ title: String, _ symbol: String, badge: Int = 0, id: String
    ) -> some View {
        SidebarButton(
            title: title, symbol: symbol, badge: badge, isSelected: section == target
        ) {
            section = target
        }
        .accessibilityIdentifier(id)
    }
}

private struct SidebarButton: View {
    let title: String
    let symbol: String
    let badge: Int
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: NK.space.sm) {
                Image(systemName: symbol)
                    .font(.system(size: 15))
                    .frame(width: 20)
                Text(verbatim: title)
                    .font(NK.Fonts.body)
                Spacer(minLength: 0)
                if badge > 0 {
                    Text("\(badge)")
                        .font(NK.Fonts.micro)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(NK.Palette.warning.opacity(0.3)))
                }
            }
            .foregroundStyle(isSelected ? NK.Palette.text : NK.Palette.text.opacity(0.82))
            .padding(.horizontal, NK.space.sm)
            .frame(height: 34)
            .background(
                RoundedRectangle(cornerRadius: NK.radius.md)
                    .fill(isSelected ? NK.Palette.selected : (hovering ? NK.Palette.hover : .clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        // Its name, not its symbol's, with the count of conflicts when there are any.
        .accessibilityLabel(badge > 0 ? "\(title), \(badge)" : title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}


