import AppKit
import SwiftUI

// MARK: Glue

extension SessionManager {
    /// A terminal pane in any tab.
    func pane(_ id: UUID) -> TerminalTab? {
        for tab in tabs.values {
            if let pane = tab.orderedPanes.first(where: { $0.model.id == id }) { return pane }
        }
        return nil
    }

    /// Only a live SSH shell is shared: a shell on this Mac would hand the Mac itself to
    /// whoever may type, and someone else's session is not this account's to share.
    func canShare(_ pane: TerminalTab) -> Bool {
        pane.model.isLive && !pane.model.isLocal && app.teams.isSignedIn()
    }

    /// Shares a pane: what it shows and its size go to the share, and viewers' keys that
    /// the share lets through go to its shell.
    @discardableResult
    func startSharing(paneId: UUID, settings: ShareSettings) -> MultiplayerShare? {
        guard let pane = pane(paneId), let backend = app.multiplayer.backend else { return nil }
        let share = app.multiplayer.makeShare(paneId: paneId, title: pane.model.title)
        let model = pane.model
        let view = pane.view
        share.writeToShell = { [weak model] bytes in model?.send(bytes) }
        share.currentSize = { [weak view] in view?.reportedSize ?? (cols: 80, rows: 25) }
        view.onShown = { [weak share] bytes in share?.terminalOutput(bytes) }
        view.onResized = { [weak share] cols, rows in share?.terminalResized(cols: cols, rows: rows) }
        pane.onClose = { [weak share] in share?.stop(reason: "The terminal was closed.") }
        Task { await share.start(backend: backend, settings: settings) }
        return share
    }

    /// Opens someone else's shared session in a new tab. Returns why it could not.
    @discardableResult
    func openSharedSession(_ target: MultiplayerViewer.Target) -> String? {
        guard app.teams.isSignedIn() else {
            return "Sign in to join a shared session. Viewers need an account on the same server as the owner."
        }
        do {
            let viewer = try app.multiplayer.makeViewer(target)
            let terminal = TerminalTab(
                shell: viewer, label: "Shared session", pool: app.pool, settings: app.terminalSettings)
            let view = terminal.view
            viewer.onRemoteResize = { [weak view] cols, rows in view?.resize(cols: cols, rows: rows) }
            app.multiplayer.viewerPanes.insert(terminal.model.id)
            openTab(with: terminal)
            return nil
        } catch {
            return error.displayMessage
        }
    }
}

// MARK: Share Session

/// Share Session: the choices before sharing, then the link and who is watching.
struct ShareSessionSheet: View {
    let paneId: UUID
    @Environment(AppModel.self) private var app
    @Environment(SessionManager.self) private var sessions
    @Environment(\.dismiss) private var dismiss
    @State private var settings = ShareSettings()
    @State private var members: [TeamMemberRecord] = []

    private var share: MultiplayerShare? { app.multiplayer.share(for: paneId) }
    private var pane: TerminalTab? { sessions.pane(paneId) }

    var body: some View {
        ImportSheet(
            title: "Share Session",
            subtitle: subtitle,
            width: 560
        ) {
            NKScrollView {
                VStack(alignment: .leading, spacing: NK.space.lg) {
                    if let share, share.state != .starting {
                        LiveShareView(share: share)
                    } else if let share {
                        HStack(spacing: NK.space.sm) {
                            ProgressView().controlSize(.small)
                            Text("Starting…").font(NK.Fonts.body).foregroundStyle(NK.Palette.secondaryText)
                        }
                        .accessibilityLabel("Starting \(share.title)")
                    } else if let pane, !sessions.canShare(pane) {
                        Text(reasonNotShareable(pane))
                            .font(NK.Fonts.body)
                            .foregroundStyle(NK.Palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        ShareOptionsForm(settings: $settings, members: members)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .frame(maxHeight: 460)
        } buttons: {
            HStack {
                if let share, share.isLive {
                    Button("Stop Sharing", role: .destructive) { share.stop() }
                        .buttonStyle(NKChipButtonStyle(tint: NK.Palette.danger))
                        .accessibilityIdentifier("stopSharing")
                }
                Spacer()
                if let share, share.isOver, let pane, sessions.canShare(pane) {
                    Button("Share Again") { app.multiplayer.forget(paneId: share.paneId) }
                        .buttonStyle(NKChipButtonStyle())
                }
                if share == nil, let pane, sessions.canShare(pane) {
                    Button("Cancel") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .buttonStyle(NKToolbarButtonStyle(prominent: true))
                    Button("Start Sharing") { sessions.startSharing(paneId: paneId, settings: settings) }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(NKPrimaryButtonStyle())
                        .disabled(!settings.canStart)
                        .accessibilityIdentifier("startSharing")
                } else {
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .buttonStyle(NKToolbarButtonStyle(prominent: true))
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .task { await loadMembers() }
    }

    private var subtitle: String {
        let title = share?.title ?? pane?.model.title ?? "This terminal"
        return "People you let in watch \(title) live, end-to-end encrypted. They need an account on your server."
    }

    private func reasonNotShareable(_ pane: TerminalTab) -> String {
        if !app.teams.isSignedIn() { return "Sign in to share a session. Sharing goes through your NetKitty server." }
        if pane.model.isLocal { return "Only SSH sessions can be shared. Sharing a shell on this Mac would hand the Mac to whoever may type." }
        return "Connect first: only a live session can be shared."
    }

    /// Team members to offer the share to directly, without a link.
    private func loadMembers() async {
        guard share == nil, app.teams.isSignedIn() else { return }
        if !app.teams.isAvailable { await app.teams.refresh() }
        let me = app.status?.accountId
        var seen = Set<String>()
        var found: [TeamMemberRecord] = []
        for team in app.teams.teams where !team.pending {
            guard let listed = try? await app.teams.members(of: team.id) else { continue }
            for member in listed where !member.pending && member.accountId != me && seen.insert(member.accountId).inserted {
                found.append(member)
            }
        }
        members = found.sorted { $0.email.localizedStandardCompare($1.email) == .orderedAscending }
    }
}

/// What the owner chooses before sharing.
struct ShareOptionsForm: View {
    @Binding var settings: ShareSettings
    let members: [TeamMemberRecord]

    var body: some View {
        VStack(alignment: .leading, spacing: NK.space.lg) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Make a link").font(NK.Fonts.bodyMedium).foregroundStyle(NK.Palette.text)
                    Text("Anyone signed in to your server who has the link can watch.")
                        .font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
                }
                Spacer()
                Toggle("", isOn: $settings.allowLink)
                    .toggleStyle(.switch).labelsHidden().tint(NK.Palette.accentFill)
                    .accessibilityLabel("Make a link")
                    .accessibilityIdentifier("shareAllowLink")
            }
            VStack(alignment: .leading, spacing: NK.space.xs) {
                Text("Ends after").font(NK.Fonts.bodyMedium).foregroundStyle(NK.Palette.text)
                HStack(spacing: 6) {
                    ForEach(ShareSettings.Expiry.allCases) { expiry in
                        Button(expiry.title) { settings.expiry = expiry }
                            .buttonStyle(ChoiceChipStyle(selected: settings.expiry == expiry))
                    }
                }
            }
            VStack(alignment: .leading, spacing: NK.space.xs) {
                Text("Who can type").font(NK.Fonts.bodyMedium).foregroundStyle(NK.Palette.text)
                ForEach(ShareSettings.Typing.allCases) { typing in
                    Button {
                        settings.typing = typing
                    } label: {
                        HStack(alignment: .top, spacing: NK.space.sm) {
                            Image(systemName: settings.typing == typing ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(settings.typing == typing ? NK.Palette.accent : NK.Palette.tertiaryText)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(typing.title).font(NK.Fonts.body).foregroundStyle(NK.Palette.text)
                                Text(Self.detail(typing)).font(NK.Fonts.caption)
                                    .foregroundStyle(typing == .everyone ? NK.Palette.warning : NK.Palette.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if !members.isEmpty {
                VStack(alignment: .leading, spacing: NK.space.xs) {
                    Text("Offer to team members").font(NK.Fonts.bodyMedium).foregroundStyle(NK.Palette.text)
                    Text("They find it under Join Shared Session, without a link.")
                        .font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
                    ForEach(members, id: \.accountId) { member in
                        memberRow(member)
                    }
                }
            }
            if !settings.canStart {
                Text("Make a link or offer it to someone, or nobody can join.")
                    .font(NK.Fonts.caption).foregroundStyle(NK.Palette.warning)
            }
            Label {
                Text("Viewers see everything this terminal shows from now on, including passwords a program echoes. Up to 16 people can watch, and the server can see who joins.")
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "eye")
            }
            .font(NK.Fonts.caption)
            .foregroundStyle(NK.Palette.secondaryText)
        }
    }

    private static func detail(_ typing: ShareSettings.Typing) -> String {
        switch typing {
        case .nobody: "Everyone else only watches. Their keys never reach your shell."
        case .chosen: "Everyone starts watching; you turn typing on for each person."
        case .everyone: "Whoever joins can type into your shell at once. Only for people you trust."
        }
    }

    private func memberRow(_ member: TeamMemberRecord) -> some View {
        let index = settings.grants.firstIndex { $0.accountId == member.accountId }
        return HStack(spacing: NK.space.sm) {
            NKCheckbox(isOn: index != nil, label: "Offer to \(member.email)") {
                if let index {
                    settings.grants.remove(at: index)
                } else {
                    settings.grants.append(TerminalShareGrant(accountId: member.accountId, canType: false))
                }
            }
            Text(verbatim: member.email).font(NK.Fonts.body).foregroundStyle(NK.Palette.text).lineLimit(1)
            Spacer()
            if let index, settings.typing != .nobody {
                NKCheckbox(isOn: settings.grants[index].canType, label: "\(member.email) can type") {
                    settings.grants[index].canType.toggle()
                }
                Text("Can type").font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
            }
        }
        .frame(minHeight: 28)
    }
}

/// A share that is running, or just ended.
struct LiveShareView: View {
    let share: MultiplayerShare

    var body: some View {
        VStack(alignment: .leading, spacing: NK.space.lg) {
            switch share.state {
            case .failed(let message), .ended(let message):
                Label {
                    Text(verbatim: message).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: share.state == .failed(message) ? "exclamationmark.triangle.fill" : "stop.circle")
                        .foregroundStyle(share.state == .failed(message) ? NK.Palette.danger : NK.Palette.secondaryText)
                }
                .font(NK.Fonts.body)
                .foregroundStyle(NK.Palette.text)
                .accessibilityIdentifier("shareEnded")
            case .starting, .live:
                live
            }
        }
    }

    @ViewBuilder
    private var live: some View {
        HStack(spacing: NK.space.sm) {
            Circle().fill(NK.Palette.success).frame(width: 8, height: 8)
            Text("Sharing").font(NK.Fonts.bodyMedium).foregroundStyle(NK.Palette.text)
            if let ends = share.expiresAt {
                Text(verbatim: "· ends at \(ends.formatted(date: .omitted, time: .shortened))")
                    .font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
            }
        }
        if let link = share.link {
            VStack(alignment: .leading, spacing: NK.space.sm) {
                HStack(spacing: NK.space.sm) {
                    Text(verbatim: link)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(NK.Palette.text)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(link, forType: .string)
                    }
                    .buttonStyle(NKChipButtonStyle())
                    .accessibilityIdentifier("copyShareLink")
                }
                .padding(NK.space.sm)
                .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(NK.Palette.selected))
                Text("The link holds the session key. Send it privately, not through anything the NetKitty server runs.")
                    .font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Let viewers type").font(NK.Fonts.bodyMedium).foregroundStyle(NK.Palette.text)
                Text(share.inputAllowed
                    ? "People you allow below can type into your shell."
                    : "Off: no keystroke from anyone reaches your shell, whatever else is set.")
                    .font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Toggle("", isOn: Binding(get: { share.inputAllowed }, set: { share.setInputAllowed($0) }))
                .toggleStyle(.switch).labelsHidden().tint(NK.Palette.accentFill)
                .accessibilityLabel("Let viewers type")
                .accessibilityIdentifier("shareInputAllowed")
        }
        VStack(alignment: .leading, spacing: NK.space.xs) {
            Text(share.participants.isEmpty ? "Watching" : "Watching (\(share.participants.count))")
                .font(NK.Fonts.bodyMedium).foregroundStyle(NK.Palette.text)
            if share.participants.isEmpty {
                Text("Nobody has joined yet.")
                    .font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
            }
            ForEach(share.participants, id: \.id) { viewer in
                HStack(spacing: NK.space.sm) {
                    Circle().fill(NK.Palette.success).frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text(verbatim: viewer.email.isEmpty ? "Someone" : viewer.email)
                        .font(NK.Fonts.body).foregroundStyle(NK.Palette.text).lineLimit(1)
                    Spacer()
                    NKCheckbox(isOn: viewer.canType, label: "\(viewer.email) can type") {
                        share.setCanType(viewer.id, !viewer.canType)
                    }
                    .disabled(!share.inputAllowed)
                    Text("Can type").font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
                    Button("Remove") { share.kick(viewer.id) }
                        .buttonStyle(NKChipButtonStyle(tint: NK.Palette.danger))
                }
                .frame(minHeight: 30)
                .accessibilityIdentifier("shareParticipant")
            }
        }
    }
}

/// A small choice among a few, drawn so that it renders without a window.
struct ChoiceChipStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(NK.Fonts.caption)
            .foregroundStyle(selected ? NK.Palette.onAccent : NK.Palette.text)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: NK.radius.md)
                    .fill(selected ? NK.Palette.accentFill : (configuration.isPressed ? NK.Palette.hover : NK.Palette.selected)))
            .contentShape(RoundedRectangle(cornerRadius: NK.radius.md))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: Join

/// Join Shared Session: paste a link, or pick a share a team member offered.
struct JoinSessionSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(SessionManager.self) private var sessions
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var offered: [OfferedTerminalShare] = []
    @State private var error: String?
    /// For the offscreen renderer, which runs no tasks.
    var previewOffered: [OfferedTerminalShare]?

    private var isLink: Bool { ShareLink.kind(of: link) == .terminalShare }

    var body: some View {
        ImportSheet(
            title: "Join Shared Session",
            subtitle: "Watch someone’s terminal live. You can type only if they let you.",
            width: 520
        ) {
            VStack(alignment: .leading, spacing: NK.space.md) {
                if !app.teams.isSignedIn() {
                    Text("Sign in to join a shared session. You need an account on the same server as the person sharing.")
                        .font(NK.Fonts.body).foregroundStyle(NK.Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    NKField(symbol: "link", prompt: "Paste a session link", text: $link, identifier: "sessionLink")
                        .onSubmit(joinLink)
                    if !link.isEmpty, !isLink {
                        Text("That is not a session link. It looks like …/terminal-share#…")
                            .font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
                    }
                    let shares = previewOffered ?? offered
                    if !shares.isEmpty {
                        Text("Offered to you").font(NK.Fonts.bodyMedium).foregroundStyle(NK.Palette.text)
                        ForEach(shares, id: \.id) { share in
                            HStack {
                                Image(systemName: "person.2.fill").foregroundStyle(NK.Palette.accent)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("From a team member").font(NK.Fonts.body).foregroundStyle(NK.Palette.text)
                                    Text(share.canType ? "You may type" : "Watch only")
                                        .font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
                                }
                                Spacer()
                                Button("Join") { open(.offered(shareId: share.id)) }
                                    .buttonStyle(NKChipButtonStyle())
                            }
                        }
                    }
                    FormError(message: error)
                }
            }
            .padding(20)
        } buttons: {
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(NKToolbarButtonStyle(prominent: true))
                Button("Join", action: joinLink)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(NKPrimaryButtonStyle())
                    .disabled(!isLink || !app.teams.isSignedIn())
                    .accessibilityIdentifier("joinSession")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .task {
            guard app.teams.isSignedIn() else { return }
            do {
                offered = try await app.multiplayer.offeredShares()
            } catch {
                // A server without shares has nothing to offer; a pasted link still says why.
                if !TeamsSupport.isUnsupported(error) { self.error = error.displayMessage }
            }
        }
    }

    private func joinLink() {
        guard isLink else { return }
        open(.link(link))
    }

    private func open(_ target: MultiplayerViewer.Target) {
        if let problem = sessions.openSharedSession(target) {
            error = problem
        } else {
            link = ""
            dismiss()
        }
    }
}
