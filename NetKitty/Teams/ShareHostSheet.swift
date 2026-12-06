import SwiftUI

/// The small tag on a host card that was shared with a team.
struct TeamBadge: View {
    let name: String

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "person.2.fill")
                .font(.system(size: 8, weight: .semibold))
            Text(verbatim: name)
                .font(NK.Fonts.micro)
                .lineLimit(1)
        }
        .foregroundStyle(NK.Palette.accent)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Capsule().fill(NK.Palette.accentSoft))
        .fixedSize()
        .help("Shared with \(name)")
        .accessibilityLabel("Shared with \(name)")
    }
}

/// "Share to Team…" in a host's menus. Hidden for a local vault.
struct ShareHostMenuItem: View {
    let host: HostRecord
    @Environment(AppModel.self) private var app

    var body: some View {
        if app.teams.isSignedIn(), !host.itemId.isEmpty {
            Button("Share to Team…", systemImage: "person.2") {
                TeamRequests.shared.shareHost = host.itemId
            }
            // A team host is shared already; the copy would go into the same team.
            .disabled(app.vault.vaultId(of: host.itemId).map { $0 != app.vault.personalVault?.id } ?? false)
        }
    }
}

/// Share to Team: pick a team, choose whether the credentials go too, and copy the host
/// into the team's vault.
struct ShareHostSheet: View {
    let hostId: String
    /// The team picked at first. The sheet picks the first team itself when it loads.
    var initialTeamId: String? = nil
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var pickedTeamId: String?
    @State private var withCredentials = false
    @State private var working = false
    @State private var error: String?
    @State private var done: String?

    private var host: HostRecord? { app.vault.host(hostId) }
    private var teamId: String? { pickedTeamId ?? initialTeamId }
    private var teams: [TeamRecord] { app.teams.writableTeams }

    var body: some View {
        ImportSheet(
            title: "Share to Team",
            subtitle: host.map { "A copy of \($0.label) goes into the team’s vault. Edits to that copy reach everyone in the team." }
                ?? "This host is gone.",
            width: 520
        ) {
            VStack(alignment: .leading, spacing: NK.space.md) {
                content
            }
            .padding(20)
        } buttons: {
            HStack {
                Spacer()
                Button(done == nil ? "Cancel" : "Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(NKToolbarButtonStyle(prominent: true))
                if done == nil {
                    Button(working ? "Sharing…" : "Share", action: share)
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(NKPrimaryButtonStyle())
                        .disabled(working || teamId == nil || host == nil)
                        .accessibilityIdentifier("shareHostConfirm")
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .task {
            if !app.teams.isAvailable { await app.teams.refresh() }
            if teamId == nil { pickedTeamId = teams.first?.id }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let message = app.teams.unavailableMessage {
            Text(verbatim: message)
                .font(NK.Fonts.body)
                .foregroundStyle(NK.Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        } else if app.teams.availability == .checking && teams.isEmpty {
            ProgressView().controlSize(.small)
        } else if teams.isEmpty {
            Text("You are not in a team you can add hosts to. Create one, or ask for the Member role, in Teams.")
                .font(NK.Fonts.body)
                .foregroundStyle(NK.Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Teams…") {
                dismiss()
                TeamRequests.shared.manageTeams = true
            }
            .buttonStyle(NKChipButtonStyle())
        } else if let done {
            Label {
                Text(verbatim: done)
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(NK.Palette.success)
            }
            .font(NK.Fonts.body)
            .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: NK.space.xs) {
                Text("Team").font(NK.Fonts.bodyMedium).foregroundStyle(NK.Palette.text)
                ForEach(teams, id: \.id) { team in
                    Button {
                        pickedTeamId = team.id
                    } label: {
                        HStack(spacing: NK.space.sm) {
                            Image(systemName: teamId == team.id ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(teamId == team.id ? NK.Palette.accent : NK.Palette.tertiaryText)
                            Text(verbatim: app.teams.displayName(of: team))
                                .foregroundStyle(NK.Palette.text)
                            Spacer()
                            Text(verbatim: team.role.title)
                                .font(NK.Fonts.caption)
                                .foregroundStyle(NK.Palette.secondaryText)
                        }
                        .font(NK.Fonts.body)
                        .padding(.horizontal, NK.space.sm)
                        .frame(height: 32)
                        .background(
                            RoundedRectangle(cornerRadius: NK.radius.md)
                                .fill(teamId == team.id ? NK.Palette.selected : NK.Palette.surface))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(alignment: .top, spacing: NK.space.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Share credentials too").font(NK.Fonts.bodyMedium).foregroundStyle(NK.Palette.text)
                    Text(
                        withCredentials
                            ? "The password and SSH key go with the host. Everyone in the team can use them, and anyone removed later keeps what they already synced."
                            : "Only the address and username go. Each person signs in with their own password or key."
                    )
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Toggle("", isOn: $withCredentials)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .tint(NK.Palette.accentFill)
                    .accessibilityLabel("Share credentials too")
                    .accessibilityIdentifier("shareWithCredentials")
            }
            Text("Groups, jump hosts and the startup snippet stay behind, because the team can’t see your vault.")
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.tertiaryText)
                .fixedSize(horizontal: false, vertical: true)
            FormError(message: error)
        }
    }

    private func share() {
        guard let teamId, let host else { return }
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                try await app.teams.share(hostId: hostId, teamId: teamId, withCredentials: withCredentials)
                let name = app.teams.team(teamId).map(app.teams.displayName(of:)) ?? "the team"
                done = "\(host.label) is now in \(name)’s vault"
                    + (withCredentials ? ", with its credentials." : ", without credentials.")
            } catch {
                self.error = error.displayMessage
            }
        }
    }
}
