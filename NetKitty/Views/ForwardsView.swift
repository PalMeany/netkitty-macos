import SwiftUI

struct ForwardEdit: Identifiable {
    let id = UUID()
    let record: PortForwardRecord
}

struct ForwardsView: View {
    @Environment(AppModel.self) private var app
    @State private var selection: Set<String> = []
    @State private var editing: ForwardEdit?
    @State private var deleting: PortForwardRecord?
    @State private var error: String?

    private func route(_ record: PortForwardRecord) -> String {
        let bind = "\(record.bindAddress):\(record.bindPort)"
        guard record.kind != "dynamic" else { return "\(bind) (SOCKS5)" }
        let destination = "\(record.destAddress ?? ""):\(record.destPort.map(String.init) ?? "")"
        return record.kind == "remote" ? "remote \(bind) → \(destination)" : "\(bind) → \(destination)"
    }

    /// The forward whose attempt needs an answer, if any. One at a time is enough.
    private var asking: PortForwardRecord? {
        app.vault.forwards.first { record in
            app.forwards.connection(for: record)?.prompt != nil
                && app.forwards.presenter(for: record) != nil
        }
    }

    private var hostNames: [String: String] {
        Dictionary(uniqueKeysWithValues: app.vault.hosts.map { ($0.itemId, $0.label) })
    }

    @ViewBuilder
    private var table: some View {
        let names = hostNames
        Table(of: ItemRow<PortForwardRecord>.self, selection: $selection) {
            TableColumn("Name") { (row: ItemRow<PortForwardRecord>) in let record = row.value;
                Text(verbatim: record.label)
            }
            TableColumn("Host") { (row: ItemRow<PortForwardRecord>) in let record = row.value;
                SecondaryCell(text: names[record.hostId] ?? "Missing host")
            }
            TableColumn("Kind") { (row: ItemRow<PortForwardRecord>) in let record = row.value;
                SecondaryCell(text: record.kind.capitalized)
            }
            .width(min: 60, ideal: 70, max: 90)
            TableColumn("Route") { (row: ItemRow<PortForwardRecord>) in let record = row.value;
                SecondaryCell(text: route(record), monospaced: true)
            }
            TableColumn("Status") { (row: ItemRow<PortForwardRecord>) in let record = row.value;
                ForwardStatusCell(record: record)
            }
            .width(min: 130, ideal: 170)
        } rows: {
            ForEach(app.vault.forwards.map(ItemRow.init)) { row in
                TableRow(row)
            }
        }
    }

    var body: some View {
        table
        .contextMenu(forSelectionType: String.self) { ids in
            if let record = app.vault.forwards.first(where: { ids.contains($0.itemId) }) {
                Button("Edit…") { editing = ForwardEdit(record: record) }
                    .disabled(record.readOnly)
                Button("Delete…", role: .destructive) { deleting = record }
            }
        }
        .overlay {
            if app.vault.forwards.isEmpty {
                ContentUnavailableView {
                    Label("No port forwards yet", systemImage: "arrow.left.arrow.right")
                } description: {
                    Text("Reach a service through a host: local, remote or SOCKS proxy.")
                } actions: {
                    if let host = app.vault.hosts.first {
                        Button("Add Forward") {
                            editing = ForwardEdit(record: .draft(hostId: host.itemId))
                        }
                    } else {
                        Text("Add a host first.")
                    }
                }
            }
        }
        .navigationTitle("Port Forwards")
        .toolbar {
            Button {
                app.vault.hosts.first.map {
                    editing = ForwardEdit(record: .draft(hostId: $0.itemId))
                }
            } label: {
                Label("Add Forward", systemImage: "plus")
            }
            .disabled(app.vault.hosts.isEmpty)
        }
        .safeAreaInset(edge: .bottom) {
            if error != nil { FormError(message: error).padding(8) }
        }
        .sheet(item: $editing) { ForwardEditor(record: $0.record) }
        .connectionPrompts(
            asking.flatMap { app.forwards.connection(for: $0) },
            holder: asking.flatMap { app.forwards.presenter(for: $0) }
        )
        .alert(
            "Delete this forward?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { record in
            Button("Delete", role: .destructive) {
                app.forwards.stop(record.itemId)
                do {
                    try app.vault.delete(record.itemId)
                    error = nil
                } catch {
                    self.error = error.displayMessage
                }
            }
        }
    }
}

private struct SecondaryCell: View {
    let text: String
    var monospaced = false

    var body: some View {
        Text(verbatim: text)
            .font(monospaced ? .system(.body, design: .monospaced) : .body)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
    }
}

private struct ForwardStatusCell: View {
    let record: PortForwardRecord
    @Environment(AppModel.self) private var app

    var body: some View {
        let status = app.forwards.status(of: record.itemId)
        HStack(spacing: 6) {
            switch status {
            case .stopped:
                Button("Start") { app.forwards.start(record) }
                    .disabled(record.readOnly)
            case .connecting:
                ProgressView().controlSize(.small)
                Button("Cancel") { app.forwards.cancel(record) }
            case .running(let port):
                Image(systemName: "circle.fill")
                    .foregroundStyle(.green)
                    .font(.system(size: 8))
                Text("Port \(String(port))")
                Button("Stop") { app.forwards.stop(record.itemId) }
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .help(message)
                Button("Retry") { app.forwards.start(record) }
            }
        }
    }
}

struct ForwardEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var record: PortForwardRecord
    @State private var bindPort: String
    @State private var destPort: String
    @State private var error: String?

    init(record: PortForwardRecord) {
        _record = State(initialValue: record)
        _bindPort = State(initialValue: record.bindPort == 0 ? "" : String(record.bindPort))
        _destPort = State(initialValue: record.destPort.map(String.init) ?? "")
    }

    private var isDynamic: Bool { record.kind == "dynamic" }

    private var canSave: Bool {
        guard !record.label.isEmpty, UInt16(bindPort) != nil, !record.readOnly else { return false }
        return isDynamic || (!(record.destAddress ?? "").isEmpty && UInt16(destPort) != nil)
    }

    private var isLoopback: Bool {
        ["127.0.0.1", "::1", "localhost"].contains(record.bindAddress)
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Name", text: $record.label)
                    Picker("Host", selection: $record.hostId) {
                        ForEach(app.vault.hosts, id: \.itemId) { host in
                            Text(verbatim: host.label).tag(host.itemId)
                        }
                    }
                    Picker("Kind", selection: $record.kind) {
                        Text("Local").tag("local")
                        Text("Remote").tag("remote")
                        Text("Dynamic (SOCKS)").tag("dynamic")
                    }
                    .pickerStyle(.segmented)
                }
                Section(record.kind == "remote" ? "Listen on the server" : "Listen on this Mac") {
                    TextField("Address", text: $record.bindAddress)
                        .autocorrectionDisabled()
                    TextField("Port", text: $bindPort)
                    if isDynamic && !isLoopback {
                        Text("This proxy has no password, so keep it on 127.0.0.1.")
                            .foregroundStyle(.red)
                    }
                }
                if !isDynamic {
                    Section(record.kind == "remote" ? "Forward to, from this Mac" : "Forward to, from the host") {
                        TextField(
                            "Address",
                            text: Binding(
                                get: { record.destAddress ?? "" },
                                set: { record.destAddress = $0.isEmpty ? nil : $0 }
                            )
                        )
                        .autocorrectionDisabled()
                        TextField("Port", text: $destPort)
                    }
                }
                if error != nil { FormError(message: error) }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(minHeight: 380)
            SheetButtons(
                confirm: record.id == nil ? "Add Forward" : "Save", enabled: canSave,
                onCancel: { dismiss() }, onConfirm: save
            )
        }
        .sheetForm()
    }

    private func save() {
        guard let port = UInt16(bindPort) else { return }
        record.bindPort = port
        record.destPort = isDynamic ? nil : UInt16(destPort)
        if isDynamic { record.destAddress = nil }
        do {
            try app.vault.save(record)
            dismiss()
        } catch {
            self.error = error.displayMessage
        }
    }
}
