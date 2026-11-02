import SwiftUI

struct HostEdit: Identifiable {
    let id = UUID()
    let record: HostRecord
}

struct HostsView: View {
    let groupId: String?
    @Environment(AppModel.self) private var app
    @Environment(SessionManager.self) private var sessions
    @State private var search = ""
    @State private var selection: Set<String> = []
    @State private var editing: HostEdit?
    @State private var deleting: [HostRecord] = []
    @State private var error: String?

    private var hosts: [HostRecord] {
        app.vault.hosts(inGroup: groupId, matching: search)
    }

    private var selectedHost: HostRecord? {
        selection.count == 1 ? selection.first.flatMap(app.vault.host) : nil
    }

    private func connection(of host: HostRecord) -> String {
        let user = app.vault.resolvedIdentity(for: host)?.username
        let address = host.port == 22 ? host.address : "\(host.address):\(host.port)"
        return user.map { "\($0)@\(address)" } ?? address
    }

    var body: some View {
        @Bindable var requests = MainWindowRequests.shared
        Table(hosts.map(ItemRow.init), selection: $selection) {
            TableColumn("Name") { (row: ItemRow<HostRecord>) in let host = row.value;
                HStack(spacing: 6) {
                    Image(systemName: "server.rack").foregroundStyle(.secondary)
                    Text(verbatim: host.label)
                    if host.readOnly {
                        Image(systemName: "lock")
                            .foregroundStyle(.secondary)
                            .help("Written by a newer NetKitty. Update to edit this host.")
                    }
                }
            }
            TableColumn("Address") { (row: ItemRow<HostRecord>) in let host = row.value;
                Text(verbatim: connection(of: host)).foregroundStyle(.secondary)
            }
            TableColumn("Group") { (row: ItemRow<HostRecord>) in let host = row.value;
                Text(verbatim: app.vault.group(host.groupId)?.name ?? "").foregroundStyle(.secondary)
            }
            TableColumn("Tags") { (row: ItemRow<HostRecord>) in let host = row.value;
                Text(verbatim: host.tags.joined(separator: ", ")).foregroundStyle(.secondary)
            }
        }
        .contextMenu(forSelectionType: String.self) { ids in
            menu(for: ids)
        } primaryAction: { ids in
            ids.first.map { sessions.openTerminal(hostId: $0) }
        }
        .accessibilityIdentifier("hostsTable")
        .overlay { emptyState }
        .searchable(text: $search, prompt: "Search hosts")
        .navigationTitle(app.vault.group(groupId)?.name ?? "Hosts")
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) {
            if error != nil {
                FormError(message: error).padding(8)
            }
        }
        .sheet(item: $editing) { HostEditor(record: $0.record) }
        .onChange(of: requests.newHost) { _, requested in
            if requested {
                requests.newHost = false
                editing = HostEdit(record: .draft(groupId: groupId))
            }
        }
        .alert(
            deleting.count == 1 ? "Delete this host?" : "Delete \(deleting.count) hosts?",
            isPresented: Binding(get: { !deleting.isEmpty }, set: { if !$0 { deleting = [] } })
        ) {
            Button("Delete", role: .destructive) { delete() }
        } message: {
            Text("This removes it from every device that syncs with this vault.")
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Button {
                selectedHost.map { sessions.openTerminal(hostId: $0.itemId) }
            } label: {
                Label("Connect", systemImage: "terminal")
            }
            .disabled(selectedHost == nil)
            .accessibilityIdentifier("connectHost")
            Button {
                selectedHost.map { sessions.openFiles(hostId: $0.itemId) }
            } label: {
                Label("Files", systemImage: "folder")
            }
            .disabled(selectedHost == nil)
            Button {
                editing = HostEdit(record: .draft(groupId: groupId))
            } label: {
                Label("Add Host", systemImage: "plus")
            }
            .accessibilityIdentifier("addHost")
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if hosts.isEmpty {
            if search.isEmpty {
                ContentUnavailableView {
                    Label("No hosts yet", systemImage: "server.rack")
                } description: {
                    Text("Add a host to connect to it, browse its files or forward ports.")
                } actions: {
                    Button("Add Host") { editing = HostEdit(record: .draft(groupId: groupId)) }
                }
            } else {
                ContentUnavailableView.search(text: search)
            }
        }
    }

    @ViewBuilder
    private func menu(for ids: Set<String>) -> some View {
        let hosts = ids.compactMap(app.vault.host)
        if let host = hosts.first, hosts.count == 1 {
            Button("Connect") { sessions.openTerminal(hostId: host.itemId) }
            Button("Connect in New Window") {
                sessions.openTerminal(hostId: host.itemId, newWindow: true)
            }
            Button("Browse Files") { sessions.openFiles(hostId: host.itemId) }
            Divider()
            Button("Edit…") { editing = HostEdit(record: host) }
                .disabled(host.readOnly)
        }
        if !hosts.isEmpty {
            Button("Delete…", role: .destructive) { deleting = hosts }
        }
    }

    private func delete() {
        do {
            for host in deleting {
                try app.vault.delete(host.itemId)
            }
            selection = []
            error = nil
        } catch {
            self.error = error.displayMessage
        }
        deleting = []
    }
}

struct HostEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var record: HostRecord
    @State private var port: String
    @State private var tags: String
    @State private var keepalive: String
    @State private var error: String?
    @State private var newIdentity: IdentityEdit?

    init(record: HostRecord) {
        _record = State(initialValue: record)
        _port = State(initialValue: String(record.port))
        _tags = State(initialValue: record.tags.joined(separator: ", "))
        _keepalive = State(initialValue: record.keepaliveSecs.map(String.init) ?? "")
    }

    private var parsedPort: UInt16? {
        UInt16(port).flatMap { $0 > 0 ? $0 : nil }
    }

    private var canSave: Bool {
        !record.label.trimmingCharacters(in: .whitespaces).isEmpty
            && !record.address.trimmingCharacters(in: .whitespaces).isEmpty
            && parsedPort != nil
            && (keepalive.isEmpty || UInt32(keepalive) != nil)
            && !record.readOnly
    }

    private var identityHint: String? {
        guard record.identityId == nil else { return nil }
        if let inherited = app.vault.resolvedIdentity(for: record) {
            return "Uses “\(inherited.label)” from its group."
        }
        return "A host needs an identity before it can connect."
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                if record.readOnly {
                    Label(
                        "A newer NetKitty wrote this host. Update the app to edit it.",
                        systemImage: "lock"
                    )
                }
                Section {
                    TextField("Name", text: $record.label, prompt: Text("Web server"))
                        .accessibilityIdentifier("hostLabel")
                    TextField("Address", text: $record.address, prompt: Text("example.com"))
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("hostAddress")
                    TextField("Port", text: $port)
                        .accessibilityIdentifier("hostPort")
                }
                Section {
                    Picker("Identity", selection: $record.identityId) {
                        Text("None").tag(String?.none)
                        ForEach(app.vault.identities, id: \.itemId) { identity in
                            Text(verbatim: "\(identity.label) (\(identity.username))")
                                .tag(String?.some(identity.itemId))
                        }
                    }
                    .accessibilityIdentifier("hostIdentity")
                    Button("New Identity…") { newIdentity = IdentityEdit(record: .draft()) }
                    if let identityHint {
                        Text(verbatim: identityHint)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    Picker("Group", selection: $record.groupId) {
                        Text("None").tag(String?.none)
                        ForEach(app.vault.groups, id: \.itemId) { group in
                            Text(verbatim: group.name).tag(String?.some(group.itemId))
                        }
                    }
                    TextField("Tags", text: $tags, prompt: Text("Separated by commas"))
                    TextField("Keepalive", text: $keepalive, prompt: Text("Default"))
                    TextField(
                        "Notes",
                        text: Binding(
                            get: { record.notes ?? "" },
                            set: { record.notes = $0.isEmpty ? nil : $0 }
                        ),
                        axis: .vertical
                    )
                    .lineLimit(2...5)
                }
                if error != nil { FormError(message: error) }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(minHeight: 430)
            SheetButtons(
                confirm: record.id == nil ? "Add Host" : "Save", enabled: canSave,
                onCancel: { dismiss() }, onConfirm: save
            )
        }
        .sheetForm()
        .sheet(item: $newIdentity) { edit in
            IdentityEditor(record: edit.record) { id in record.identityId = id }
        }
    }

    private func save() {
        guard let parsedPort else { return }
        record.port = parsedPort
        record.label = record.label.trimmingCharacters(in: .whitespaces)
        record.address = record.address.trimmingCharacters(in: .whitespaces)
        record.tags = tags.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        record.keepaliveSecs = keepalive.isEmpty ? nil : UInt32(keepalive)
        do {
            try app.vault.save(record)
            dismiss()
        } catch {
            self.error = error.displayMessage
        }
    }
}

struct GroupEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State var record: GroupRecord
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Name", text: $record.name)
                    .accessibilityIdentifier("groupName")
                Picker("Default identity", selection: $record.defaultIdentityId) {
                    Text("None").tag(String?.none)
                    ForEach(app.vault.identities, id: \.itemId) { identity in
                        Text(verbatim: identity.label).tag(String?.some(identity.itemId))
                    }
                }
                if error != nil { FormError(message: error) }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(minHeight: 140)
            SheetButtons(
                confirm: record.id == nil ? "Add Group" : "Save",
                enabled: !record.name.trimmingCharacters(in: .whitespaces).isEmpty,
                onCancel: { dismiss() }
            ) {
                do {
                    try app.vault.save(record)
                    dismiss()
                } catch {
                    self.error = error.displayMessage
                }
            }
        }
        .sheetForm(width: 420)
    }
}
