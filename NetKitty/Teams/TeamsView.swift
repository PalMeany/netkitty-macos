import SwiftUI

/// Teams: create one, invite people by link, join with a link, and manage members. In
/// Settings → Teams, and as a sheet from the Vaults menu.
struct TeamsManagementView: View {
    @Environment(AppModel.self) private var app
    @State private var selectedTeamId: String?
    /// For the offscreen renderer, which runs no tasks: what a team's page would load.
    private let preview: TeamPreview?
    @State private var newTeamName = ""
    @State private var joinLink = ""
    @State private var working = false
    @State private var error: String?
    @State private var notice: String?

    private var teams: TeamsModel { app.teams }
    private var signedIn: Bool { teams.isSignedIn() }

    init(selectedTeamId: String? = nil, preview: TeamPreview? = nil) {
        _selectedTeamId = State(initialValue: selectedTeamId)
        self.preview = preview
    }

    var body: some View {
        VStack(spacing: NK.space.lg) {
            if !signedIn {
                SettingsCard(title: "Teams") {
                    Text("Sign in to use teams. A team shares a vault between accounts on the same server, end-to-end encrypted.")
                        .font(NK.Fonts.body)
                        .foregroundStyle(NK.Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("teamsSignIn")
                }
            } else if app.isLocked {
                SettingsCard(title: "Teams") {
                    Text("Unlock NetKitty to manage your teams.")
                        .font(NK.Fonts.body)
                        .foregroundStyle(NK.Palette.secondaryText)
                }
            } else if let message = teams.unavailableMessage {
                SettingsCard(title: "Teams") {
                    Text(verbatim: message)
                        .font(NK.Fonts.body)
                        .foregroundStyle(NK.Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("teamsUnavailable")
                    Button("Try Again") { Task { await teams.refresh() } }
                        .buttonStyle(NKChipButtonStyle())
                }
            } else {
                teamList
                if let team = selectedTeamId.flatMap(teams.team) {
                    TeamDetail(team: team, preview: preview) { selectedTeamId = nil }
                        .id(team.id)
                }
                SettingsCard(
                    title: "What the server sees",
                    footer: "Items, team names and invite secrets are encrypted on your devices. The server sees who is in each team, their roles and email addresses, and who shares a terminal with whom."
                ) {
                    EmptyView()
                }
            }
        }
        .task(id: signedIn) {
            await teams.refresh()
            if selectedTeamId == nil { selectedTeamId = teams.teams.first?.id }
        }
    }

    private var teamList: some View {
        SettingsCard(title: "Your teams") {
            if teams.availability == .checking && teams.teams.isEmpty {
                ProgressView().controlSize(.small)
            } else if teams.teams.isEmpty {
                Text("You are not in a team yet. Create one, or join with an invite link someone sent you.")
                    .font(NK.Fonts.body)
                    .foregroundStyle(NK.Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(teams.teams, id: \.id) { team in
                TeamRow(team: team, isSelected: team.id == selectedTeamId) { selectedTeamId = team.id }
            }
            Divider().overlay(NK.Palette.subtleBorder)
            HStack(spacing: NK.space.sm) {
                NKField(symbol: "person.2", prompt: "New team name", text: $newTeamName, identifier: "newTeamName")
                    .onSubmit(create)
                Button("Create Team", action: create)
                    .buttonStyle(NKChipButtonStyle())
                    .disabled(working || newTeamName.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("createTeam")
            }
            HStack(spacing: NK.space.sm) {
                NKField(symbol: "link", prompt: "Paste an invite link", text: $joinLink, identifier: "inviteLink")
                    .onSubmit(join)
                Button("Join", action: join)
                    .buttonStyle(NKChipButtonStyle())
                    .disabled(working || ShareLink.kind(of: joinLink) != .teamInvite)
                    .accessibilityIdentifier("joinTeam")
            }
            if !joinLink.isEmpty, ShareLink.kind(of: joinLink) != .teamInvite {
                Text("That is not a team invite link. It looks like …/team-invite#…")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
            }
            if let notice {
                Text(verbatim: notice)
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            FormError(message: error)
        }
    }

    private func create() {
        let name = newTeamName
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty, !working else { return }
        run {
            let team = try await teams.create(name: name)
            newTeamName = ""
            selectedTeamId = team.id
            notice = nil
        }
    }

    private func join() {
        let link = joinLink
        guard ShareLink.kind(of: link) == .teamInvite, !working else { return }
        run {
            let teamId = try await teams.accept(link: link)
            joinLink = ""
            selectedTeamId = teamId
            notice = teams.team(teamId)?.pending == false
                ? "You joined the team."
                : "You accepted the invite. The team’s vault arrives once an admin’s NetKitty is online to hand over the key."
        }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                try await action()
            } catch {
                self.error = error.displayMessage
            }
        }
    }
}

private struct TeamRow: View {
    let team: TeamRecord
    let isSelected: Bool
    let action: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        Button(action: action) {
            HStack(spacing: NK.space.md) {
                SymbolBadge(symbol: "person.2.fill", color: NK.Palette.accentFill, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: app.teams.displayName(of: team))
                        .font(NK.Fonts.bodyMedium)
                        .foregroundStyle(NK.Palette.text)
                    Text(verbatim: team.pending ? "Waiting for the key from an admin" : team.role.title)
                        .font(NK.Fonts.caption)
                        .foregroundStyle(NK.Palette.secondaryText)
                }
                Spacer()
                if team.pending { NKStatusTag(text: "Pending", color: NK.Palette.warning) }
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(NK.Palette.tertiaryText)
            }
            .padding(.horizontal, NK.space.sm)
            .frame(height: 44)
            .background(
                RoundedRectangle(cornerRadius: NK.radius.md)
                    .fill(isSelected ? NK.Palette.selected : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("teamRow")
    }
}

/// One team: its members, open invites, a new invite, and leaving or deleting.
/// What a team's page shows before it loads, for the offscreen renderer.
struct TeamPreview {
    var members: [TeamMemberRecord] = []
    var invites: [TeamInviteRecord] = []
    var issuedLink: String?
}

private struct TeamDetail: View {
    let team: TeamRecord
    let onGone: () -> Void
    @Environment(AppModel.self) private var app
    @State private var members: [TeamMemberRecord] = []
    @State private var invites: [TeamInviteRecord] = []
    @State private var loading = true
    @State private var inviteEmail = ""
    @State private var inviteRole: TeamRoleKind = .member
    @State private var issuedLink: String?
    @State private var removing: TeamMemberRecord?
    @State private var confirmLeave = false
    @State private var confirmDelete = false
    @State private var working = false
    @State private var error: String?

    init(team: TeamRecord, preview: TeamPreview?, onGone: @escaping () -> Void) {
        self.team = team
        self.onGone = onGone
        if let preview {
            _members = State(initialValue: preview.members)
            _invites = State(initialValue: preview.invites)
            _issuedLink = State(initialValue: preview.issuedLink)
            _loading = State(initialValue: false)
        }
    }

    private var teams: TeamsModel { app.teams }
    private var name: String { teams.displayName(of: team) }
    private var canManage: Bool { team.role.canManageMembers && !team.pending }

    var body: some View {
        SettingsCard(title: name) {
            if team.rotationDue {
                Text("The team key is due to change after someone left. An admin’s NetKitty does this on its next team sync.")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if loading {
                ProgressView().controlSize(.small)
            }
            ForEach(members, id: \.accountId) { member in
                memberRow(member)
            }
            if !invites.isEmpty {
                Text("Open invites").font(NK.Fonts.bodyMedium).foregroundStyle(NK.Palette.text)
                ForEach(invites, id: \.id) { invite in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: invite.email).font(NK.Fonts.body).foregroundStyle(NK.Palette.text)
                            Text(verbatim: "\(invite.role.title) · expires \(Self.dateText(invite.expiresAt))")
                                .font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
                        }
                        Spacer()
                        if canManage {
                            Button("Revoke") { revoke(invite) }
                                .buttonStyle(NKChipButtonStyle(tint: NK.Palette.danger))
                        }
                    }
                }
            }
            FormError(message: error)
        }
        if canManage { inviteCard }
        SettingsCard(
            title: team.role == .owner ? "Delete the team" : "Leave the team",
            footer: team.role == .owner
                ? "Deleting removes the team and its vault from the server for everyone. Copies people already synced stay on their devices."
                : "Leaving removes the team’s vault from this Mac. The team key changes, so you won’t see anything added after you leave."
        ) {
            HStack {
                Spacer()
                if team.role == .owner {
                    Button("Delete Team…", role: .destructive) { confirmDelete = true }
                        .buttonStyle(NKChipButtonStyle(tint: NK.Palette.danger))
                } else {
                    Button("Leave Team…", role: .destructive) { confirmLeave = true }
                        .buttonStyle(NKChipButtonStyle(tint: NK.Palette.danger))
                }
            }
        }
        .task(id: team.id) { await load() }
        .alert(
            "Remove \(removing?.email ?? "this member")?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { member in
            Button("Remove", role: .destructive) { remove(member) }
        } message: { _ in
            Text("The team key changes and every item is sealed again, so they can’t read anything added or edited from now on. They keep whatever they already synced, including passwords and keys. Change those if it matters.")
        }
        .alert("Leave \(name)?", isPresented: $confirmLeave) {
            Button("Leave", role: .destructive, action: leave)
        } message: {
            Text("The team’s vault is removed from this Mac. To come back you need a new invite.")
        }
        .alert("Delete \(name)?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive, action: delete)
        } message: {
            Text("This deletes the team and its vault for every member. It can’t be undone.")
        }
    }

    private func memberRow(_ member: TeamMemberRecord) -> some View {
        HStack(spacing: NK.space.md) {
            Image(systemName: member.pending ? "clock" : (member.verified ? "checkmark.seal.fill" : "exclamationmark.triangle.fill"))
                .foregroundStyle(member.pending ? NK.Palette.secondaryText : (member.verified ? NK.Palette.success : NK.Palette.warning))
                .frame(width: 18)
                .help(member.stateLine)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: member.email).font(NK.Fonts.body).foregroundStyle(NK.Palette.text).lineLimit(1)
                Text(verbatim: member.stateLine + (member.pending ? "" : " · key \(String(member.publicKey.prefix(10)))…"))
                    .font(NK.Fonts.caption)
                    .foregroundStyle(member.verified || member.pending ? NK.Palette.secondaryText : NK.Palette.warning)
                    .lineLimit(1)
                    .help("Compare this key with \(member.email) over another channel to be sure it is theirs.")
            }
            Spacer()
            if canManage && team.role.canManage(member.role) {
                Menu(member.role.title) {
                    ForEach(TeamRoleKind.assignable.filter { team.role.canManage($0) }, id: \.self) { role in
                        Button {
                            setRole(member, role)
                        } label: {
                            if role == member.role { Label(role.title, systemImage: "checkmark") } else { Text(role.title) }
                        }
                    }
                    Divider()
                    Button("Remove from Team…", role: .destructive) { removing = member }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityIdentifier("memberRole")
            } else {
                NKStatusTag(text: member.role.title)
            }
        }
        .frame(minHeight: 34)
    }

    private var inviteCard: some View {
        SettingsCard(title: "Invite someone") {
            HStack(spacing: NK.space.sm) {
                NKField(symbol: "envelope", prompt: "Email address", text: $inviteEmail, identifier: "inviteEmail")
                Menu(inviteRole.title) {
                    ForEach(TeamRoleKind.assignable.filter { team.role.canManage($0) }, id: \.self) { role in
                        Button("\(role.title): \(role.summary)") { inviteRole = role }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Button("Create Link", action: invite)
                    .buttonStyle(NKChipButtonStyle())
                    .disabled(working || !inviteEmail.contains("@"))
                    .accessibilityIdentifier("createInvite")
            }
            if let issuedLink {
                VStack(alignment: .leading, spacing: NK.space.sm) {
                    HStack(spacing: NK.space.sm) {
                        Text(verbatim: issuedLink)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(NK.Palette.text)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(issuedLink, forType: .string)
                        }
                        .buttonStyle(NKChipButtonStyle())
                        .accessibilityIdentifier("copyInvite")
                    }
                    .padding(NK.space.sm)
                    .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(NK.Palette.selected))
                    Label {
                        Text("No email is sent. Send this link yourself, privately: a direct message or in person, not through anything the NetKitty server runs. It holds the secret that proves the invitee’s key, so whoever has it first can join in their place. It works once, for 7 days.")
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "lock.shield").foregroundStyle(NK.Palette.warning)
                    }
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
                }
                .accessibilityIdentifier("issuedInvite")
            } else {
                Text("You get a link to send. They sign in with that email address, paste it in Teams, and get the team’s vault once your NetKitty confirms them.")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private static func dateText(_ iso: String) -> String {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = parser.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
        guard let date else { return iso }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            members = try await teams.members(of: team.id)
            invites = canManage ? try await teams.invites(of: team.id) : []
        } catch {
            self.error = error.displayMessage
        }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                try await action()
            } catch {
                self.error = error.displayMessage
            }
        }
    }

    private func invite() {
        let email = inviteEmail
        let role = inviteRole
        run {
            issuedLink = try await teams.invite(teamId: team.id, email: email, role: role)
            inviteEmail = ""
            invites = try await teams.invites(of: team.id)
        }
    }

    private func revoke(_ invite: TeamInviteRecord) {
        run {
            try await teams.revokeInvite(teamId: team.id, inviteId: invite.id)
            invites = try await teams.invites(of: team.id)
        }
    }

    private func setRole(_ member: TeamMemberRecord, _ role: TeamRoleKind) {
        guard role != member.role else { return }
        run {
            try await teams.setRole(teamId: team.id, member: member, to: role)
            members = try await teams.members(of: team.id)
        }
    }

    private func remove(_ member: TeamMemberRecord) {
        run {
            try await teams.remove(teamId: team.id, member: member)
            members = try await teams.members(of: team.id)
        }
    }

    private func leave() {
        run {
            try await teams.leave(teamId: team.id)
            onGone()
        }
    }

    private func delete() {
        run {
            try await teams.delete(teamId: team.id)
            onGone()
        }
    }
}

/// Teams as a sheet over the main window.
struct TeamsSheet: View {
    var selectedTeamId: String? = nil
    var preview: TeamPreview? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Teams").font(NK.Fonts.title).foregroundStyle(NK.Palette.text)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(NKToolbarButtonStyle(prominent: true))
            }
            .padding(.horizontal, 20)
            .frame(height: 52)
            Divider().overlay(NK.Palette.subtleBorder)
            NKScrollView {
                TeamsManagementView(selectedTeamId: selectedTeamId, preview: preview)
                    .padding(20)
            }
        }
        .frame(width: 640, height: 620)
        .background(NK.Palette.app)
    }
}
