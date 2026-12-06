import SwiftUI

/// What the main window's team sheets show. The menus, the tab bar and the cards set it;
/// `teamSheets()` on the main window presents it.
@MainActor
@Observable
final class TeamRequests {
    static let shared = TeamRequests()

    /// The Teams sheet: create, invite, join and manage teams.
    var manageTeams = false
    /// Share to Team, for this host ID.
    var shareHost: String?
    /// Share Session, for this pane of the active tab.
    var shareSession: UUID?
    /// Join Shared Session, from the File menu or the palette.
    var joinSession = false
}

/// The chevron beside the Vaults tab, as in Termius: Personal and every team vault, and a
/// way to the Teams sheet.
struct VaultSwitcherMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(\.chrome) private var chrome
    @State private var error: String?

    var body: some View {
        Menu {
            if app.vault.hasTeamVaults {
                ForEach(app.vault.vaults, id: \.id) { vault in
                    Button {
                        select(vault.id)
                    } label: {
                        let title = app.vault.title(of: vault) + (vault.writable ? "" : " (read only)")
                        if vault.id == app.vault.selectedVaultId {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Label(title, systemImage: vault.role == "owner" ? "person" : "person.2")
                        }
                    }
                }
                Divider()
            }
            Button("Teams…") { TeamRequests.shared.manageTeams = true }
            Button("Join Shared Session…") { TeamRequests.shared.joinSession = true }
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .semibold))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .foregroundStyle(chrome.secondaryText)
        .frame(width: 24, height: 28)
        .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(chrome.surface))
        .help(helpText)
        .accessibilityLabel("Choose Vault")
        .accessibilityIdentifier("vaultSwitcher")
        .alert("Can’t switch vaults", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: error ?? "")
        }
    }

    private var helpText: String {
        guard let vault = app.vault.selectedVault else { return "Vaults and teams" }
        return "Showing \(app.vault.title(of: vault))"
    }

    private func select(_ id: String) {
        do {
            try app.vault.selectVault(id)
        } catch {
            self.error = error.displayMessage
        }
    }
}

/// The vault in view, at the top of the Vaults sidebar, once there is more than one. A
/// click lists the vaults.
struct VaultScopeHeader: View {
    @Environment(AppModel.self) private var app
    @State private var choosing = false
    @State private var hovering = false

    var body: some View {
        if app.vault.hasTeamVaults, let vault = app.vault.selectedVault {
            Button {
                choosing.toggle()
            } label: {
                HStack(spacing: NK.space.sm) {
                    Image(systemName: vault.role == "owner" ? "person.crop.circle" : "person.2.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(NK.Palette.accent)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: app.vault.title(of: vault))
                            .font(NK.Fonts.bodyMedium)
                            .foregroundStyle(NK.Palette.text)
                            .lineLimit(1)
                        Text(verbatim: Self.kind(of: vault))
                            .font(NK.Fonts.micro)
                            .foregroundStyle(NK.Palette.secondaryText)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(NK.Palette.tertiaryText)
                }
                .padding(.horizontal, NK.space.sm)
                .frame(height: 40)
                .background(
                    RoundedRectangle(cornerRadius: NK.radius.md)
                        .fill(hovering ? NK.Palette.hover : NK.Palette.surface))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .popover(isPresented: $choosing, arrowEdge: .trailing) { list }
            .padding(.bottom, NK.space.sm)
            .accessibilityLabel("Vault: \(app.vault.title(of: vault))")
            .accessibilityHint("Choose another vault")
            .accessibilityIdentifier("vaultScope")
        }
    }

    private static func kind(of vault: VaultRecord) -> String {
        if vault.role == "owner" { return "Your vault" }
        return vault.writable ? "Team vault" : "Read only"
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(app.vault.vaults, id: \.id) { other in
                Button {
                    try? app.vault.selectVault(other.id)
                    choosing = false
                } label: {
                    HStack(spacing: NK.space.sm) {
                        Image(systemName: other.role == "owner" ? "person.crop.circle" : "person.2")
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(verbatim: app.vault.title(of: other)).font(NK.Fonts.body)
                            Text(verbatim: Self.kind(of: other)).font(NK.Fonts.micro)
                                .foregroundStyle(NK.Palette.secondaryText)
                        }
                        Spacer()
                        if other.id == app.vault.selectedVaultId {
                            Image(systemName: "checkmark").foregroundStyle(NK.Palette.accent)
                        }
                    }
                    .padding(.horizontal, NK.space.sm)
                    .frame(height: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Divider().padding(.vertical, 4)
            Button {
                choosing = false
                TeamRequests.shared.manageTeams = true
            } label: {
                Label("Teams…", systemImage: "gearshape")
                    .padding(.horizontal, NK.space.sm)
                    .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(NK.Palette.text)
        .padding(NK.space.sm)
        .frame(width: 240)
    }
}

/// Under the toolbar of a read-only team vault.
struct ReadOnlyVaultNote: View {
    var body: some View {
        HStack(spacing: NK.space.sm) {
            Image(systemName: "eye")
            Text("You can see and connect to this team’s items, but not change them. Ask a team owner or admin for edit access.")
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(NK.Fonts.caption)
        .foregroundStyle(NK.Palette.secondaryText)
        .padding(.horizontal, NK.space.xl)
        .padding(.vertical, NK.space.sm)
        .background(NK.Palette.accentSoft.opacity(0.5))
        .accessibilityIdentifier("readOnlyVault")
    }
}

/// Team sync refused something: a key or a member that failed its check. That can mean
/// the server is misbehaving, so it stays until dismissed.
struct TeamRefusalBanner: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let refusals = app.teams.refusals
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.shield.fill")
                .font(.title3)
                .foregroundStyle(NK.Palette.warning)
            VStack(alignment: .leading, spacing: 2) {
                Text("Team sync refused a change")
                    .font(NK.Fonts.bodyMedium)
                    .foregroundStyle(NK.Palette.text)
                ForEach(refusals.prefix(3)) { refusal in
                    Text(verbatim: "\(app.teams.teamName(for: refusal)): \(refusal.reason)")
                        .font(NK.Fonts.caption)
                        .foregroundStyle(NK.Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if refusals.count > 3 {
                    Text(verbatim: "and \(refusals.count - 3) more")
                        .font(NK.Fonts.caption)
                        .foregroundStyle(NK.Palette.secondaryText)
                }
                Text("NetKitty kept your vault as it was. A key or member that fails its check can mean the server is misbehaving; ask your team admin before trusting new members.")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Dismiss") { app.teams.dismissRefusals() }
                .buttonStyle(NKChipButtonStyle())
        }
        .padding(12)
        .background(NK.Palette.warning.opacity(0.12))
        .overlay(alignment: .bottom) { Rectangle().fill(NK.Palette.warning.opacity(0.4)).frame(height: 1) }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("teamRefusals")
    }
}
