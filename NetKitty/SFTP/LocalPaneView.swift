import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The left pane of the SFTP tab: a folder on this Mac. Files dragged in are copied here;
/// rows dragged out go to the remote pane, or to Finder.
struct LocalPaneView: View {
    @Bindable var model: LocalBrowserModel
    /// Uploads the selection to the remote pane, when one is open.
    var onUpload: (([URL]) -> Void)?
    /// Puts a host in this pane instead, from the title.
    var switcher: PaneSwitch?
    @State private var isDropTarget = false
    @State private var newFolder = false
    @State private var trashing: [LocalEntry] = []
    @State private var pendingCopy: [URL] = []
    @State private var filter: String
    @State private var order = [KeyPathComparator(\LocalEntry.name)]
    @State private var renaming: LocalEntry?

    /// `filter` starts the pane filtered, for the offscreen renders.
    init(
        model: LocalBrowserModel, onUpload: (([URL]) -> Void)? = nil, switcher: PaneSwitch? = nil,
        filter: String = ""
    ) {
        self.model = model
        self.onUpload = onUpload
        self.switcher = switcher
        _filter = State(initialValue: filter)
    }

    private static let sortColumns: [PartialKeyPath<LocalEntry>: FileListing.Column] = [
        \LocalEntry.name: .name, \LocalEntry.sortDate: .modified, \LocalEntry.sortSize: .size,
        \LocalEntry.kindText: .kind,
    ]

    /// The `..` row, then this folder's files as sorted and filtered.
    private var rows: [LocalEntry] {
        let shown = FileListing.visible(model.entries, filter: filter, showsHidden: true) { $0.name }
        let sorted = FileListing.sorted(shown, by: FileText.sort(order, columns: Self.sortColumns)) { $0.row }
        return (model.parentRow.map { [$0] } ?? []) + sorted
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            pathBar
            Divider().overlay(NK.Palette.subtleBorder)
            table
                .overlay {
                    if case .noMatches(let hidden) = FileListing.filterResult(
                        model.entries, filter: filter, showsHidden: true, name: \.name)
                    {
                        FileFilterEmptyState(filter: filter, hidden: hidden) { filter = "" }
                    }
                }
        }
        .background(NK.Palette.app)
        // A filter is for the folder it was typed in.
        .onChange(of: model.folder) { _, _ in filter = "" }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(verbatim: model.errorMessage ?? "")
        }
        .sheet(isPresented: $newFolder) {
            NameSheet(title: "New Folder", confirm: "Create", initial: "") { name in
                model.makeFolder(named: name)
            }
        }
        .alert(
            trashing.count == 1 ? "Move “\(trashing.first?.name ?? "")” to the Trash?" : "Move \(trashing.count) items to the Trash?",
            isPresented: Binding(get: { !trashing.isEmpty }, set: { if !$0 { trashing = [] } })
        ) {
            Button("Move to Trash", role: .destructive) { model.trash(trashing) }
        }
        .alert(
            "Replace existing files?",
            isPresented: Binding(get: { !pendingCopy.isEmpty }, set: { if !$0 { pendingCopy = [] } })
        ) {
            Button("Replace", role: .destructive) { model.copyIn(pendingCopy, replacing: true) }
            Button("Skip Those", role: .cancel) {}
        } message: {
            Text(verbatim: model.collisions(copying: pendingCopy).joined(separator: ", "))
        }
        // The first look at this pane lists the folder; nothing reads it at launch.
        .onAppear { if model.entries.isEmpty && !model.isLoading { model.reload() } }
    }

    private var header: some View {
        FilePaneHeader(title: "Local", filter: $filter, switcher: switcher) {
            SymbolBadge(symbol: "laptopcomputer", color: NK.Palette.accentFill, size: 22)
        } actions: {
            Button("Refresh", systemImage: "arrow.clockwise") { model.reload() }
            Button("New Folder…", systemImage: "folder.badge.plus") { newFolder = true }
            Toggle("Show Hidden Files", isOn: $model.showsHidden)
            Divider()
            if let onUpload {
                Button("Upload to Remote", systemImage: "arrow.right") {
                    onUpload(model.selectedEntries.map(\.url))
                }
                .disabled(model.selectedEntries.isEmpty)
            }
            Button("Show in Finder", systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting(
                    model.selectedEntries.isEmpty ? [model.folder] : model.selectedEntries.map(\.url))
            }
        }
        .accessibilityIdentifier("localActions")
    }

    private var pathBar: some View {
        HStack(spacing: 4) {
            Button { model.goBack() } label: { Image(systemName: "chevron.left") }
                .disabled(!model.history.canGoBack)
                .help("Back")
            Button { model.goForward() } label: { Image(systemName: "chevron.right") }
                .disabled(!model.history.canGoForward)
                .help("Forward")
            NKHorizontalScroll {
                HStack(spacing: 2) {
                    // Like Finder, start below the volume root unless that is where we are.
                    let crumbs = model.crumbs.count > 1 ? Array(model.crumbs.dropFirst()) : model.crumbs
                    ForEach(Array(crumbs.enumerated()), id: \.offset) { index, url in
                        if index > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(NK.Palette.tertiaryText)
                        }
                        Button {
                            model.navigate(to: url)
                        } label: {
                            Label {
                                Text(verbatim: url.path == "/" ? "/" : url.lastPathComponent)
                            } icon: {
                                Image(systemName: "folder.fill").foregroundStyle(NK.Palette.accent)
                            }
                            .font(NK.Fonts.body)
                            .foregroundStyle(NK.Palette.text)
                        }
                        .buttonStyle(CrumbButtonStyle())
                    }
                }
            }
        }
        .buttonStyle(NKIconButtonStyle())
        .padding(.horizontal, NK.space.sm)
        .frame(height: 40)
        .background(NK.Palette.sidebar)
    }

    private var table: some View {
        Table(of: LocalEntry.self, selection: $model.selection, sortOrder: $order) {
            TableColumn("Name", value: \LocalEntry.name) { (entry: LocalEntry) in
                FileNameCell(
                    name: entry.name, isDirectory: entry.isDirectory,
                    mode: FileText.mode(entry.permissions, isDirectory: entry.isDirectory),
                    dimmed: entry.isHidden)
            }
            // The name takes the room; the date needs no more than it shows.
            .width(min: 150, ideal: 260)
            TableColumn("Date Modified", value: \LocalEntry.sortDate) { (entry: LocalEntry) in
                Text(verbatim: FileText.date(entry.modified)).foregroundStyle(NK.Palette.secondaryText)
            }
            .width(min: 110, ideal: 140, max: 170)
            TableColumn("Size", value: \LocalEntry.sortSize) { (entry: LocalEntry) in
                Text(verbatim: entry.isParent ? "" : FileText.size(entry.size, isDirectory: entry.isDirectory))
                    .foregroundStyle(NK.Palette.secondaryText)
            }
            .width(min: 60, ideal: 80, max: 110)
            TableColumn("Kind", value: \LocalEntry.kindText) { (entry: LocalEntry) in
                Text(verbatim: entry.kindText).foregroundStyle(NK.Palette.secondaryText)
            }
            .width(min: 50, ideal: 70, max: 100)
        } rows: {
            ForEach(rows) { entry in
                TableRow(entry)
                    .itemProvider { entry.isParent ? nil : NSItemProvider(contentsOf: entry.url) }
            }
        }
        .contextMenu(forSelectionType: String.self) { ids in
            let entries = model.entries.filter { ids.contains($0.id) }
            if let entry = entries.first, entries.count == 1 {
                Button("Open") {
                    if entry.isDirectory { model.open(entry) } else { NSWorkspace.shared.open(entry.url) }
                }
                Divider()
            }
            if let onUpload, !entries.isEmpty {
                Button("Upload to Remote") { onUpload(entries.map(\.url)) }
            }
            if let entry = entries.first, entries.count == 1 {
                Button("Rename…") { renaming = entry }
            }
            if !entries.isEmpty {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(entries.map(\.url)) }
            }
            if !entries.isEmpty { Divider() }
            Button("New Folder…") { newFolder = true }
            Button("Refresh") { model.reload() }
            if !entries.isEmpty {
                Divider()
                Button("Move to Trash", role: .destructive) { trashing = entries }
            }
        } primaryAction: { ids in
            guard let id = ids.first, let entry = rows.first(where: { $0.id == id }) else { return }
            if entry.isParent {
                model.goUp()
            } else if entry.isDirectory {
                model.open(entry)
            } else {
                NSWorkspace.shared.open(entry.url)
            }
        }
        .accessibilityIdentifier("localTable")
        .dropDestination(for: URL.self) { urls, _ in
            receive(urls)
            return true
        } isTargeted: {
            isDropTarget = $0
        }
        .overlay {
            if isDropTarget {
                RoundedRectangle(cornerRadius: 6).strokeBorder(NK.Palette.accent, lineWidth: 2).padding(2)
            }
        }
        .sheet(item: $renaming) { entry in
            NameSheet(title: "Rename", confirm: "Rename", initial: entry.name) { name in
                model.rename(entry, to: name)
            }
        }
    }

    private func receive(_ urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        if model.collisions(copying: files).isEmpty {
            model.copyIn(files, replacing: false)
        } else {
            pendingCopy = files
        }
    }
}
