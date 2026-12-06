import SwiftUI
import UniformTypeIdentifiers

/// The tab strip in the title bar: pinned Vaults and SFTP, then a tab per session, then `+`.
struct TabBarView: View {
    @Environment(AppModel.self) private var app
    @Environment(SessionManager.self) private var sessions
    @Environment(\.chrome) private var chrome
    let onNewTab: () -> Void
    @State private var renaming: SessionTab?
    @State private var renameText = ""

    private var sessionTabs: some View {
        HStack(spacing: 6) {
            ForEach(sessions.orderedTabs) { tab in
                SessionTabButton(
                    tab: tab, isSelected: sessions.strip.selection == .session(tab.id)
                )
                .contextMenu { menu(for: tab) }
                // Onto another tab to reorder, or onto the terminals to split.
                .onDrag {
                    sessions.dragging = .tab(tab.id)
                    return NSItemProvider(object: PaneDragPayload.tab(tab.id).text as NSString)
                }
                .onDrop(of: [.utf8PlainText, .plainText], isTargeted: nil) { providers in
                    dropOnTab(providers, at: tab.id)
                }
            }
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            PinnedTab(
                symbol: "square.stack.3d.up.fill", title: "Vaults",
                isSelected: sessions.strip.selection == .vaults
            ) {
                sessions.strip.select(.vaults)
            } accessory: {
                syncGlyph
            }
            .accessibilityIdentifier("tabVaults")
            if app.vault.hasTeamVaults || app.status?.signedIn == true {
                VaultSwitcherMenu()
            }
            PinnedTab(
                symbol: "folder.fill", title: "SFTP",
                isSelected: sessions.strip.selection == .sftp
            ) {
                sessions.strip.select(.sftp)
            } accessory: {
                EmptyView()
            }
            .accessibilityIdentifier("tabSFTP")

            if !sessions.orderedTabs.isEmpty {
                Rectangle()
                    .fill(chrome.secondaryText.opacity(0.35))
                    .frame(width: 1, height: 18)
                    .padding(.horizontal, 2)
            }

            // The tabs scroll sideways once they no longer fit at their width, as in Termius.
            ViewThatFits(in: .horizontal) {
                sessionTabs
                ScrollView(.horizontal, showsIndicators: false) { sessionTabs }
            }

            Button(action: onNewTab) {
                Image(systemName: "plus")
            }
            .buttonStyle(ChromeIconButtonStyle())
            .help(Shortcuts.help("New Tab", .newTab))
            .accessibilityLabel("New Tab")
            .accessibilityIdentifier("newTab")
            Spacer(minLength: 0)
        }
        // Inside the toolbar every element would take the first tab's name otherwise.
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tabs")
        .alert(
            "Rename Tab",
            isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
        ) {
            TextField("Name", text: $renameText)
            Button("Rename") {
                if let renaming { sessions.rename(renaming.id, to: renameText) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// A tab dropped on a tab takes its place; a pane dragged out of a split becomes a tab
    /// there.
    private func dropOnTab(_ providers: [NSItemProvider], at target: UUID) -> Bool {
        guard let provider = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return false }
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            let text = (object as? NSString).map { String($0) }
            DispatchQueue.main.async {
                guard let text, let payload = PaneDragPayload(text: text),
                    let index = sessions.strip.sessions.firstIndex(of: target)
                else { return }
                sessions.dragging = nil
                switch payload {
                case .tab(let id):
                    sessions.strip.move(id, to: index)
                case .pane(let pane):
                    if let source = sessions.tab(holding: pane), source.layout.isSplit {
                        sessions.moveToNewTab(pane, from: source.id, at: index)
                    }
                }
            }
        }
        return true
    }

    @ViewBuilder
    private var syncGlyph: some View {
        if app.status?.signedIn == true {
            Image(
                systemName: app.sync.lastError != nil
                    ? "exclamationmark.icloud" : (app.sync.isSyncing ? "arrow.triangle.2.circlepath.icloud" : "icloud")
            )
            .font(.system(size: 11))
            .foregroundStyle(app.sync.lastError != nil ? NK.Palette.warning : chrome.secondaryText)
            .help(app.sync.lastError ?? (app.sync.isSyncing ? "Syncing…" : "Synced"))
        }
    }

    @ViewBuilder
    private func menu(for tab: SessionTab) -> some View {
        Button("Duplicate") { sessions.duplicate(tab.id) }
        Button("Rename…") {
            renameText = tab.title
            renaming = tab
        }
        Button("Split Right") {
            sessions.strip.select(.session(tab.id))
            sessions.split(.horizontal)
        }
        .disabled(!tab.layout.canSplit)
        Button("Split Down") {
            sessions.strip.select(.session(tab.id))
            sessions.split(.vertical)
        }
        .disabled(!tab.layout.canSplit)
        Button(tab.broadcast ? "Stop Broadcast" : "Broadcast Input") {
            sessions.strip.select(.session(tab.id))
            sessions.toggleBroadcast()
        }
        .disabled(!tab.layout.isSplit)
        Button(app.multiplayer.isSharing([tab.terminal.model.id]) ? "Sharing Session…" : "Share Session…") {
            sessions.strip.select(.session(tab.id))
            TeamRequests.shared.shareSession = tab.terminal.model.id
        }
        .disabled(!sessions.canShare(tab.terminal) && app.multiplayer.share(for: tab.terminal.model.id) == nil)
        Divider()
        Button("Open Files") { sessions.openFiles(hostId: tab.hostId) }
            .disabled(tab.terminal.model.isLocal)
        Divider()
        Button("Close Others") { sessions.closeOthers(than: tab.id) }
            .disabled(sessions.orderedTabs.count < 2)
        Button("Close", role: .destructive) { sessions.close(tab.id) }
    }
}

/// Vaults and SFTP: always there, at the left.
private struct PinnedTab<Accessory: View>: View {
    let symbol: String
    let title: String
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder var accessory: Accessory
    @Environment(\.chrome) private var chrome
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 12))
                Text(verbatim: title)
                    .font(.system(size: 13, weight: .medium))
                accessory
            }
            .foregroundStyle(isSelected ? chrome.text : chrome.secondaryText)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: NK.radius.md)
                    .fill(isSelected ? chrome.selected : (hovering ? chrome.selected.opacity(0.7) : chrome.surface))
            )
            .contentShape(RoundedRectangle(cornerRadius: NK.radius.md))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        // Each tab says its own name; inside the toolbar they all read "Vaults" otherwise.
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A session tab: the close button at the left, the title, and a terminal glyph at the right
/// that takes a status color while connecting or after the session ends. The active tab is
/// the theme's accent tinted into the bar, with the title in the accent, as Termius does.
private struct SessionTabButton: View {
    let tab: SessionTab
    let isSelected: Bool
    @Environment(SessionManager.self) private var sessions
    @Environment(\.chrome) private var chrome
    @State private var hovering = false

    /// The tab's state over all its panes: a failure shows first, then a pane still
    /// connecting, then one that ended; connected only when every pane is.
    private var phase: TerminalSessionModel.Phase {
        let phases = tab.orderedPanes.map(\.model.phase)
        if let failed = phases.first(where: { if case .failed = $0 { true } else { false } }) { return failed }
        if phases.contains(.connecting) { return .connecting }
        if let ended = phases.first(where: { $0 != .running }) { return ended }
        return .running
    }

    /// A bell rang in one of its panes while the tab was in the background.
    private var rang: Bool {
        !isSelected && tab.orderedPanes.contains { $0.model.bellBadge }
    }

    private var state: (color: Color?, help: String) {
        switch phase {
        case .running: (nil, "Connected")
        // Connecting is not a warning: the glyph stays quiet until something goes wrong.
        case .connecting: (chrome.secondaryText, "Connecting…")
        case .ended, .lost: (chrome.secondaryText.opacity(0.6), "Disconnected")
        case .failed: (NK.Palette.danger, "Failed")
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Button {
                sessions.close(tab.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isSelected ? 0.9 : (hovering ? 0.85 : 0.35))
            .help(Shortcuts.help("Close Tab", .closeTab))
            .accessibilityIdentifier("closeTab")
            // A split tab keeps its split glyph before the title in every state.
            if tab.layout.isSplit {
                Image(systemName: tab.layout.shape.symbol)
                    .font(.system(size: 11))
                    .foregroundStyle(isSelected ? chrome.activeTabText : chrome.secondaryText)
                    .accessibilityHidden(true)
            }
            Text(verbatim: tab.title)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            if rang {
                Image(systemName: "bell.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(NK.Palette.accent)
                    .help("The bell rang")
                    .accessibilityLabel("The bell rang")
            }
            if sessions.app.multiplayer.isSharing(tab.orderedPanes.map(\.model.id)) {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(NK.Palette.accent)
                    .help("Shared with others")
                    .accessibilityLabel("Shared with others")
            }
            if tab.broadcast {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.black.opacity(0.85))
                    .frame(width: 16, height: 16)
                    .background(Circle().fill(NK.Palette.warningFill))
                    .help("Broadcast is on")
                    .accessibilityLabel("Broadcast is on")
            }
            switch phase {
            case .connecting:
                TabSpinner(color: isSelected ? chrome.activeTabText : chrome.secondaryText)
                    .help(state.help)
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(NK.Palette.danger)
                    .help(state.help)
                    .accessibilityLabel("Failed")
            // While broadcasting, its badge stands in for the glyph, which leaves the title room.
            case _ where tab.broadcast:
                EmptyView()
            default:
                Image(systemName: tab.terminal.model.isLocal ? "laptopcomputer" : "apple.terminal")
                    .font(.system(size: 12))
                    .foregroundStyle(state.color ?? (isSelected ? chrome.activeTabText : chrome.secondaryText))
                    .help(state.help)
            }
        }
        .foregroundStyle(isSelected ? chrome.activeTabText : chrome.text)
        .padding(.leading, 6)
        .padding(.trailing, 10)
        .frame(minWidth: 72, idealWidth: NK.size.tabMaxWidth, maxWidth: NK.size.tabMaxWidth, minHeight: 28, maxHeight: 28)
        .background(
            RoundedRectangle(cornerRadius: NK.radius.md)
                .fill(isSelected ? chrome.activeTab : (hovering ? chrome.selected : chrome.surface))
        )
        .contentShape(RoundedRectangle(cornerRadius: NK.radius.md))
        .onTapGesture { sessions.strip.select(.session(tab.id)) }
        .onHover { hovering = $0 }
        // One element that selects the tab when pressed; closing is a named action. Merging
        // the children made a press reach the close button and close the tab.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tab.title)
        .accessibilityValue(tab.broadcast ? "\(state.help), broadcast is on" : state.help)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { sessions.strip.select(.session(tab.id)) }
        .accessibilityAction(named: "Close Tab") { sessions.close(tab.id) }
        .accessibilityIdentifier("sessionTab")
    }
}

extension PaneLayout.Shape {
    /// The glyph of a split tab.
    var symbol: String {
        switch self {
        case .single: "apple.terminal"
        case .columns: "square.split.2x1"
        case .rows: "square.split.1x2"
        case .grid: "square.grid.2x2"
        }
    }
}

/// Icon buttons on the chrome, which follows the terminal theme.
struct ChromeIconButtonStyle: ButtonStyle {
    /// Drawn pressed in while what it toggles is shown, as the side panel's button is.
    var isActive = false
    @Environment(\.chrome) private var chrome
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(isActive ? chrome.text : chrome.secondaryText)
            .frame(width: 28, height: 28)
            .background(
                RoundedRectangle(cornerRadius: NK.radius.md)
                    .fill(isActive || configuration.isPressed || hovering ? chrome.selected : .clear)
            )
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

/// A small ring that turns while a tab connects, as Termius shows. Drawn rather than a
/// `ProgressView`, so that it takes the tab's colour.
private struct TabSpinner: View {
    let color: Color
    @State private var turning = false

    var body: some View {
        Circle()
            .trim(from: 0.1, to: 0.8)
            .stroke(color, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            .frame(width: 11, height: 11)
            .rotationEffect(.degrees(turning ? 360 : 0))
            .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: turning)
            .frame(width: 16, height: 16)
            .onAppear { turning = true }
            .accessibilityLabel("Connecting")
    }
}

