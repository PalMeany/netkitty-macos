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

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(sessions.orderedTabs) { tab in
                        SessionTabButton(
                            tab: tab, isSelected: sessions.strip.selection == .session(tab.id)
                        )
                        .contextMenu { menu(for: tab) }
                        .draggable(tab.id.uuidString)
                        .dropDestination(for: String.self) { items, _ in
                            guard let raw = items.first, let id = UUID(uuidString: raw),
                                let target = sessions.strip.sessions.firstIndex(of: tab.id)
                            else { return false }
                            sessions.strip.move(id, to: target)
                            return true
                        }
                    }
                }
            }
            .scrollClipDisabled()

            Button(action: onNewTab) {
                Image(systemName: "plus")
            }
            .buttonStyle(ChromeIconButtonStyle())
            .help("New Tab (⌘T)")
            .accessibilityIdentifier("newTab")
            Spacer(minLength: 0)
        }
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
        Button("Open Files") { sessions.openFiles(hostId: tab.hostId) }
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
                    .fill(isSelected ? chrome.selected : (hovering ? chrome.surface : .clear))
            )
            .contentShape(RoundedRectangle(cornerRadius: NK.radius.md))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// A session tab. The active one is filled with the theme's accent, as Termius does; the
/// close button sits at the left.
private struct SessionTabButton: View {
    let tab: SessionTab
    let isSelected: Bool
    @Environment(SessionManager.self) private var sessions
    @Environment(\.chrome) private var chrome
    @State private var hovering = false

    private var state: (color: Color, help: String) {
        switch tab.terminal.model.phase {
        case .running: (NK.Palette.success, "Connected")
        case .connecting: (NK.Palette.warning, "Connecting…")
        case .ended, .lost: (chrome.secondaryText, "Disconnected")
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
            .opacity(isSelected || hovering ? 1 : 0)
            .help("Close Tab (⌘W)")
            .accessibilityIdentifier("closeTab")
            Text(verbatim: tab.title)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            Circle()
                .fill(isSelected ? chrome.onAccent.opacity(0.85) : state.color)
                .frame(width: 7, height: 7)
                .help(state.help)
        }
        .foregroundStyle(isSelected ? chrome.onAccent : chrome.text)
        .padding(.leading, 6)
        .padding(.trailing, 10)
        .frame(minWidth: NK.size.tabMinWidth, maxWidth: NK.size.tabMaxWidth, minHeight: 28, maxHeight: 28)
        .background(
            RoundedRectangle(cornerRadius: NK.radius.md)
                .fill(isSelected ? chrome.accent : (hovering ? chrome.selected : chrome.surface))
        )
        .contentShape(RoundedRectangle(cornerRadius: NK.radius.md))
        .onTapGesture { sessions.strip.select(.session(tab.id)) }
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("sessionTab")
    }
}

/// Icon buttons on the chrome, which follows the terminal theme.
struct ChromeIconButtonStyle: ButtonStyle {
    @Environment(\.chrome) private var chrome
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(chrome.secondaryText)
            .frame(width: 28, height: 28)
            .background(
                RoundedRectangle(cornerRadius: NK.radius.md)
                    .fill(configuration.isPressed || hovering ? chrome.selected : .clear)
            )
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}
