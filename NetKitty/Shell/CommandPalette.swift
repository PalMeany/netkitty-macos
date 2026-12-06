import AppKit
import SwiftUI

enum PaletteMode: Equatable {
    /// ⌘K and ⌘T: hosts, open tabs, recent connections, quick connect.
    case hosts
    /// ⌘J: tabs, Vaults sections and actions.
    case jump
}

private struct PaletteEntry: Identifiable {
    enum Badge {
        case host(HostRecord)
        case symbol(String)
    }

    let id: String
    let title: String
    var subtitle: String = ""
    let badge: Badge
    var shortcut: String?
    /// A saved workspace's row, which can also be renamed or deleted.
    var workspace: Workspace?
    let action: () -> Void
}

private struct PaletteSectionData: Identifiable {
    let title: String
    let entries: [PaletteEntry]
    var id: String { title }
}

/// The palette that drops from the top of the window, as Termius's ⌘K and ⌘J do.
struct CommandPalette: View {
    @State var mode: PaletteMode
    let onDismiss: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(SessionManager.self) private var sessions
    @Environment(\.colorScheme) private var colorScheme
    @State private var query = ""
    @State private var highlighted = 0
    /// The list's own height, so that the palette is as tall as what it shows.
    @State private var listHeight: CGFloat = 0
    @FocusState private var focused: Bool

    private var sections: [PaletteSectionData] {
        mode == .hosts ? hostSections : jumpSections
    }

    private var entries: [PaletteEntry] { sections.flatMap(\.entries) }

    var body: some View {
        let sections = self.sections
        let flat = sections.flatMap(\.entries)
        VStack(alignment: .leading, spacing: NK.space.sm) {
            HStack(spacing: NK.space.sm) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(NK.Palette.accent)
                if mode == .jump {
                    Button {
                        switchMode(.hosts)
                    } label: {
                        Text("Jump to")
                            .font(NK.Fonts.caption.weight(.medium))
                            .foregroundStyle(NK.Palette.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: NK.radius.sm).fill(NK.Palette.accentSoft))
                    }
                    .buttonStyle(.plain)
                    .help(Shortcuts.help("Back to hosts", .commandPalette))
                }
                TextField(
                    MainWindowRequests.shared.splitAxis != nil
                        ? "Pick a host to split with" : (mode == .hosts ? "Search hosts or tabs" : "Search tabs"),
                    text: $query)
                    .textFieldStyle(.plain)
                    .font(NK.Fonts.body)
                    .focused($focused)
                    .onSubmit { activate(flat) }
                    .onKeyPress(.downArrow) {
                        highlighted = min(highlighted + 1, max(flat.count - 1, 0))
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        highlighted = max(highlighted - 1, 0)
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        onDismiss()
                        return .handled
                    }
                    .onKeyPress(.delete) {
                        guard mode == .jump, query.isEmpty else { return .ignored }
                        switchMode(.hosts)
                        return .handled
                    }
                    .accessibilityIdentifier("paletteField")
                Text(mode == .hosts ? "⌘K" : "⌘J")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.tertiaryText)
            }
            .padding(.horizontal, NK.space.md)
            .frame(height: 38)
            .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(NK.Palette.selected))
            // Picking a host to split with stays on that: no way off to Jump To.
            if mode == .hosts, MainWindowRequests.shared.splitAxis == nil {
                Button {
                    switchMode(.jump)
                } label: {
                    HStack(spacing: 6) {
                        Text("Jump To")
                        Text("⌘J").foregroundStyle(NK.Palette.tertiaryText)
                    }
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: NK.radius.sm).fill(NK.Palette.selected))
                }
                .buttonStyle(.plain)
            }
            ScrollViewReader { proxy in
                NKScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if flat.isEmpty {
                            Text(query.isEmpty ? "Nothing here yet." : "No matches.")
                                .font(NK.Fonts.body)
                                .foregroundStyle(NK.Palette.secondaryText)
                                .padding(NK.space.md)
                        }
                        ForEach(sections) { section in
                            if section.id != sections.first?.id {
                                Divider().overlay(NK.Palette.subtleBorder).padding(.vertical, 4)
                            }
                            Text(verbatim: section.title)
                                .font(NK.Fonts.caption.weight(.semibold))
                                .foregroundStyle(NK.Palette.secondaryText)
                                .padding(.horizontal, NK.space.sm)
                                .padding(.top, 2)
                                .padding(.bottom, 2)
                            ForEach(section.entries) { entry in
                                let index = flat.firstIndex { $0.id == entry.id } ?? 0
                                row(entry, isHighlighted: index == highlighted)
                                    .id(entry.id)
                                    .onTapGesture {
                                        highlighted = index
                                        activate(flat)
                                    }
                                    .onHover { if $0 { highlighted = index } }
                                    .accessibilityElement(children: .combine)
                                    .accessibilityAddTraits(.isButton)
                                    .accessibilityAction {
                                        highlighted = index
                                        activate(flat)
                                    }
                                    .accessibilityIdentifier("paletteRow")
                                    .contextMenu { workspaceMenu(entry) }
                            }
                        }
                    }
                    // Room under the last row for the fade, so that a list that fits is not cut.
                    .padding(.bottom, 18)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                }
                // As tall as the list, up to 440 points, and less in a short window.
                .frame(minHeight: 0, idealHeight: min(listHeight, 440), maxHeight: min(listHeight, 440), alignment: .top)
                .clipped()
                // A row cut by the edge fades out, so that it reads as "more below".
                .mask {
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                            .frame(height: 18)
                    }
                }
                .onChange(of: highlighted) { _, index in
                    if flat.indices.contains(index) { proxy.scrollTo(flat[index].id) }
                }
            }
        }
        .padding(NK.space.md)
        .frame(width: NK.size.palette)
        .background(NK.Palette.overlay)
        .clipShape(RoundedRectangle(cornerRadius: NK.radius.xl))
        .overlay(RoundedRectangle(cornerRadius: NK.radius.xl).strokeBorder(NK.Palette.subtleBorder))
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.14), radius: 24, y: 8)
        .onAppear { focused = true }
        .onChange(of: query) { _, _ in highlighted = 0 }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("commandPalette")
    }

    private func row(_ entry: PaletteEntry, isHighlighted: Bool) -> some View {
        HStack(spacing: NK.space.sm) {
            switch entry.badge {
            case .host(let host): OSBadge(hostLabel: host.label, tags: host.tags, size: 20)
            case .symbol(let symbol):
                Image(systemName: symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(isHighlighted ? NK.Palette.accent : NK.Palette.secondaryText)
                    .frame(width: 20, height: 20)
            }
            Text(verbatim: entry.title)
                .font(NK.Fonts.body)
                .foregroundStyle(isHighlighted ? NK.Palette.accent : NK.Palette.text.opacity(0.85))
                .lineLimit(1)
            Spacer(minLength: NK.space.sm)
            Text(verbatim: entry.subtitle)
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.tertiaryText)
                .lineLimit(1)
            if let shortcut = entry.shortcut { NKKeycap(text: shortcut) }
        }
        .padding(.horizontal, NK.space.sm)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: NK.radius.md)
                .fill(isHighlighted ? NK.Palette.selected : .clear)
        )
        .contentShape(Rectangle())
    }

    /// Open, Rename and Delete on a workspace's row.
    @ViewBuilder
    private func workspaceMenu(_ entry: PaletteEntry) -> some View {
        if let workspace = entry.workspace {
            Button("Open") {
                onDismiss()
                sessions.openWorkspace(workspace)
            }
            Button("Rename…") {
                onDismiss()
                WorkspaceRequests.shared.naming = .rename(workspace.id)
            }
            Divider()
            Button("Delete…", role: .destructive) { sessions.confirmDeleteWorkspace(workspace) }
        }
    }

    private func switchMode(_ new: PaletteMode) {
        mode = new
        query = ""
        highlighted = 0
        focused = true
    }

    private func activate(_ flat: [PaletteEntry]) {
        guard flat.indices.contains(highlighted) else { return }
        let entry = flat[highlighted]
        onDismiss()
        entry.action()
    }

    // MARK: Entries

    private func hostEntry(_ host: HostRecord, prefix: String) -> PaletteEntry {
        let path = app.vault.groupPath(to: host.groupId).map(\.name).joined(separator: " / ")
        return PaletteEntry(
            id: prefix + host.itemId, title: host.label,
            subtitle: path.isEmpty ? host.address : path, badge: .host(host)
        ) {
            if let axis = MainWindowRequests.shared.splitAxis {
                MainWindowRequests.shared.splitAxis = nil
                sessions.split(axis, hostId: host.itemId)
            } else {
                sessions.openTerminal(hostId: host.itemId)
            }
        }
    }

    private var hostSections: [PaletteSectionData] {
        var result: [PaletteSectionData] = []
        if MainWindowRequests.shared.splitAxis == nil, let target = QuickConnectTarget.parse(query) {
            result.append(PaletteSectionData(title: "Quick connect", entries: [
                PaletteEntry(
                    id: "quick", title: target.kind == .ssh ? target.label : target.command,
                    subtitle: target.jumps.isEmpty
                        ? "Connect without saving"
                        : "Through \(target.jumps.map(\.label).joined(separator: " → ")), without saving",
                    badge: .symbol("bolt.horizontal")
                ) {
                    // Straight into a new tab, from wherever the palette was opened.
                    if let message = sessions.openQuickConnect(target) {
                        let alert = NSAlert()
                        alert.messageText = "Can’t connect"
                        alert.informativeText = message
                        alert.runModal()
                    }
                }
            ]))
        }
        if query.isEmpty {
            let recent = sessions.recent.ids.compactMap(app.vault.host).map { hostEntry($0, prefix: "recent:") }
            if !recent.isEmpty {
                result.append(PaletteSectionData(title: "Recent connections", entries: recent))
            }
        }
        // Saved layouts, as in Termius's new tab: open one and every pane connects.
        if MainWindowRequests.shared.splitAxis == nil {
            let saved = sessions.workspaces.workspaces
                .filter { query.isEmpty || PaletteSearch.score(query, in: $0.name) != nil }
                .map { workspace in
                    PaletteEntry(
                        id: "workspace:\(workspace.id)", title: workspace.name,
                        subtitle: workspace.paneCount == 1 ? "1 pane" : "\(workspace.paneCount) panes",
                        badge: .symbol("square.grid.2x2"), workspace: workspace
                    ) {
                        sessions.openWorkspace(workspace)
                    }
                }
            if !saved.isEmpty { result.append(PaletteSectionData(title: "Workspaces", entries: saved)) }
        }
        let hosts = app.vault.hosts
            .compactMap { host -> (HostRecord, Int)? in
                let user = app.vault.resolvedIdentity(for: host)?.username ?? ""
                return PaletteSearch.score(query, in: [host.label, host.address, user] + host.tags)
                    .map { (host, $0) }
            }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.label < $1.0.label }
            .prefix(query.isEmpty ? 10 : 24)
            .map { hostEntry($0.0, prefix: "host:") }
        if !hosts.isEmpty { result.append(PaletteSectionData(title: "Hosts", entries: Array(hosts))) }
        let tabs = sessions.orderedTabs
            .filter { query.isEmpty || PaletteSearch.score(query, in: $0.title) != nil }
            .map { tab in
                PaletteEntry(
                    id: "tab:\(tab.id)", title: tab.title, subtitle: "Open tab",
                    badge: .symbol("terminal")
                ) {
                    sessions.strip.select(.session(tab.id))
                }
            }
        // Splitting picks something new to open beside the pane; an open tab cannot go there.
        if !tabs.isEmpty, MainWindowRequests.shared.splitAxis == nil {
            result.append(PaletteSectionData(title: "Tabs", entries: tabs))
        }
        // A pasted session link joins it.
        if MainWindowRequests.shared.splitAxis == nil, ShareLink.kind(of: query) == .terminalShare {
            result.insert(PaletteSectionData(title: "Shared session", entries: [
                PaletteEntry(id: "join-link", title: "Join Shared Session", subtitle: ShareLink.redacted(query),
                             badge: .symbol("person.2")) {
                    // When it can't open, the sheet says why: signed out, most likely.
                    if sessions.openSharedSession(.link(query)) != nil { TeamRequests.shared.joinSession = true }
                }
            ]), at: 0)
        } else if MainWindowRequests.shared.splitAxis == nil, "join shared session".contains(query.lowercased()), !query.isEmpty {
            result.append(PaletteSectionData(title: "Shared session", entries: [
                PaletteEntry(id: "join-session-hosts", title: "Join Shared Session…", badge: .symbol("person.2")) {
                    TeamRequests.shared.joinSession = true
                }
            ]))
        }
        if query.isEmpty || "local terminal".contains(query.lowercased()) {
            result.append(PaletteSectionData(title: "Local", entries: [
                PaletteEntry(
                    id: "local", title: "Local Terminal", subtitle: "A shell on this Mac",
                    badge: .symbol("apple.terminal"), shortcut: "⌘L"
                ) {
                    if let axis = MainWindowRequests.shared.splitAxis {
                        MainWindowRequests.shared.splitAxis = nil
                        sessions.split(axis, hostId: TerminalSessionModel.localHostId)
                    } else {
                        sessions.openLocalTerminal()
                    }
                }
            ]))
        }
        return result
    }

    private var jumpSections: [PaletteSectionData] {
        func matches(_ text: String) -> Bool { PaletteSearch.score(query, in: text) != nil }
        var tabs: [PaletteEntry] = [
            PaletteEntry(id: "vaults", title: "Vaults", badge: .symbol("square.stack.3d.up"), shortcut: "⌘1") {
                sessions.strip.select(.vaults)
            },
            PaletteEntry(id: "sftp", title: "SFTP", badge: .symbol("folder"), shortcut: "⌘2") {
                sessions.strip.select(.sftp)
            },
        ]
        let count = sessions.orderedTabs.count
        for (offset, tab) in sessions.orderedTabs.enumerated() {
            // ⌘3…⌘8 are the first six session tabs; ⌘9 is always the last one, as in Safari.
            let shortcut = offset < 6 ? "⌘\(offset + 3)" : (offset == count - 1 ? "⌘9" : nil)
            tabs.append(PaletteEntry(
                id: "tab:\(tab.id)", title: tab.title, badge: .symbol("terminal"),
                shortcut: shortcut
            ) {
                sessions.strip.select(.session(tab.id))
            })
        }
        let go: [PaletteEntry] = [
            ("Hosts", "server.rack", VaultSection.hosts, nil as String?),
            ("Keychain", "key", .keychain, nil),
            ("Port Forwarding", "arrow.left.arrow.right", .forwards, "⌘P"),
            ("Snippets", "curlybraces", .snippets, "⇧⌘S"),
            ("Known Hosts", "checkmark.shield", .knownHosts, nil),
            ("Logs", "clock", .logs, nil),
        ].map { title, symbol, section, shortcut in
            PaletteEntry(
                id: "go:\(title)", title: title, subtitle: "Vaults", badge: .symbol(symbol), shortcut: shortcut
            ) {
                sessions.strip.select(.vaults)
                MainWindowRequests.shared.section = section
            }
        }
        let actions: [PaletteEntry] = [
            PaletteEntry(id: "new-host", title: "New Host", badge: .symbol("plus"), shortcut: "⌘N") {
                sessions.strip.select(.vaults)
                MainWindowRequests.shared.section = .hosts
                MainWindowRequests.shared.newHost = true
            },
            PaletteEntry(id: "new-group", title: "New Group", badge: .symbol("square.grid.2x2"), shortcut: "⇧⌘N") {
                sessions.strip.select(.vaults)
                MainWindowRequests.shared.section = .hosts
                MainWindowRequests.shared.newGroup = true
            },
            PaletteEntry(
                id: "save-workspace", title: "Save Workspace…", badge: .symbol("square.grid.2x2"),
                shortcut: Shortcuts.combo(.saveWorkspace)?.text
            ) {
                if let tab = sessions.activeTab, sessions.canSaveWorkspace(tab) {
                    WorkspaceRequests.shared.naming = .save(tab: tab.id)
                }
            },
            PaletteEntry(id: "join-session", title: "Join Shared Session…", badge: .symbol("person.2")) {
                TeamRequests.shared.joinSession = true
            },
            PaletteEntry(id: "share-session", title: "Share Session…", badge: .symbol("person.2.wave.2")) {
                if let tab = sessions.activeTab { TeamRequests.shared.shareSession = tab.terminal.model.id }
            },
            PaletteEntry(id: "lock", title: "Lock NetKitty", badge: .symbol("lock"), shortcut: "⌃⌘L") {
                app.lock()
            },
        ]
        return [
            PaletteSectionData(title: "Tabs", entries: tabs.filter { matches($0.title) }),
            PaletteSectionData(title: "Quick connect", entries: [
                PaletteEntry(id: "jump:local", title: "Local Terminal", badge: .symbol("apple.terminal"), shortcut: "⌘L") {
                    sessions.openLocalTerminal()
                }
            ].filter { matches($0.title) }),
            PaletteSectionData(title: "Go to", entries: go.filter { matches($0.title) }),
            PaletteSectionData(title: "Actions", entries: actions.filter { entry in
                matches(entry.title)
                    && (entry.id != "save-workspace" || sessions.activeTab.map(sessions.canSaveWorkspace) == true)
                    && (entry.id != "share-session" || sessions.activeTab.map { sessions.canShare($0.terminal) } == true)
            }),
        ].filter { !$0.entries.isEmpty }
    }
}
