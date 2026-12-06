import SwiftUI

// What the two SFTP panes draw alike: the name cell with its permissions under it, the
// columns' text, the sort, and the pane header with Filter and Actions.

extension LocalEntry {
    var sortDate: Date { modified ?? .distantPast }
    var sortSize: Int64 { size ?? -1 }
    var kindText: String { isParent ? "" : FileListing.kind(name: name, isDirectory: isDirectory) }
}

extension RemoteEntry {
    var row: FileListing.Row {
        FileListing.Row(
            name: name, isDirectory: kind == .directory,
            modified: modifiedSecs.map { Date(timeIntervalSince1970: TimeInterval($0)) },
            size: size.map { Int64(clamping: $0) }, isLink: kind == .symlink)
    }
    var sortName: String { name }
    var sortDate: Date { row.modified ?? .distantPast }
    var sortSize: Int64 { row.size ?? -1 }
    var kindText: String {
        name == ".." ? "" : FileListing.kind(name: name, isDirectory: kind == .directory, isLink: kind == .symlink)
    }
}

enum FileText {
    static func date(_ date: Date?) -> String {
        date?.formatted(date: .numeric, time: .shortened) ?? ""
    }

    static func size(_ size: Int64?, isDirectory: Bool) -> String {
        if isDirectory { return "--" }
        return size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? ""
    }

    /// `drwxr-xr-x`, with the type letter in front as `ls` writes it.
    static func mode(_ permissions: UInt32?, isDirectory: Bool, isLink: Bool = false) -> String? {
        permissions.map { (isLink ? "l" : isDirectory ? "d" : "-") + RemotePath.modeString($0) }
    }

    /// Which column a table's sort descriptor points at.
    static func sort<Row>(_ order: [KeyPathComparator<Row>], columns: [PartialKeyPath<Row>: FileListing.Column]) -> FileListing.Sort {
        guard let first = order.first else { return FileListing.Sort() }
        return FileListing.Sort(column: columns[first.keyPath] ?? .name, ascending: first.order == .forward)
    }
}

/// The name, and under it the permissions in small grey type, as Termius lists files.
struct FileNameCell: View {
    let name: String
    let isDirectory: Bool
    var isLink = false
    var mode: String?
    var dimmed = false
    var warning: String?

    var body: some View {
        HStack(spacing: NK.space.sm) {
            Image(systemName: warning != nil ? "exclamationmark.triangle.fill"
                : isDirectory ? "folder.fill" : isLink ? "arrow.up.right.square" : "doc")
                .font(.system(size: 15))
                .foregroundStyle(warning != nil ? NK.Palette.danger : isDirectory ? NK.Palette.accent : NK.Palette.secondaryText)
                .opacity(dimmed && warning == nil ? 0.55 : 1)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text(verbatim: name)
                        .font(NK.Fonts.table)
                        .foregroundStyle(dimmed ? NK.Palette.secondaryText : NK.Palette.text)
                        .lineLimit(1)
                    if let warning {
                        Text(verbatim: warning).font(.caption.weight(.semibold)).foregroundStyle(NK.Palette.danger)
                    }
                }
                if let mode {
                    Text(verbatim: mode)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(NK.Palette.tertiaryText)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

/// The top of a pane: what it shows, then Filter and Actions, as in Termius.
struct FilePaneHeader<Badge: View, Actions: View>: View {
    let title: String
    @Binding var filter: String
    /// False while the pane has no listing to filter, as when it connects.
    var canFilter = true
    /// Makes the title a menu that puts this Mac or another host in the pane.
    var switcher: PaneSwitch? = nil
    @ViewBuilder var badge: Badge
    @ViewBuilder var actions: Actions
    @State private var filtering = false
    @State private var actionsHovering = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: NK.space.sm) {
            badge
            if let switcher {
                PaneSourceMenu(title: title, switcher: switcher)
            } else {
                Text(verbatim: title)
                    .font(NK.Fonts.bodyMedium)
                    .foregroundStyle(NK.Palette.text)
                    .lineLimit(1)
            }
            Spacer()
            if !canFilter {
                EmptyView()
            } else if filtering || !filter.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass").foregroundStyle(NK.Palette.secondaryText)
                    TextField("Filter by name", text: $filter)
                        .textFieldStyle(.plain)
                        .focused($focused)
                        // The field only exists once Filter is clicked, so the cursor is
                        // put in it once it is on screen rather than in the same click.
                        .onAppear { if filtering { focused = true } }
                        .onExitCommand { filter = ""; filtering = false }
                        .accessibilityIdentifier("filterField")
                    Button {
                        filter = ""
                        filtering = false
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(NK.Palette.tertiaryText)
                    }
                    .buttonStyle(.plain)
                    .help("Clear Filter")
                    .accessibilityIdentifier("clearFilter")
                }
                .font(NK.Fonts.body)
                .padding(.horizontal, 8)
                .frame(width: 180, height: 28)
                .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(NK.Palette.selected))
            } else {
                Button {
                    filtering = true
                } label: {
                    Label("Filter", systemImage: "magnifyingglass")
                }
                .buttonStyle(NKToolbarButtonStyle())
                .accessibilityIdentifier("filter")
            }
            Menu {
                actions
            } label: {
                HStack(spacing: 4) {
                    Text("Actions")
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                }
                .font(NK.Fonts.body)
                .foregroundStyle(NK.Palette.text)
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background(
                    RoundedRectangle(cornerRadius: NK.radius.md)
                        .fill(actionsHovering ? NK.Palette.hover : .clear))
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .onHover { actionsHovering = $0 }
        }
        .padding(.horizontal, NK.space.lg)
        .frame(height: 48)
        .background(NK.Palette.sidebar)
    }
}

/// A folder in a path bar: plain, lit under the pointer.
struct CrumbButtonStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 5)
            .frame(height: 24)
            .background(
                RoundedRectangle(cornerRadius: NK.radius.sm)
                    .fill(configuration.isPressed || hovering ? NK.Palette.hover : .clear))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}


/// What a pane shows when its filter matches nothing: the text, a hint about hidden files
/// that match, and Clear Filter.
struct FileFilterEmptyState: View {
    let filter: String
    let hidden: Int
    let onClear: () -> Void

    var body: some View {
        NKEmptyState(
            symbol: "magnifyingglass", title: "No files match “\(UntrustedText.singleLine(filter, limit: 40))”",
            message: FileListing.noMatchesMessage(hidden: hidden)
        ) {
            Button("Clear Filter", action: onClear)
                .buttonStyle(NKToolbarButtonStyle(prominent: true))
                .accessibilityIdentifier("emptyClearFilter")
        }
        .padding(.top, 40)
    }
}
