import SwiftUI

/// Vaults → Port Forwarding: a card per rule with its state, and an inspector to edit it.
struct ForwardsView: View {
    @Environment(AppModel.self) private var app
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @AppStorage(VaultViewSection.forwards.layoutKey) private var layout: VaultLayout = .grid
    @AppStorage(VaultViewSection.forwards.sortKey) private var sort: HostSort = .nameAscending
    @State private var editing: PortForwardRecord?
    @State private var hovered: String?

    init(editing: PortForwardRecord? = nil) {
        _editing = State(initialValue: editing)
    }

    /// The forward whose attempt needs an answer, if any. One at a time is enough.
    private var asking: PortForwardRecord? {
        app.vault.forwards.first { record in
            app.forwards.connection(for: record)?.prompt != nil
                && app.forwards.presenter(for: record) != nil
        }
    }

    private var forwards: [PortForwardRecord] {
        ForwardForm.filter(app.vault.forwards, query: search, sort: sort) { app.vault.host($0)?.label ?? "" }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                toolbar
                if app.vault.forwards.isEmpty && editing == nil {
                    NKEmptyState(
                        symbol: "arrow.left.arrow.right", title: "Reach a service through a host",
                        message: app.vault.hosts.isEmpty
                            ? "Add a host first, then forward a port through it."
                            : "Local, remote or a SOCKS proxy. Rules sync with your vault; they run only on this Mac."
                    ) {
                        if let host = app.vault.hosts.first {
                            Button("New Forwarding") { editing = .draft(hostId: host.itemId) }
                                .buttonStyle(NKPrimaryButtonStyle())
                        }
                    }
                } else if forwards.isEmpty && editing?.id != nil || forwards.isEmpty && editing == nil {
                    // Nothing matches, also while a rule is open; a new rule's card still shows.
                    NKEmptyState(
                        symbol: "magnifyingglass", title: "No rules match",
                        message: "Try another name, host or port.")
                } else {
                    NKScrollView {
                        VStack(alignment: .leading, spacing: NK.space.md) {
                            GridSectionTitle(title: "Port Forwarding")
                            VaultItemsGrid(layout: layout, minimum: 300) {
                                if let editing, editing.id == nil {
                                    draftCard(editing)
                                }
                                ForEach(forwards, id: \.itemId) { card($0) }
                            }
                        }
                        .padding(NK.space.xl)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let editing {
                Divider().overlay(NK.Palette.subtleBorder)
                ForwardInspector(record: editing) { self.editing = nil }
                    .id(editing.id ?? "new")
                    .transition(.move(edge: .trailing))
            }
        }
        .background(NK.Palette.app)
        .animation(.easeOut(duration: NK.T.Motion.panel), value: editing?.id)
        .connectionPrompts(
            asking.flatMap { app.forwards.connection(for: $0) },
            holder: asking.flatMap { app.forwards.presenter(for: $0) }
        )
    }

    private var toolbar: some View {
        HStack(spacing: NK.space.sm) {
            NKSplitButton(title: "New forwarding", identifier: "addForward") {
                if let host = app.vault.hosts.first { editing = .draft(hostId: host.itemId) }
            } menu: {
                ForEach(ForwardForm.Kind.allCases, id: \.self) { kind in
                    Button("New \(kind.title) Rule") {
                        guard let host = app.vault.hosts.first else { return }
                        var record = PortForwardRecord.draft(hostId: host.itemId)
                        record.kind = kind.rawValue
                        editing = record
                    }
                }
            }
            .disabled(app.vault.hosts.isEmpty)
            Spacer()
            NKSearchField(text: $search, prompt: "Search rules", focus: $searchFocused)
                .focusesOnFind($searchFocused)
                .frame(maxWidth: 260)
            VaultViewControls(layout: $layout, sort: $sort, identifier: "forwards")
        }
        .padding(.horizontal, NK.space.xl)
        .padding(.vertical, NK.space.md)
        .background(NK.Palette.sidebar)
        .overlay(alignment: .bottom) { Divider().overlay(NK.Palette.subtleBorder) }
    }

    /// The new rule's card while the inspector fills it in.
    private func draftCard(_ record: PortForwardRecord) -> some View {
        HStack(spacing: NK.space.md) {
            Text(verbatim: ForwardForm.kind(of: record).letter)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: NK.size.cardIcon, height: NK.size.cardIcon)
                .background(RoundedRectangle(cornerRadius: NK.size.cardIcon * 0.22).fill(NK.Palette.group))
            Text(record.label.isEmpty ? "New \(ForwardForm.kind(of: record).title) Rule" : record.label)
                .font(NK.Fonts.body)
                .foregroundStyle(NK.Palette.secondaryText)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, NK.space.md)
        .frame(height: layout == .grid ? NK.size.card + 8 : NK.size.row)
        .background(
            RoundedRectangle(cornerRadius: NK.radius.lg)
                .fill(layout == .grid ? NK.Palette.surface : NK.Palette.selected))
        .overlay(
            RoundedRectangle(cornerRadius: NK.radius.lg)
                .strokeBorder(NK.Palette.accent, lineWidth: layout == .grid ? 2 : 1.5))
    }

    /// A card sits on the surface; a row is clear until hovered or picked, as on Hosts.
    private func cardFill(hovered: Bool, selected: Bool) -> Color {
        if layout == .grid { return hovered ? NK.Palette.hover : NK.Palette.surface }
        return selected ? NK.Palette.selected : (hovered ? NK.Palette.hover : .clear)
    }

    private func card(_ record: PortForwardRecord) -> some View {
        let isSelected = editing?.id != nil && editing?.id == record.id
        let kind = ForwardForm.kind(of: record)
        let host = app.vault.host(record.hostId)?.label ?? "Missing host"
        return HStack(spacing: NK.space.md) {
            Text(verbatim: kind.letter)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: NK.size.cardIcon, height: NK.size.cardIcon)
                .background(RoundedRectangle(cornerRadius: NK.size.cardIcon * 0.22).fill(NK.Palette.group))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: record.label).font(NK.Fonts.body).foregroundStyle(NK.Palette.text).lineLimit(1)
                Text(verbatim: "\(host) · \(ForwardForm.route(record))")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            ForwardStatusControl(record: record)
        }
        .padding(.horizontal, NK.space.md)
        .frame(height: layout == .grid ? NK.size.card + 8 : NK.size.row)
        .background(
            RoundedRectangle(cornerRadius: NK.radius.lg)
                .fill(cardFill(hovered: hovered == record.itemId, selected: isSelected)))
        .overlay(
            RoundedRectangle(cornerRadius: NK.radius.lg)
                .strokeBorder(isSelected ? NK.Palette.accent : .clear, lineWidth: layout == .grid ? 2 : 1.5)
        )
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { hovered = record.itemId } else if hovered == record.itemId { hovered = nil }
        }
        .onTapGesture { editing = record }
        .contextMenu {
            Button("Edit", systemImage: "pencil") { editing = record }
            switch app.forwards.status(of: record.itemId) {
            case .stopped, .failed:
                Button("Start", systemImage: "play") { app.forwards.start(record) }
                    .disabled(record.readOnly)
            case .connecting:
                Button("Cancel", systemImage: "xmark") { app.forwards.cancel(record) }
            case .running:
                Button("Stop", systemImage: "stop") { app.forwards.stop(record.itemId) }
            }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) {
                app.forwards.stop(record.itemId)
                if editing?.id == record.id { editing = nil }
                try? app.vault.delete(record.itemId)
            }
            .disabled(record.readOnly)
        }
    }
}

/// Start, stop or retry, with the state beside it.
private struct ForwardStatusControl: View {
    let record: PortForwardRecord
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(spacing: 6) {
            switch app.forwards.status(of: record.itemId) {
            case .stopped:
                Button("Start") { app.forwards.start(record) }
                    .disabled(record.readOnly)
            case .connecting:
                ProgressView().controlSize(.small)
                Button("Cancel") { app.forwards.cancel(record) }
            case .running(let port):
                Circle().fill(NK.Palette.success).frame(width: 7, height: 7)
                Text(verbatim: "Port \(port)").font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
                Button("Stop") { app.forwards.stop(record.itemId) }
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(NK.Palette.danger)
                    .help(message)
                Button("Retry") { app.forwards.start(record) }
            }
        }
        .buttonStyle(NKChipButtonStyle())
    }
}

/// The inspector's full-width action, as every inspector has: Start, Stop or Retry.
private struct ForwardFooterButton: View {
    let record: PortForwardRecord
    let isComplete: Bool
    /// Saves what is typed and starts the rule, so a new rule starts without waiting for
    /// its autosave.
    let onStart: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        switch app.forwards.status(of: record.itemId) {
        case .stopped:
            Button("Start", action: onStart)
                .buttonStyle(NKPrimaryButtonStyle(fullWidth: true))
                .disabled(!isComplete || record.readOnly)
        case .connecting:
            Button("Cancel") { app.forwards.cancel(record) }
                .buttonStyle(NKNeutralWideButtonStyle())
        case .running(let port):
            Button("Stop Forwarding on Port \(String(port))") { app.forwards.stop(record.itemId) }
                .buttonStyle(NKNeutralWideButtonStyle())
        case .failed(let message):
            VStack(spacing: NK.space.sm) {
                Text(verbatim: message)
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Retry") { app.forwards.start(record) }
                    .buttonStyle(NKPrimaryButtonStyle(fullWidth: true))
            }
        }
    }
}

/// A rule's details: kind, a picture of the route, and the addresses. Saved as you type
/// once the rule is complete.
struct ForwardInspector: View {
    let onClose: () -> Void
    @Environment(AppModel.self) private var app
    @State private var record: PortForwardRecord
    @State private var bindPort: String
    @State private var destPort: String
    @State private var error: String?
    @State private var pendingSave: Task<Void, Never>?

    init(record: PortForwardRecord, onClose: @escaping () -> Void) {
        self.onClose = onClose
        _record = State(initialValue: record)
        _bindPort = State(initialValue: record.bindPort == 0 ? "" : String(record.bindPort))
        _destPort = State(initialValue: record.destPort.map(String.init) ?? "")
    }

    private var kind: ForwardForm.Kind { ForwardForm.kind(of: record) }

    private var problem: String? {
        ForwardForm.problem(
            kind: kind, label: record.label, hostId: record.hostId, bindAddress: record.bindAddress,
            bindPort: bindPort, destAddress: record.destAddress ?? "", destPort: destPort)
    }

    var body: some View {
        InspectorPanel(title: record.id == nil ? "New Port Forwarding" : "Port Forwarding", onClose: close, showsMenu: record.id != nil) {
            Button("Delete Rule", role: .destructive) { remove() }
                .disabled(record.id == nil || record.readOnly)
        } content: {
            InspectorSection {
                KindPicker(kind: Binding(get: { kind }, set: { record.kind = $0.rawValue }))
                RouteDiagram(kind: kind)
                FilledLabel(title: "Label", filled: !record.label.isEmpty) {
                    NKField(prompt: "Label", text: $record.label, identifier: "forwardLabel")
                }
                NKPickerField(
                    symbol: "server.rack", prompt: "Host to forward through",
                    selection: Binding(get: { record.hostId.isEmpty ? nil : record.hostId }, set: { record.hostId = $0 ?? "" }),
                    options: app.vault.hosts.map { ($0.itemId, $0.label) })
            }
            InspectorSection(title: kind == .remote ? "Listen on the server" : "Listen on this Mac") {
                FilledLabel(title: "Bind address", filled: !record.bindAddress.isEmpty) {
                    NKField(symbol: "network", prompt: "Bind address", text: $record.bindAddress, identifier: "forwardBind")
                }
                let portTitle = kind == .remote ? "Remote port number" : "Local port number"
                FilledLabel(title: portTitle, filled: !bindPort.isEmpty) {
                    NKField(symbol: "number", prompt: portTitle + " *", text: $bindPort, identifier: "forwardPort")
                }
            }
            if kind != .dynamic {
                InspectorSection(title: kind == .remote ? "Forward to, from this Mac" : "Forward to, from the host") {
                    FilledLabel(title: "Destination address", filled: !(record.destAddress ?? "").isEmpty) {
                        NKField(
                            symbol: "network", prompt: "Destination address *",
                            text: Binding(get: { record.destAddress ?? "" }, set: { record.destAddress = $0.isEmpty ? nil : $0 }),
                            identifier: "forwardDest")
                    }
                    FilledLabel(title: "Destination port number", filled: !destPort.isEmpty) {
                        NKField(symbol: "number", prompt: "Destination port number *", text: $destPort, identifier: "forwardDestPort")
                    }
                }
            }
            if let problem, record.id != nil || !record.label.isEmpty {
                Text(verbatim: problem)
                    .font(NK.Fonts.caption)
                    .foregroundStyle(kind == .dynamic && !ForwardForm.isLoopback(record.bindAddress) ? NK.Palette.danger : NK.Palette.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            FormError(message: error)
        } footer: {
            ForwardFooterButton(record: record, isComplete: problem == nil) {
                pendingSave?.cancel()
                saveNow()
                if let id = record.id, let saved = app.vault.forwards.first(where: { $0.id == id }) {
                    app.forwards.start(saved)
                }
            }
        }
        .onChange(of: record) { _, _ in scheduleSave() }
        .onChange(of: bindPort) { _, _ in scheduleSave() }
        .onChange(of: destPort) { _, _ in scheduleSave() }
        .onDisappear { pendingSave?.cancel(); saveNow() }
    }

    private func scheduleSave() {
        guard !record.readOnly else { return }
        pendingSave?.cancel()
        pendingSave = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            saveNow()
        }
    }

    private func saveNow() {
        guard !record.readOnly, problem == nil, let port = UInt16(bindPort) else { return }
        var rule = record
        rule.bindPort = port
        rule.destPort = kind == .dynamic ? nil : UInt16(destPort)
        if kind == .dynamic { rule.destAddress = nil }
        if let existing = app.vault.forwards.first(where: { $0.id == rule.id }), existing == rule { return }
        do {
            rule.id = try app.vault.save(rule)
            if record.id == nil { record.id = rule.id }
            error = nil
        } catch {
            self.error = error.displayMessage
        }
    }

    private func close() {
        pendingSave?.cancel()
        saveNow()
        onClose()
    }

    private func remove() {
        app.forwards.stop(record.itemId)
        do {
            if let id = record.id { try app.vault.delete(id) }
            pendingSave?.cancel()
            onClose()
        } catch {
            self.error = error.displayMessage
        }
    }
}

/// Local, Remote, Dynamic as one segmented control in the app's style.
private struct KindPicker: View {
    @Binding var kind: ForwardForm.Kind

    var body: some View {
        HStack(spacing: 2) {
            ForEach(ForwardForm.Kind.allCases, id: \.self) { option in
                Button {
                    kind = option
                } label: {
                    Text(verbatim: option.title)
                        .font(NK.Fonts.body)
                        .foregroundStyle(kind == option ? NK.Palette.onAccent : NK.Palette.text)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(RoundedRectangle(cornerRadius: NK.radius.sm).fill(kind == option ? NK.Palette.accentFill : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(kind == option ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(NK.Palette.selected))
    }
}

/// Which way the traffic goes, drawn with symbols: our own picture, not Termius's art.
private struct RouteDiagram: View {
    let kind: ForwardForm.Kind

    var body: some View {
        HStack(spacing: NK.space.sm) {
            node("laptopcomputer", kind == .remote ? "Destination" : "This Mac")
            arrow
            node("server.rack", "Host")
            arrow
            node(kind == .dynamic ? "globe" : "cylinder.split.1x2", kind == .dynamic ? "Anywhere" : (kind == .remote ? "Server port" : "Destination"))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, NK.space.sm)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            kind == .local ? "This Mac to the host to the destination"
                : kind == .remote ? "The server's port to this Mac" : "A SOCKS proxy through the host")
    }

    private var arrow: some View {
        Image(systemName: kind == .remote ? "arrow.left" : "arrow.right")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(NK.Palette.accent)
    }

    private func node(_ symbol: String, _ title: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 18))
                .foregroundStyle(NK.Palette.text)
                .frame(width: 44, height: 40)
                .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(NK.Palette.selected))
            Text(verbatim: title).font(NK.Fonts.micro).foregroundStyle(NK.Palette.secondaryText)
        }
    }
}

/// Vaults → Known Hosts: a card per trusted key, and an inspector to check or forget it.
struct KnownHostsView: View {
    @Environment(AppModel.self) private var app
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @AppStorage(VaultViewSection.knownHosts.layoutKey) private var layout: VaultLayout = .grid
    @AppStorage(VaultViewSection.knownHosts.sortKey) private var sort: HostSort = .nameAscending
    @State private var inspected: KnownHostRecord?
    @State private var forgetting: KnownHostRecord?
    @State private var error: String?

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    NKSearchField(text: $search, prompt: "Search known hosts", focus: $searchFocused).frame(maxWidth: 260)
                        .focusesOnFind($searchFocused)
                    VaultViewControls(layout: $layout, sort: $sort, identifier: "knownHosts")
                }
                .padding(.horizontal, NK.space.xl)
                .padding(.vertical, NK.space.md)
                .background(NK.Palette.sidebar)
                .overlay(alignment: .bottom) { Divider().overlay(NK.Palette.subtleBorder) }
                if app.vault.knownHosts.isEmpty {
                    NKEmptyState(
                        symbol: "checkmark.shield", title: "No known hosts yet",
                        message: "When you trust a server’s key, it appears here, on all your devices.")
                } else if KnownHostListing.filter(app.vault.knownHosts, query: search).isEmpty {
                    NKEmptyState(
                        symbol: "magnifyingglass", title: "No known hosts match",
                        message: "Try another host name, address or key type.")
                } else {
                    NKScrollView {
                        VStack(alignment: .leading, spacing: NK.space.md) {
                            GridSectionTitle(title: "Known Hosts")
                            VaultItemsGrid(layout: layout) {
                                ForEach(KnownHostListing.filter(app.vault.knownHosts, query: search, sort: sort), id: \.itemId) { known in
                                    VaultItemView(
                                        layout: layout,
                                        title: KnownHostListing.title(known), subtitle: KnownHostListing.subtitle(known),
                                        detail: "First trusted \(KnownHostListing.firstSeen(known))",
                                        isSelected: inspected?.id == known.id, showsEdit: false,
                                        onEdit: { inspected = known }
                                    ) {
                                        SymbolBadge(symbol: "checkmark.shield.fill")
                                    }
                                    .onTapGesture { inspected = known }
                                    .contextMenu {
                                        Button("Forget…", systemImage: "trash", role: .destructive) { forgetting = known }
                                    }
                                }
                            }
                            FormError(message: error)
                        }
                        .padding(NK.space.xl)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let known = inspected {
                Divider().overlay(NK.Palette.subtleBorder)
                InspectorPanel(title: "Known Host", onClose: { inspected = nil }) {
                    Button("Forget Host", role: .destructive) { forgetting = known }
                } content: {
                    InspectorSection {
                        HStack(spacing: NK.space.sm) {
                            SymbolBadge(symbol: "checkmark.shield.fill", size: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: KnownHostListing.title(known)).font(NK.Fonts.bodyMedium).foregroundStyle(NK.Palette.text)
                                Text(verbatim: "First trusted \(KnownHostListing.firstSeen(known))")
                                    .font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
                            }
                        }
                    }
                    InspectorSection(title: "Key") {
                        NKDetailRow(title: "Type", value: known.algorithm)
                        Text(verbatim: known.fingerprintSha256)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(NK.Palette.secondaryText)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Compare it with the server’s own: ssh-keygen -lf on its host key.")
                            .font(NK.Fonts.caption)
                            .foregroundStyle(NK.Palette.tertiaryText)
                    }
                } footer: {
                    Button("Forget Host", role: .destructive) { forgetting = known }
                        .buttonStyle(NKNeutralWideButtonStyle(destructive: true))
                }
                .id(known.itemId)
                .transition(.move(edge: .trailing))
            }
        }
        .background(NK.Palette.app)
        .animation(.easeOut(duration: NK.T.Motion.panel), value: inspected?.id)
        .alert(
            "Forget this host?",
            isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }),
            presenting: forgetting
        ) { known in
            Button("Forget", role: .destructive) {
                do {
                    try app.vault.delete(known.itemId)
                    if inspected?.id == known.id { inspected = nil }
                    error = nil
                } catch {
                    self.error = error.displayMessage
                }
            }
        } message: { _ in
            Text("Next time you connect, you’ll have to verify its key again.")
        }
    }
}
