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

    private var selected: [RemoteEntry] {
        model.entries.filter { model.selection.contains($0.rowId) && !$0.unsafeName }
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                paneHeader
                pathBar
                Divider()
                table
                if !model.transfers.isEmpty {
                    Divider()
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
                ContentUnavailableView {
                    Label("Disconnected", systemImage: "bolt.horizontal.circle")
                } actions: {
                    Button("Connect") { Task { await model.start() } }
                }
                .background(Color(nsColor: .windowBackgroundColor))
            case .ready:
                if model.connection?.state == .lost {
                    ContentUnavailableView {
                        Label("The connection dropped", systemImage: "bolt.horizontal.circle")
                    } actions: {
                        Button("Reconnect") { Task { await model.start() } }
                    }
                    .background(Color(nsColor: .windowBackgroundColor))
                }
            }
        }
        .connectionPrompts(model.connection, holder: model.id)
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
        Table(of: RemoteEntry.self, selection: $model.selection) {
            TableColumn("Name") { (entry: RemoteEntry) in
                Label {
                    HStack(spacing: 6) {
                        Text(verbatim: UntrustedText.visible(entry.name))
                        if entry.unsafeName {
                            Text("Unsafe name")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.red)
                        }
                    }
                } icon: {
                    Image(systemName: icon(for: entry))
                }
                .help(
                    entry.unsafeName
                        ? "The server sent a name no file should have, so NetKitty won’t open, "
                            + "download or change this."
                        : ""
                )
            }
            TableColumn("Size") { (entry: RemoteEntry) in
                Text(verbatim: size(of: entry)).foregroundStyle(.secondary)
            }
            .width(min: 60, ideal: 80, max: 110)
            TableColumn("Permissions") { (entry: RemoteEntry) in
                Text(verbatim: entry.permissions.map(RemotePath.modeString) ?? "")
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .width(min: 90, ideal: 105, max: 120)
            TableColumn("Modified") { (entry: RemoteEntry) in
                Text(verbatim: modified(entry)).foregroundStyle(.secondary)
            }
            .width(min: 100, ideal: 150)
        } rows: {
            ForEach(model.entries, id: \.rowId) { entry in
                TableRow(entry)
                    .itemProvider { dragProvider(for: entry) }
            }
        }
        .contextMenu(forSelectionType: String.self) { paths in
            menu(for: paths)
        } primaryAction: { paths in
            if let row = paths.first, let entry = model.entries.first(where: { $0.rowId == row }) {
                Task { await model.open(entry) }
            }
        }
        .accessibilityIdentifier("sftpTable")
        .dropDestination(for: URL.self) { urls, _ in
            receive(urls)
            return true
        } isTargeted: {
            isDropTarget = $0
        }
        .overlay {
            if isDropTarget {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(.tint, lineWidth: 2)
                    .padding(2)
            }
        }
    }

    /// The pane's own header, as in Termius: the host, then the actions.
    private var paneHeader: some View {
        HStack(spacing: NK.space.sm) {
            OSBadge(hostLabel: model.title, size: 22)
            Text(verbatim: model.title)
                .font(NK.Fonts.bodyMedium)
                .foregroundStyle(NK.Palette.text)
                .lineLimit(1)
            Spacer()
            Menu {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.refresh() } }
                Button("New Folder…", systemImage: "folder.badge.plus") { newFolderName = "" }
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
                Divider()
                Button("Close and Pick Another Host", systemImage: "xmark", action: onClose)
            } label: {
                HStack(spacing: 4) {
                    Text("Actions")
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                }
                .font(NK.Fonts.body)
                .foregroundStyle(NK.Palette.text)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityIdentifier("sftpActions")
        }
        .padding(.horizontal, NK.space.lg)
        .frame(height: 48)
        .background(NK.Palette.sidebar)
    }

    private var pathBar: some View {
        HStack(spacing: 4) {
            Button { Task { await model.goBack() } } label: { Image(systemName: "chevron.left") }
                .disabled(!model.history.canGoBack)
                .help("Back")
            Button { Task { await model.goForward() } } label: { Image(systemName: "chevron.right") }
                .disabled(!model.history.canGoForward)
                .help("Forward")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(RemotePath.crumbs(of: model.path).enumerated()), id: \.offset) {
                        index, crumb in
                        if index > 1 {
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
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .buttonStyle(NKIconButtonStyle())
        .padding(.horizontal, NK.space.sm)
        .frame(height: 40)
        .background(NK.Palette.sidebar)
    }

    @ViewBuilder
    private func menu(for paths: Set<String>) -> some View {
        let entries = model.entries.filter { paths.contains($0.rowId) && !$0.unsafeName }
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
    }

    private func icon(for entry: RemoteEntry) -> String {
        if entry.unsafeName { return "exclamationmark.triangle.fill" }
        switch entry.kind {
        case .directory: return "folder.fill"
        case .symlink: return "arrow.up.right.square"
        case .file: return "doc"
        case .other: return "questionmark.square"
        }
    }

    private func size(of entry: RemoteEntry) -> String {
        guard entry.kind != .directory, let size = entry.size else { return "" }
        return ByteCountFormatter.string(fromByteCount: Int64(clamping: size), countStyle: .file)
    }

    private func modified(_ entry: RemoteEntry) -> String {
        guard let seconds = entry.modifiedSecs else { return "" }
        return Date(timeIntervalSince1970: TimeInterval(seconds))
            .formatted(date: .abbreviated, time: .shortened)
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
                Text("Transfers").font(.callout.weight(.semibold))
                Spacer()
                Button("Clear") { model.clearFinishedTransfers() }
                    .buttonStyle(.link)
                    .font(.callout)
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(model.transfers) { TransferRow(item: $0) }
                }
                .padding(12)
            }
            .frame(maxHeight: 120)
        }
        .background(.bar)
    }
}

private struct TransferRow: View {
    let item: TransferItem

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: item.direction == .upload ? "arrow.up" : "arrow.down")
                .foregroundStyle(.secondary)
            Text(verbatim: UntrustedText.visible(item.name))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 220, alignment: .leading)
            switch item.state {
            case .running:
                ProgressView(value: item.fraction ?? 0)
                Button {
                    item.cancel()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.borderless)
                .help("Cancel")
            case .finished:
                Spacer()
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .cancelled:
                Spacer()
                Text("Cancelled").foregroundStyle(.secondary)
            case .failed(let message):
                Spacer()
                Text(verbatim: message).foregroundStyle(.red).lineLimit(1).help(message)
            }
        }
        .font(.callout)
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
        VStack(spacing: 0) {
            Form {
                if let current, current != initial {
                    LabeledContent("Current name") { Text(verbatim: current) }
                }
                TextField(title, text: $name)
                    .accessibilityIdentifier("sftpName")
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(minHeight: 80)
            SheetButtons(confirm: confirm, enabled: valid, onCancel: { dismiss() }) {
                onConfirm(name)
                dismiss()
            }
        }
        .sheetForm(width: 380)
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
                    .font(.headline)
                Grid(alignment: .leading, verticalSpacing: 8) {
                    GridRow {
                        Text("")
                        Text("Read")
                        Text("Write")
                        Text("Execute")
                    }
                    .foregroundStyle(.secondary)
                    row("Owner", shift: 6)
                    row("Group", shift: 3)
                    row("Others", shift: 0)
                }
                Text(verbatim: String(format: "%03o  %@", mode, RemotePath.modeString(mode)))
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .padding(20)
            SheetButtons(confirm: "Apply", onCancel: { dismiss() }) {
                onConfirm(mode)
                dismiss()
            }
        }
        .frame(width: 340)
        .onAppear { mode = (entry.permissions ?? 0o644) & 0o777 }
    }

    private func row(_ title: String, shift: UInt32) -> some View {
        GridRow {
            Text(title)
            Toggle("", isOn: bit(0o4 << shift)).labelsHidden()
            Toggle("", isOn: bit(0o2 << shift)).labelsHidden()
            Toggle("", isOn: bit(0o1 << shift)).labelsHidden()
        }
    }
}
