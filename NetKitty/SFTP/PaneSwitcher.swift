import SwiftUI

/// What a pane's title offers, as in Termius: this Mac, or any host, in that pane.
struct PaneSwitch {
    /// What the pane shows now, nil while it waits for a pick.
    let current: SftpPaneSource?
    /// nil goes back to the host list.
    let pick: (SftpPaneSource?) -> Void
}

/// The pane's title as a menu: Local, the hosts, and Choose Host… for the searchable list.
struct PaneSourceMenu: View {
    let title: String
    let switcher: PaneSwitch
    @Environment(AppModel.self) private var app
    @State private var hovering = false

    /// A menu is no place to scroll through hundreds; the list has a search field.
    private static let menuLimit = 40

    private var hosts: [HostRecord] {
        app.vault.hosts(inGroup: nil, matching: "")
            .sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
    }

    var body: some View {
        #if DEBUG
            // Offscreen renders cannot draw a menu.
            if NKRendering.flat { label } else { menu }
        #else
            menu
        #endif
    }

    private var menu: some View {
        Menu {
            Button { switcher.pick(.local) } label: {
                Label("Local", systemImage: switcher.current == .local ? "checkmark" : "laptopcomputer")
            }
            Divider()
            Section("Hosts") {
                ForEach(hosts.prefix(Self.menuLimit), id: \.itemId) { host in
                    Button { switcher.pick(.host(host.itemId)) } label: {
                        if switcher.current == .host(host.itemId) {
                            Label(host.label, systemImage: "checkmark")
                        } else {
                            Text(verbatim: host.label)
                        }
                    }
                }
            }
            Divider()
            Button("Choose Host…") { switcher.pick(nil) }
        } label: {
            label
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 }
        .help("Show this Mac or another host in this pane")
        .accessibilityIdentifier("paneSource")
    }

    private var label: some View {
        HStack(spacing: 4) {
            Text(verbatim: title)
                .font(NK.Fonts.bodyMedium)
                .foregroundStyle(NK.Palette.text)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(NK.Palette.secondaryText)
        }
        .padding(.horizontal, 6)
        .frame(height: 28)
        .background(
            RoundedRectangle(cornerRadius: NK.radius.md).fill(hovering ? NK.Palette.hover : .clear))
        .contentShape(Rectangle())
    }
}

/// A pane waiting for a pick: the same header as the others, then the hosts, and this Mac.
struct SftpPanePicker: View {
    let switcher: PaneSwitch
    @State private var search = ""
    @State private var filter = ""

    var body: some View {
        VStack(spacing: 0) {
            FilePaneHeader(title: "Select Host", filter: $filter, canFilter: false, switcher: switcher) {
                SymbolBadge(symbol: "server.rack", color: NK.Palette.secondaryText, size: 22)
            } actions: {
                Button("Show Local", systemImage: "laptopcomputer") { switcher.pick(.local) }
            }
            Divider().overlay(NK.Palette.subtleBorder)
            HostPicker(
                search: $search, title: "Connect to host",
                message: "Pick a host to browse its files, or show this Mac."
            ) { host in
                switcher.pick(.host(host.itemId))
            }
            .overlay(alignment: .bottom) {
                Button {
                    switcher.pick(.local)
                } label: {
                    Label("Show Local", systemImage: "laptopcomputer")
                }
                .buttonStyle(NKToolbarButtonStyle())
                .padding(.bottom, NK.space.xl)
                .accessibilityIdentifier("showLocal")
            }
        }
        .background(NK.Palette.app)
    }
}
