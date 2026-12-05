import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The left pane of the SFTP tab: a folder on this Mac. Files dragged in are copied here;
/// rows dragged out go to the remote pane, or to Finder.
struct LocalPaneView: View {
    @Bindable var model: LocalBrowserModel
    /// Uploads the selection to the remote pane, when one is open.
    var onUpload: (([URL]) -> Void)?
    @State private var isDropTarget = false
    @State private var newFolder = false
    @State private var trashing: [LocalEntry] = []
    @State private var pendingCopy: [URL] = []

    var body: some View {
        VStack(spacing: 0) {
            header
            pathBar
            Divider()
            table
        }
        .background(NK.Palette.app)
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
    }

    private var header: some View {
        HStack(spacing: NK.space.sm) {
            SymbolBadge(symbol: "laptopcomputer", color: NK.Palette.accentFill, size: 22)
            Text("Local")
                .font(NK.Fonts.bodyMedium)
                .foregroundStyle(NK.Palette.text)
            Spacer()
            Menu {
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
            .accessibilityIdentifier("localActions")
        }
        .padding(.horizontal, NK.space.lg)
        .frame(height: 48)
        .background(NK.Palette.sidebar)
    }

    private var pathBar: some View {
        HStack(spacing: 4) {
            Button { model.goBack() } label: { Image(systemName: "chevron.left") }
                .disabled(!model.history.canGoBack)
                .help("Back")
            Button { model.goForward() } label: { Image(systemName: "chevron.right") }
                .disabled(!model.history.canGoForward)
                .help("Forward")
            ScrollView(.horizontal, showsIndicators: false) {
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

    private var table: some View {
        Table(of: LocalEntry.self, selection: $model.selection) {
            TableColumn("Name") { (entry: LocalEntry) in
                Label {
                    Text(verbatim: entry.name)
                        .foregroundStyle(entry.isHidden ? NK.Palette.secondaryText : NK.Palette.text)
                } icon: {
                    Image(systemName: entry.isDirectory ? "folder.fill" : "doc")
                        .foregroundStyle(entry.isDirectory ? NK.Palette.accent : NK.Palette.secondaryText)
                }
            }
            TableColumn("Date Modified") { (entry: LocalEntry) in
                Text(verbatim: entry.modified?.formatted(date: .numeric, time: .shortened) ?? "")
                    .foregroundStyle(NK.Palette.secondaryText)
            }
            .width(min: 110, ideal: 150)
            TableColumn("Size") { (entry: LocalEntry) in
                Text(verbatim: entry.isDirectory ? "--" : entry.size.map {
                    ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
                } ?? "")
                .foregroundStyle(NK.Palette.secondaryText)
            }
            .width(min: 60, ideal: 80, max: 110)
        } rows: {
            ForEach(model.entries) { entry in
                TableRow(entry)
                    .itemProvider { NSItemProvider(contentsOf: entry.url) }
            }
        }
        .contextMenu(forSelectionType: String.self) { ids in
            let entries = model.entries.filter { ids.contains($0.id) }
            if let onUpload, !entries.isEmpty {
                Button("Upload to Remote") { onUpload(entries.map(\.url)) }
            }
            if !entries.isEmpty {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(entries.map(\.url)) }
                Divider()
                Button("Move to Trash", role: .destructive) { trashing = entries }
            }
        } primaryAction: { ids in
            if let id = ids.first, let entry = model.entries.first(where: { $0.id == id }) {
                if entry.isDirectory { model.open(entry) } else { NSWorkspace.shared.open(entry.url) }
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
