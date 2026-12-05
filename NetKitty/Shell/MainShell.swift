import AppKit
import SwiftUI

/// The unlocked main window: the tab bar in the title bar, and the selected tab below it.
/// Terminal and SFTP sessions are tabs here, not windows of their own.
struct MainShell: View {
    @Environment(AppModel.self) private var app
    @Environment(SessionManager.self) private var sessions
    @Environment(\.colorScheme) private var systemScheme
    @State private var width: CGFloat = 1000

    /// A terminal tab paints the chrome with its theme. Everything else uses the UI theme.
    private var chrome: Chrome {
        guard let tab = sessions.activeTab else { return .ui }
        // The focused pane's host may have a theme of its own.
        let model = tab.terminal.model
        let hostTheme = model.isLocal ? nil : app.vault.host(model.hostId)?.terminalThemeId
        let theme = app.terminalSettings.theme(darkAppearance: systemScheme == .dark, hostThemeId: hostTheme)
        return Chrome(ChromePalette.derive(from: theme))
    }

    var body: some View {
        let chrome = self.chrome
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { width = proxy.size.width }
                        .onChange(of: proxy.size.width) { _, new in width = new }
                }
            }
            .toolbar {
                PlainToolbarItem(placement: .navigation) {
                    TabBarView(onNewTab: newTab)
                        .frame(width: max(240, width - 210), alignment: .leading)
                }
                // One item for both: an empty item still kept its slot, which pushed the lock
                // away from the edge on every tab without a shell.
                PlainToolbarItem(placement: .primaryAction) {
                    HStack(spacing: 4) {
                        // Only beside a working shell, as in Termius: there is nothing to paste
                        // into or search while a tab connects or after it failed.
                        if sessions.activeTab?.isLive == true {
                            Button {
                                sessions.toggleSidePanel()
                            } label: {
                                Image(systemName: "sidebar.right")
                            }
                            .buttonStyle(ChromeIconButtonStyle(isActive: sessions.sidePanel != nil))
                            .help(Shortcuts.help("Side Panel", .sidePanel))
                            .accessibilityLabel("Side Panel")
                            .accessibilityIdentifier("toggleSidePanel")
                        }
                        Button {
                            app.lock()
                        } label: {
                            Image(systemName: "lock")
                        }
                        .buttonStyle(ChromeIconButtonStyle())
                        .help(Shortcuts.help("Lock NetKitty", .lock))
                    }
                    // The toolbar keeps an item at the width it first had, so the slot is fixed
                    // and the lock keeps to its right edge whether the panel button shows or not.
                    .frame(width: 60, alignment: .trailing)
                }
            }
            .toolbarBackground(chrome.background, for: .windowToolbar)
            .toolbarBackground(.visible, for: .windowToolbar)
            .environment(\.chrome, chrome)
            .environment(\.colorScheme, chrome.colorScheme ?? systemScheme)
            .overlay(alignment: .top) { palette }
            .workspaceNaming()
            // Reopen the tabs of the last run once the vault is open, then keep a record.
            .onAppear { sessions.reopenTabsOnce() }
            .onChange(of: sessions.strip.selection) { _, _ in focusActive() }
            .onChange(of: MainWindowRequests.shared.palette == nil) { _, closed in
                // A palette closed without a pick must not turn the next one into a split.
                if closed { MainWindowRequests.shared.splitAxis = nil }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch sessions.strip.selection {
        case .vaults:
            MainView()
        case .sftp:
            SftpTabView()
        case .session:
            if let tab = sessions.activeTab {
                HStack(spacing: 0) {
                    SessionPanesView(tab: tab)
                        .id(tab.id)
                    if sessions.sidePanel != nil, tab.isLive {
                        TerminalSidePanel(tab: tab)
                            .padding([.top, .bottom, .trailing], NK.space.sm)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .background(chrome.terminal)
                .animation(.easeOut(duration: NK.T.Motion.panel), value: sessions.sidePanel == nil)
            }
        }
    }

    /// `+` opens the palette on hosts: pick one and it opens in a new tab.
    private func newTab() {
        MainWindowRequests.shared.palette = .hosts
    }

    @ViewBuilder
    private var palette: some View {
        @Bindable var requests = MainWindowRequests.shared
        if let mode = requests.palette {
            ZStack(alignment: .top) {
                Color.black.opacity(0.06)
                    .ignoresSafeArea()
                    .onTapGesture { requests.palette = nil }
                CommandPalette(mode: mode) {
                    requests.palette = nil
                    focusActive()
                }
                .id(mode)
                .padding(.top, 130)
                // Never past the window's bottom edge: the list scrolls instead.
                .padding(.bottom, NK.space.xl)
            }
            .transition(.opacity)
        }
    }

    /// Keys go to the terminal that is showing, and nowhere else.
    private func focusActive() {
        DispatchQueue.main.async {
            if let view = sessions.activeTab?.terminal.view {
                view.window?.makeFirstResponder(view)
            }
        }
    }
}

/// The pinned SFTP tab: a host picker, then that host's files.
struct SftpTabView: View {
    @Environment(AppModel.self) private var app
    @Environment(SessionManager.self) private var sessions
    @State private var search = ""

    var body: some View {
        @Bindable var sessions = sessions
        HStack(spacing: 0) {
            LocalPaneView(
                model: sessions.local,
                onUpload: sessions.files == nil ? nil : { sessions.uploadRequest = $0 }
            )
            .frame(minWidth: 320)
            Divider().overlay(NK.Palette.subtleBorder)
            Group {
                if let files = sessions.files {
                    SftpBrowserView(
                        model: files, onClose: { sessions.closeFiles() },
                        localFolder: sessions.local.folder,
                        onDownloaded: { sessions.local.reload() },
                        uploadRequest: $sessions.uploadRequest
                    )
                    .id(ObjectIdentifier(files))
                } else {
                    HostPicker(search: $search, title: "Connect to host",
                               message: "Pick a host to browse its files.") { host in
                        sessions.openFiles(hostId: host.itemId)
                    }
                    .background(NK.Palette.app)
                }
            }
            .frame(minWidth: 320)
        }
    }
}

/// A searchable list of hosts, for the SFTP tab and other pickers.
struct HostPicker: View {
    @Binding var search: String
    let title: String
    let message: String
    let onPick: (HostRecord) -> Void
    @Environment(AppModel.self) private var app

    private var hosts: [HostRecord] { app.vault.hosts(inGroup: nil, matching: search) }

    var body: some View {
        VStack(spacing: NK.space.lg) {
            VStack(spacing: NK.space.xs) {
                Text(verbatim: title).font(NK.Fonts.title).foregroundStyle(NK.Palette.text)
                Text(verbatim: message).font(NK.Fonts.body).foregroundStyle(NK.Palette.secondaryText)
            }
            NKSearchField(text: $search, prompt: "Search hosts")
                .frame(maxWidth: 420)
            ScrollView {
                LazyVStack(spacing: NK.space.xs) {
                    ForEach(hosts, id: \.itemId) { host in
                        HostPickerRow(host: host) { onPick(host) }
                    }
                }
                .frame(maxWidth: 420)
            }
            if hosts.isEmpty {
                Text(search.isEmpty ? "No hosts yet." : "No hosts match.")
                    .font(NK.Fonts.body)
                    .foregroundStyle(NK.Palette.secondaryText)
            }
        }
        .padding(.top, 60)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// A rounded search field with a magnifier, used by pickers and filters.
struct NKSearchField: View {
    @Binding var text: String
    let prompt: String
    var focus: FocusState<Bool>.Binding? = nil

    var body: some View {
        HStack(spacing: NK.space.sm) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(NK.Palette.secondaryText)
            field
        }
        .padding(.horizontal, NK.space.md)
        .frame(height: NK.size.field)
        .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(NK.Palette.selected))
    }

    @ViewBuilder
    private var field: some View {
        let base = TextField(prompt, text: $text)
            .textFieldStyle(.plain)
            .font(NK.Fonts.body)
        if let focus {
            base.focused(focus)
        } else {
            base
        }
    }
}

/// A host to pick, lit under the pointer as the cards are.
private struct HostPickerRow: View {
    let host: HostRecord
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: NK.space.md) {
                OSBadge(hostLabel: host.label, tags: host.tags, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: host.label).font(NK.Fonts.body)
                        .foregroundStyle(NK.Palette.text)
                    Text(verbatim: host.address).font(NK.Fonts.caption)
                        .foregroundStyle(NK.Palette.secondaryText)
                }
                Spacer()
                if hovering {
                    Image(systemName: "arrow.right").foregroundStyle(NK.Palette.accent)
                }
            }
            .padding(.horizontal, NK.space.md)
            .frame(height: 46)
            .background(
                RoundedRectangle(cornerRadius: NK.radius.lg)
                    .fill(hovering ? NK.Palette.hover : NK.Palette.surface))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("\(host.label), \(host.address)")
        .accessibilityIdentifier("pickHost")
    }
}

extension View {
    /// Find (⌘F) on Vaults puts the cursor in this search field, on whichever section is
    /// showing, as Termius does.
    func focusesOnFind(_ focus: FocusState<Bool>.Binding) -> some View {
        modifier(FindRequestModifier(focus: focus))
    }
}

private struct FindRequestModifier: ViewModifier {
    let focus: FocusState<Bool>.Binding

    func body(content: Content) -> some View {
        content
            .onChange(of: MainWindowRequests.shared.focusSearch) { _, requested in
                if requested { take() }
            }
            .onAppear {
                if MainWindowRequests.shared.focusSearch { take() }
            }
    }

    private func take() {
        MainWindowRequests.shared.focusSearch = false
        focus.wrappedValue = true
    }
}

/// A toolbar item drawn as itself. Since macOS 26 the toolbar wraps items in glass
/// capsules, which turned the tab strip into one big pill cut by the title bar; Termius
/// draws its tabs flat in the title bar, and so do we.
struct PlainToolbarItem<Content: View>: ToolbarContent {
    let placement: ToolbarItemPlacement
    @ViewBuilder var content: Content

    var body: some ToolbarContent {
        if #available(macOS 26.0, *) {
            ToolbarItem(placement: placement) { content }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: placement) { content }
        }
    }
}

