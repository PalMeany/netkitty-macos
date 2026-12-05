import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SftpBrowserView: View {
    @Bindable var model: SftpBrowserModel
    var onClose: () -> Void = {}
    /// The folder the local pane shows. Downloads can go straight there.
    var localFolder: URL?
    /// Called when a download into `localFolder` has finished.
    var onDownloaded: () -> Void = {}
    /// Files the local pane asks to upload. Taken and cleared here, so that a name that
    /// would replace something still asks first.
    @Binding var uploadRequest: [URL]
    @State private var isDropTarget = false
    @State private var newFolderName: String?
    @State private var renaming: RemoteEntry?
    @State private var renameTo = ""
    @State private var deleting: [RemoteEntry] = []
    @State private var chmodEntry: RemoteEntry?
    @State private var pendingUpload: [URL] = []
    @State private var pendingDownload: PendingDownload?
    @State private var keyError: String?
    @Environment(AppModel.self) private var app
    @State private var filter = ""
    @State private var showsHidden = false
    @State private var order = [KeyPathComparator(\RemoteEntry.sortName)]

    private static let sortColumns: [PartialKeyPath<RemoteEntry>: FileListing.Column] = [
        \RemoteEntry.sortName: .name, \RemoteEntry.sortDate: .modified, \RemoteEntry.sortSize: .size,
        \RemoteEntry.kindText: .kind,
    ]

    /// The `..` row. It is drawn here and never comes from the server, whose `..` is dropped.
    private var parentRow: RemoteEntry? {
        guard !model.path.isEmpty, model.path != "/" else { return nil }
        return RemoteEntry(
            name: "..", path: RemotePath.parent(of: model.path), kind: .directory, size: nil,
            permissions: nil, modifiedSecs: nil, unsafeName: false)
    }

    /// What the table shows: `..`, then the folder as sorted and filtered.
    private var rows: [RemoteEntry] {
        let shown = FileListing.visible(model.entries, filter: filter, showsHidden: showsHidden) { $0.name }
        let sorted = FileListing.sorted(shown, by: FileText.sort(order, columns: Self.sortColumns)) { $0.row }
        return (parentRow.map { [$0] } ?? []) + sorted
    }

    private var isReady: Bool { model.phase == .ready && model.connection?.state != .lost }

    private var selected: [RemoteEntry] {
        model.entries.filter { model.selection.contains($0.rowId) && !$0.unsafeName }
    }

    var body: some View {
        // The header stays while the pane connects or fails, as the local pane's does.
        VStack(spacing: 0) {
            paneHeader
            // The path stays under the header in every phase, so both panes line up.
            pathBar
                .disabled(!isReady)
            Divider().overlay(NK.Palette.subtleBorder)
            ZStack {
            VStack(spacing: 0) {
                table
                    .overlay {
                        if isReady, case .noMatches(let hidden) = FileListing.filterResult(
                            model.entries, filter: filter, showsHidden: showsHidden, name: \.name)
                        {
                            FileFilterEmptyState(filter: filter, hidden: hidden) { filter = "" }
                        }
                    }
                if !model.transfers.isEmpty {
                    Divider().overlay(NK.Palette.subtleBorder)
                    TransfersPanel(model: model)
                }
            }
            switch model.phase {
            case .connecting:
                if case .failed(.hostKeyChanged(let host, let port, let trusted, let presented))? =
                    model.connection?.state
                {
                    ChangedHostKeyView(
                        host: host, port: port, trusted: trusted, presented: presented,
                        error: keyError, onReplace: replaceKey,
                        onClose: onClose
                    )
                } else {
                    ConnectionProgressView(
                        hostId: model.hostId, title: model.title,
                        log: model.connection?.log ?? ConnectionLog(), failure: nil,
                        onCancel: { model.cancelConnecting() }
                    )
                }
            case .failed(let message):
                ConnectionProgressView(
                    hostId: model.hostId, title: model.title,
                    log: model.connection?.log ?? ConnectionLog(), failure: message,
                    onClose: onClose, onRetry: { Task { await model.start() } }
                )
            case .closed:
                NKEmptyState(symbol: "bolt.horizontal.circle", title: "Disconnected", message: "This pane is not connected.") {
                    Button("Connect") { Task { await model.start() } }
                        .buttonStyle(NKPrimaryButtonStyle())
                }
                .background(NK.Palette.app)
            case .ready:
                if model.connection?.state == .lost {
                    NKEmptyState(
                        symbol: "bolt.horizontal.circle", title: "The connection dropped",
                        message: "Files stay as they were on the server."
                    ) {
                        Button("Reconnect") { Task { await model.start() } }
                            .buttonStyle(NKPrimaryButtonStyle())
                    }
                    .background(NK.Palette.app)
                }
            }
            }
        }
        .connectionPrompts(model.connection, holder: model.id)
        // A filter is for the folder it was typed in.
        .onChange(of: model.path) { _, _ in filter = "" }
        .onChange(of: uploadRequest) { _, urls in
            guard !urls.isEmpty else { return }
            uploadRequest = []
            receive(urls)
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(
                get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } }
            )
        ) {
            Button("OK") {}
        } message: {
            Text(verbatim: model.errorMessage ?? "")
        }
        .sheet(
            isPresented: Binding(
                get: { newFolderName != nil }, set: { if !$0 { newFolderName = nil } }
            )
        ) {
            NameSheet(title: "New Folder", confirm: "Create", initial: "") { name in
                Task { await model.makeDirectory(named: name) }
            }
        }
        .sheet(item: $renaming) { entry in
            NameSheet(
                title: "Rename", confirm: "Rename", initial: entry.name,
                current: UntrustedText.visible(entry.name)
            ) { name in
                Task { await model.rename(entry, to: name) }
            }
        }
        .sheet(item: $chmodEntry) { entry in
            PermissionsSheet(entry: entry) { mode in
                Task { await model.chmod(entry, mode: mode) }
            }
        }
        .alert(
            deleting.count == 1
                ? "Delete “\(UntrustedText.visible(deleting[0].name))”?"
                : "Delete \(deleting.count) items?",
            isPresented: Binding(get: { !deleting.isEmpty }, set: { if !$0 { deleting = [] } })
        ) {
            Button("Delete", role: .destructive) {
                let items = deleting
                Task { await model.delete(items) }
            }
        } message: {
            Text("This can’t be undone. A folder has to be empty first.")
        }
        .alert(
            "Replace existing files?",
            isPresented: Binding(
                get: { !pendingUpload.isEmpty }, set: { if !$0 { pendingUpload = [] } }
            )
        ) {
            Button("Replace", role: .destructive) {
                let urls = pendingUpload
                Task { await model.upload(urls) }
            }
        } message: {
            Text(
                verbatim: model.collisions(uploading: pendingUpload)
                    .map { UntrustedText.visible($0) }.joined(separator: ", ")
            )
        }
        .alert(
            "Replace files on this Mac?",
            isPresented: Binding(
                get: { pendingDownload != nil }, set: { if !$0 { pendingDownload = nil } }
            ),
            presenting: pendingDownload
        ) { pending in
            Button("Replace", role: .destructive) {
                Task {
                    await model.download(pending.entries, to: pending.folder)
                    onDownloaded()
                }
            }
        } message: { pending in
            Text(
                verbatim: pending.collisions.map { UntrustedText.visible($0) }
                    .joined(separator: ", ")
            )
        }
    }

    private func replaceKey() {
        do {
            try model.connection?.replaceKeyAndReconnect(vault: app.vault)
            keyError = nil
            Task { await model.start() }
        } catch {
            keyError = error.displayMessage
        }
    }

    private var table: some View {
        Table(of: RemoteEntry.self, selection: $model.selection, sortOrder: $order) {
            TableColumn("Name", value: \RemoteEntry.sortName) { (entry: RemoteEntry) in
                FileNameCell(
                    name: UntrustedText.visible(entry.name), isDirectory: entry.kind == .directory,
                    isLink: entry.kind == .symlink,
                    mode: FileText.mode(entry.permissions, isDirectory: entry.kind == .directory, isLink: entry.kind == .symlink),
                    dimmed: entry.name.hasPrefix(".") && entry.name != "..",
                    warning: entry.unsafeName ? "Unsafe name" : nil)
                .help(
                    entry.unsafeName
                        ? "The server sent a name no file should have, so NetKitty won’t open, "
                            + "download or change this."
                        : ""
                )
            }
            // The name takes the room; the date needs no more than it shows.
            .width(min: 150, ideal: 260)
            TableColumn("Date Modified", value: \RemoteEntry.sortDate) { (entry: RemoteEntry) in
                Text(verbatim: FileText.date(entry.row.modified)).foregroundStyle(NK.Palette.secondaryText)
            }
            .width(min: 110, ideal: 140, max: 170)
            TableColumn("Size", value: \RemoteEntry.sortSize) { (entry: RemoteEntry) in
                Text(verbatim: entry.name == ".." ? "" : FileText.size(entry.row.size, isDirectory: entry.kind == .directory))
                    .foregroundStyle(NK.Palette.secondaryText)
            }
            .width(min: 60, ideal: 80, max: 110)
            TableColumn("Kind", value: \RemoteEntry.kindText) { (entry: RemoteEntry) in
                Text(verbatim: entry.kindText).foregroundStyle(NK.Palette.secondaryText)
            }
            .width(min: 50, ideal: 70, max: 100)
        } rows: {
            ForEach(rows, id: \.rowId) { entry in
                TableRow(entry)
                    .itemProvider { dragProvider(for: entry) }
            }
        }
        .contextMenu(forSelectionType: String.self) { paths in
            menu(for: paths)
        } primaryAction: { paths in
            guard let row = paths.first, let entry = rows.first(where: { $0.rowId == row }) else { return }
            if entry.name == "..", entry.path == parentRow?.path {
                Task { await model.goUp() }
            } else {
                Task { await model.open(entry) }
            }
        }
        .accessibilityIdentifier("sftpTable")
        .dropDestination(for: URL.self) { urls, _ in
            guard isReady else { return false }
            receive(urls)
            return true
        } isTargeted: {
            isDropTarget = $0
        }
        .overlay {
            if isDropTarget {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(NK.Palette.accent, lineWidth: 2)
                    .padding(2)
            }
        }
    }

    /// The pane's own header, as in Termius: the host, then Filter and Actions.
    private var paneHeader: some View {
        FilePaneHeader(title: model.title, filter: $filter, canFilter: isReady) {
            OSBadge(hostLabel: model.title, tags: app.vault.host(model.hostId)?.tags ?? [], size: 22)
        } actions: {
            Group {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.refresh() } }
                Button("New Folder…", systemImage: "folder.badge.plus") { newFolderName = "" }
                Toggle("Show Hidden Files", isOn: $showsHidden)
                Divider()
                Button("Upload…", systemImage: "square.and.arrow.up", action: chooseUpload)
                if let localFolder {
                    Button("Download to Local", systemImage: "arrow.left") {
                        download(selected, to: localFolder)
                    }
                    .disabled(selected.isEmpty)
                }
                Button("Download…", systemImage: "square.and.arrow.down") { chooseDownload(selected) }
                    .disabled(selected.isEmpty)
            }
            .disabled(!isReady)
            Divider()
            Button("Close and Pick Another Host", systemImage: "xmark", role: .destructive, action: onClose)
        }
        .accessibilityIdentifier("sftpActions")
    }

    private var pathBar: some View {
        HStack(spacing: 4) {
            Button { Task { await model.goBack() } } label: { Image(systemName: "chevron.left") }
                .disabled(!model.history.canGoBack)
                .help("Back")
            Button { Task { await model.goForward() } } label: { Image(systemName: "chevron.right") }
                .disabled(!model.history.canGoForward)
                .help("Forward")
            NKHorizontalScroll {
                HStack(spacing: 2) {
                    // As the local pane and Termius: no root `/` once inside a folder.
                    let all = RemotePath.crumbs(of: model.path)
                    ForEach(Array((all.count > 1 ? Array(all.dropFirst()) : all).enumerated()), id: \.offset) {
                        index, crumb in
                        if index > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(NK.Palette.tertiaryText)
                        }
                        Button {
                            let path = crumb.path
                            Task { await model.navigate(to: path) }
                        } label: {
                            Label {
                                Text(verbatim: UntrustedText.visible(crumb.name))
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
        // Dimmed until the pane is connected; the bar itself keeps its colour.
        .opacity(isReady ? 1 : 0.45)
        .padding(.horizontal, NK.space.sm)
        .frame(height: 40)
        .background(NK.Palette.sidebar)
    }

    @ViewBuilder
    private func menu(for paths: Set<String>) -> some View {
        let entries = model.entries.filter { paths.contains($0.rowId) && !$0.unsafeName }
        if let entry = entries.first, entries.count == 1 {
            Button("Open") { Task { await model.open(entry) } }
            Divider()
        }
        if !entries.isEmpty {
            if let localFolder {
                Button("Download to Local") { download(entries, to: localFolder) }
            }
            Button("Download…") { chooseDownload(entries) }
        }
        if let entry = entries.first, entries.count == 1 {
            Button("Rename…") { renaming = entry }
            Button("Permissions…") { chmodEntry = entry }
        }
        if !entries.isEmpty {
            Divider()
            Button("Delete…", role: .destructive) { deleting = entries }
        }
        if !entries.isEmpty { Divider() }
        Button("New Folder…") { newFolderName = "" }
        Button("Refresh") { Task { await model.refresh() } }
    }

    private func receive(_ urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        if model.collisions(uploading: files).isEmpty {
            Task { await model.upload(files) }
        } else {
            pendingUpload = files
        }
    }

    private func chooseUpload() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Upload"
        if panel.runModal() == .OK {
            receive(panel.urls)
        }
    }

    private func chooseDownload(_ entries: [RemoteEntry]) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Download Here"
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        download(entries, to: folder)
    }

    private func download(_ entries: [RemoteEntry], to folder: URL) {
        let collisions = model.collisions(downloading: entries, to: folder)
        if collisions.isEmpty {
            Task {
                await model.download(entries, to: folder)
                onDownloaded()
            }
        } else {
            pendingDownload = PendingDownload(
                entries: entries, folder: folder, collisions: collisions
            )
        }
    }

    /// Dragging to Finder downloads into a temporary folder, on demand, and hands the file
    /// over. A hostile name refuses here, and again in `download`, which goes through
    /// `RemotePath.localDestination` like every other save.
    private func dragProvider(for entry: RemoteEntry) -> NSItemProvider {
        guard entry.kind == .file, !entry.unsafeName,
            let name = RemotePath.safeLocalName(entry.name)
        else {
            return NSItemProvider()
        }
        let provider = NSItemProvider()
        provider.suggestedName = name
        let model = self.model
        provider.registerFileRepresentation(
            forTypeIdentifier: UTType.data.identifier, fileOptions: [], visibility: .all
        ) { completion in
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            Task { @MainActor in
                do {
                    try FileManager.default.createDirectory(
                        at: folder, withIntermediateDirectories: true
                    )
                    let refused = await model.download([entry], to: folder)
                    guard refused.isEmpty,
                        let local = RemotePath.localDestination(for: name, in: folder)
                    else { throw CocoaError(.fileWriteInvalidFileName) }
                    completion(local, false, nil)
                } catch {
                    completion(nil, false, error)
                }
            }
            return nil
        }
        return provider
    }
}

extension RemoteEntry: Identifiable {
    public var id: String { rowId }
}

/// A download waiting for the user's word, because it would replace something.
private struct PendingDownload {
    let entries: [RemoteEntry]
    let folder: URL
    let collisions: [String]
}

private struct TransfersPanel: View {
    let model: SftpBrowserModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Transfers").font(NK.Fonts.bodyMedium).foregroundStyle(NK.Palette.text)
                Spacer()
                Button("Clear") { model.clearFinishedTransfers() }
                    .buttonStyle(NKChipButtonStyle())
            }
            .padding(.horizontal, NK.space.md)
            .padding(.top, NK.space.sm)
            NKScrollView {
                VStack(spacing: 6) {
                    ForEach(model.transfers) { TransferRow(item: $0) }
                }
                .padding(NK.space.md)
            }
            .frame(maxHeight: 120)
        }
        .background(NK.Palette.sidebar)
    }
}

private struct TransferRow: View {
    let item: TransferItem

    var body: some View {
        HStack(spacing: NK.space.sm) {
            Image(systemName: item.direction == .upload ? "arrow.up" : "arrow.down")
                .foregroundStyle(NK.Palette.secondaryText)
            Text(verbatim: UntrustedText.visible(item.name))
                .foregroundStyle(NK.Palette.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 220, alignment: .leading)
            switch item.state {
            case .running:
                TransferBar(fraction: item.fraction ?? 0)
                Button {
                    item.cancel()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(NK.Palette.tertiaryText)
                .help("Cancel")
            case .finished:
                Spacer()
                Image(systemName: "checkmark.circle.fill").foregroundStyle(NK.Palette.success)
            case .cancelled:
                Spacer()
                Text("Cancelled").foregroundStyle(NK.Palette.secondaryText)
            case .failed(let message):
                Spacer()
                Text(verbatim: message).foregroundStyle(NK.Palette.danger).lineLimit(1).help(message)
            }
        }
        .font(NK.Fonts.caption)
    }
}

/// A transfer's progress in the accent, on the app's own track.
private struct TransferBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(NK.Palette.selected)
                Capsule().fill(NK.Palette.accentFill)
                    .frame(width: proxy.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 4)
        .accessibilityValue(Text("\(Int(fraction * 100)) percent"))
    }
}

struct NameSheet: View {
    let title: String
    let confirm: String
    let initial: String
    /// The current name as it really reads, when a hidden character could disguise it.
    var current: String?
    let onConfirm: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    /// One path component: a name that holds a slash would land somewhere else.
    private var valid: Bool {
        !name.isEmpty && !name.contains("/") && name != "." && name != ".."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: NK.space.md) {
                Text(verbatim: title).font(NK.Fonts.title).foregroundStyle(NK.Palette.text)
                if let current, current != initial {
                    NKDetailRow(title: "Current name", value: current)
                }
                NKField(symbol: "doc", prompt: "Name", text: $name, identifier: "sftpName")
                if !name.isEmpty, !valid {
                    Text("A name can’t hold a slash or be . or ..")
                        .font(NK.Fonts.caption)
                        .foregroundStyle(NK.Palette.danger)
                }
            }
            .padding(NK.space.xl)
            SheetButtons(confirm: confirm, enabled: valid, onCancel: { dismiss() }) {
                onConfirm(name)
                dismiss()
            }
        }
        .frame(width: 380)
        .background(NK.Palette.overlay)
        .onAppear { name = initial }
    }
}

struct PermissionsSheet: View {
    let entry: RemoteEntry
    let onConfirm: (UInt32) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var mode: UInt32 = 0

    private func bit(_ value: UInt32) -> Binding<Bool> {
        Binding(
            get: { mode & value != 0 },
            set: { mode = $0 ? mode | value : mode & ~value }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                Text(verbatim: UntrustedText.visible(entry.name))
                    .font(NK.Fonts.title)
                    .foregroundStyle(NK.Palette.text)
                Grid(alignment: .leading, verticalSpacing: 8) {
                    GridRow {
                        Text("")
                        Text("Read")
                        Text("Write")
                        Text("Execute")
                    }
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
                    row("Owner", shift: 6)
                    row("Group", shift: 3)
                    row("Others", shift: 0)
                }
                Text(verbatim: String(format: "%03o  %@", mode, RemotePath.modeString(mode)))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(NK.Palette.secondaryText)
            }
            .padding(NK.space.xl)
            SheetButtons(confirm: "Apply", onCancel: { dismiss() }) {
                onConfirm(mode)
                dismiss()
            }
        }
        .frame(width: 340)
        .background(NK.Palette.overlay)
        .onAppear { mode = (entry.permissions ?? 0o644) & 0o777 }
    }

    private func row(_ title: String, shift: UInt32) -> some View {
        GridRow {
            Text(title).font(NK.Fonts.body).foregroundStyle(NK.Palette.text)
            Toggle("", isOn: bit(0o4 << shift)).labelsHidden().tint(NK.Palette.accentFill)
            Toggle("", isOn: bit(0o2 << shift)).labelsHidden().tint(NK.Palette.accentFill)
            Toggle("", isOn: bit(0o1 << shift)).labelsHidden().tint(NK.Palette.accentFill)
        }
    }
}
