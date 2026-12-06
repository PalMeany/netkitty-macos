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
                ForwardInspector(record: editing, startsWizard: editing.id == nil) { self.editing = nil }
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
/// once the rule is complete. A new rule starts as the wizard: the kind first, with the
/// picture and a line on what it does, then the fields.
struct ForwardInspector: View {
    let onClose: () -> Void
    @Environment(AppModel.self) private var app
    @State private var record: PortForwardRecord
    @State private var bindPort: String
    @State private var destPort: String
    @State private var error: String?
    @State private var pendingSave: Task<Void, Never>?
    /// The wizard's step, or nil for the plain form.
    @State private var step: ForwardWizard.Step?
    /// Set when Save was pressed with fields missing, so each says what it needs.
    @State private var showsProblems = false

    /// `step` and `showsProblems` open the wizard part way, for the offscreen renders.
    init(
        record: PortForwardRecord, startsWizard: Bool = false, step: ForwardWizard.Step? = nil,
        showsProblems: Bool = false, onClose: @escaping () -> Void
    ) {
        self.onClose = onClose
        _record = State(initialValue: record)
        _bindPort = State(initialValue: record.bindPort == 0 ? "" : String(record.bindPort))
        _destPort = State(initialValue: record.destPort.map(String.init) ?? "")
        _step = State(initialValue: step ?? (startsWizard && record.id == nil ? .kind : nil))
        _showsProblems = State(initialValue: showsProblems)
    }

    private var kind: ForwardForm.Kind { ForwardForm.kind(of: record) }

    private var problems: [ForwardForm.Field: String] {
        ForwardForm.problems(
            kind: kind, label: record.label, hostId: record.hostId, bindAddress: record.bindAddress,
            bindPort: bindPort, destAddress: record.destAddress ?? "", destPort: destPort)
    }

    private var problem: String? {
        ForwardForm.problem(
            kind: kind, label: record.label, hostId: record.hostId, bindAddress: record.bindAddress,
            bindPort: bindPort, destAddress: record.destAddress ?? "", destPort: destPort)
    }

    private var diagram: ForwardWizard.Diagram {
        ForwardWizard.diagram(
            kind: kind, hostLabel: app.vault.host(record.hostId)?.label, bindAddress: record.bindAddress,
            bindPort: bindPort, destAddress: record.destAddress ?? "", destPort: destPort)
    }

    var body: some View {
        InspectorPanel(title: record.id == nil ? "New Port Forwarding" : "Port Forwarding", onClose: close, showsMenu: record.id != nil) {
            Button("Delete Rule", role: .destructive) { remove() }
                .disabled(record.id == nil || record.readOnly)
        } content: {
            switch step {
            case .kind?: kindStep
            case .details?: fields(wizard: true)
            case nil: fields(wizard: false)
            }
        } footer: {
            switch step {
            case .kind?:
                VStack(spacing: NK.space.sm) {
                    Button("Continue") { step = .details }
                        .buttonStyle(NKPrimaryButtonStyle(fullWidth: true))
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("forwardWizardContinue")
                    Button("Skip wizard") { step = nil }
                        .buttonStyle(NKNeutralWideButtonStyle())
                        .accessibilityIdentifier("forwardWizardSkip")
                }
            case .details?:
                HStack(spacing: NK.space.sm) {
                    Button("Back") { step = .kind }
                        .buttonStyle(NKNeutralWideButtonStyle())
                        .accessibilityIdentifier("forwardWizardBack")
                    Button("Save Rule", action: finishWizard)
                        .buttonStyle(NKPrimaryButtonStyle(fullWidth: true))
                        .accessibilityIdentifier("forwardWizardSave")
                }
            case nil:
                ForwardFooterButton(record: record, isComplete: problem == nil) {
                    pendingSave?.cancel()
                    saveNow()
                    if let id = record.id, let saved = app.vault.forwards.first(where: { $0.id == id }) {
                        app.forwards.start(saved)
                    }
                }
            }
        }
        .onChange(of: record) { _, _ in scheduleSave() }
        .onChange(of: bindPort) { _, _ in scheduleSave() }
        .onChange(of: destPort) { _, _ in scheduleSave() }
        .onDisappear { pendingSave?.cancel(); saveNow() }
    }

    // MARK: Steps

    /// Step 1: which way the traffic goes.
    private var kindStep: some View {
        InspectorSection {
            WizardStepTitle(step: .kind, title: "Select the forwarding type")
            KindPicker(kind: kindBinding)
            ForwardIllustration(diagram: diagram)
            Text(verbatim: ForwardWizard.summary(kind))
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("forwardWizardSummary")
        }
    }

    private var kindBinding: Binding<ForwardForm.Kind> {
        Binding(get: { kind }, set: { record.kind = $0.rawValue })
    }

    /// The fields: step 2 of the wizard, or the whole form.
    @ViewBuilder
    private func fields(wizard: Bool) -> some View {
        let shown = showsProblems ? problems : [:]
        InspectorSection {
            if wizard {
                WizardStepTitle(step: .details, title: "\(kind.title) forwarding")
            } else {
                KindPicker(kind: kindBinding)
            }
            ForwardIllustration(diagram: diagram)
            FilledLabel(title: "Label", filled: !record.label.isEmpty) {
                NKField(prompt: "Label", text: $record.label, identifier: "forwardLabel")
            }
            FieldProblem(message: shown[.label])
            NKPickerField(
                symbol: "server.rack", prompt: "Host to forward through",
                selection: Binding(get: { record.hostId.isEmpty ? nil : record.hostId }, set: { record.hostId = $0 ?? "" }),
                options: app.vault.hosts.map { ($0.itemId, $0.label) })
            FieldProblem(message: shown[.host])
        }
        InspectorSection(title: kind == .remote ? "Listen on the server" : "Listen on this Mac") {
            FilledLabel(title: "Bind address", filled: !record.bindAddress.isEmpty) {
                NKField(symbol: "network", prompt: "Bind address", text: $record.bindAddress, identifier: "forwardBind")
            }
            FieldProblem(message: shown[.bindAddress])
            let portTitle = kind == .remote ? "Remote port number" : "Local port number"
            FilledLabel(title: portTitle, filled: !bindPort.isEmpty) {
                NKField(symbol: "number", prompt: portTitle + " *", text: $bindPort, identifier: "forwardPort")
            }
            FieldProblem(message: shown[.bindPort])
        }
        if kind != .dynamic {
            InspectorSection(title: kind == .remote ? "Forward to, from this Mac" : "Forward to, from the host") {
                FilledLabel(title: "Destination address", filled: !(record.destAddress ?? "").isEmpty) {
                    NKField(
                        symbol: "network", prompt: "Destination address *",
                        text: Binding(get: { record.destAddress ?? "" }, set: { record.destAddress = $0.isEmpty ? nil : $0 }),
                        identifier: "forwardDest")
                }
                FieldProblem(message: shown[.destAddress])
                FilledLabel(title: "Destination port number", filled: !destPort.isEmpty) {
                    NKField(symbol: "number", prompt: "Destination port number *", text: $destPort, identifier: "forwardDestPort")
                }
                FieldProblem(message: shown[.destPort])
            }
        }
        if !wizard, !showsProblems, let problem, record.id != nil || !record.label.isEmpty {
            Text(verbatim: problem)
                .font(NK.Fonts.caption)
                .foregroundStyle(kind == .dynamic && !ForwardForm.isLoopback(record.bindAddress) ? NK.Palette.danger : NK.Palette.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        FormError(message: error)
        if !wizard, record.id == nil {
            VStack(spacing: 2) {
                Text("Need help setting up the rule?")
                    .foregroundStyle(NK.Palette.secondaryText)
                Button("Open the Port Forwarding Wizard") { step = .kind }
                    .buttonStyle(.plain)
                    .foregroundStyle(NK.Palette.accent)
                    .accessibilityIdentifier("forwardOpenWizard")
            }
            .font(NK.Fonts.caption)
            .frame(maxWidth: .infinity)
            .padding(.top, NK.space.sm)
        }
    }

    /// Save Rule on the last step: every missing field says so, or the rule is saved and
    /// the inspector becomes the rule's own, with Start.
    private func finishWizard() {
        guard problems.isEmpty else {
            showsProblems = true
            return
        }
        pendingSave?.cancel()
        saveNow()
        guard error == nil else { return }
        showsProblems = false
        step = nil
    }

    // MARK: Saving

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

/// "Step 1 of 2" over the step's question.
private struct WizardStepTitle: View {
    let step: ForwardWizard.Step
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: "Step \(step.number) of \(ForwardWizard.Step.count)")
                .font(NK.Fonts.micro)
                .foregroundStyle(NK.Palette.secondaryText)
            Text(verbatim: title)
                .font(NK.Fonts.bodyMedium)
                .foregroundStyle(NK.Palette.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// What a field still needs, under it.
private struct FieldProblem: View {
    let message: String?

    var body: some View {
        if let message {
            Label {
                Text(verbatim: message)
            } icon: {
                Image(systemName: "exclamationmark.circle.fill")
            }
            .font(NK.Fonts.caption)
            .foregroundStyle(NK.Palette.danger)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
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
                .accessibilityIdentifier("forwardKind\(option.title)")
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(NK.Palette.selected))
    }
}

/// Where the traffic goes, drawn here rather than borrowed: three stops, the SSH tunnel as
/// a teal pipe, the other hop as a dashed line, arrows the way the traffic flows, and a
/// mark on whichever stop listens.
private struct ForwardIllustration: View {
    let diagram: ForwardWizard.Diagram
    private let icon: CGFloat = 44
    private let column: CGFloat = 86
    private let iconTop: CGFloat = 18
    private let height: CGFloat = 124

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let centers = [column / 2, width / 2, width - column / 2]
            let y = iconTop + icon / 2
            ZStack(alignment: .topLeading) {
                ForEach(Array(diagram.links.enumerated()), id: \.offset) { index, link in
                    let from = centers[index] + icon / 2 + 6
                    let to = centers[index + 1] - icon / 2 - 6
                    linkView(link, from: from, to: to, y: y)
                }
                ForEach(Array(diagram.nodes.enumerated()), id: \.offset) { index, node in
                    nodeView(node)
                        .frame(width: column, height: height, alignment: .top)
                        .position(x: centers[index], y: height / 2)
                }
            }
        }
        .frame(height: height)
        .padding(.vertical, NK.space.xs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(diagram.spoken)
        .accessibilityIdentifier("forwardIllustration")
    }

    @ViewBuilder
    private func linkView(_ link: ForwardWizard.Link, from: CGFloat, to: CGFloat, y: CGFloat) -> some View {
        let tip = diagram.flowsRight ? to : from
        let tail = diagram.flowsRight ? from : to
        if link.isTunnel {
            TunnelShape(from: from, to: to, y: y)
                .fill(NK.Palette.accentSoft)
            TunnelShape(from: from, to: to, y: y)
                .stroke(NK.Palette.accent, lineWidth: 1.5)
            ArrowLine(from: tail, to: tip, y: y)
                .stroke(NK.Palette.accent, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            ArrowHead(tipX: tip, y: y, pointsRight: diagram.flowsRight)
                .fill(NK.Palette.accent)
        } else {
            ArrowLine(from: tail, to: tip, y: y)
                .stroke(NK.Palette.secondaryText, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 4]))
            ArrowHead(tipX: tip, y: y, pointsRight: diagram.flowsRight)
                .fill(NK.Palette.secondaryText)
        }
        if !link.label.isEmpty {
            Text(verbatim: link.label)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(NK.Palette.accent)
                .fixedSize()
                .position(x: (from + to) / 2, y: y - 16)
        }
    }

    private func nodeView(_ node: ForwardWizard.Node) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol(node.role))
                .font(.system(size: 19))
                .foregroundStyle(NK.Palette.text)
                .frame(width: icon, height: icon)
                .background(
                    RoundedRectangle(cornerRadius: NK.radius.lg)
                        .fill(node.role == .mac ? NK.Palette.accentSoft : NK.Palette.selected))
                .overlay(alignment: .topTrailing) {
                    if node.listens {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(NK.Palette.onAccent)
                            .frame(width: 18, height: 18)
                            .background(Circle().fill(NK.Palette.accentFill))
                            .offset(x: 4, y: -7)
                    }
                }
                .padding(.top, iconTop)
            Text(verbatim: node.title)
                .font(NK.Fonts.caption.weight(.medium))
                .foregroundStyle(NK.Palette.text)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(verbatim: node.caption)
                .font(NK.Fonts.micro)
                .foregroundStyle(node.listens ? NK.Palette.accent : NK.Palette.secondaryText)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
        }
    }

    private func symbol(_ role: ForwardWizard.Node.Role) -> String {
        switch role {
        case .mac: "laptopcomputer"
        case .host: "server.rack"
        case .destination: "cylinder.split.1x2"
        case .anywhere: "globe"
        }
    }
}

private struct TunnelShape: Shape {
    let from: CGFloat
    let to: CGFloat
    let y: CGFloat

    func path(in rect: CGRect) -> Path {
        Path(roundedRect: CGRect(x: from, y: y - 6, width: max(0, to - from), height: 12), cornerRadius: 6)
    }
}

private struct ArrowLine: Shape {
    let from: CGFloat
    let to: CGFloat
    let y: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        // Stops short of the tip, where the head is drawn.
        let end = to > from ? to - 5 : to + 5
        path.move(to: CGPoint(x: from, y: y))
        path.addLine(to: CGPoint(x: end, y: y))
        return path
    }
}

private struct ArrowHead: Shape {
    let tipX: CGFloat
    let y: CGFloat
    let pointsRight: Bool

    func path(in rect: CGRect) -> Path {
        let back: CGFloat = pointsRight ? -7 : 7
        var path = Path()
        path.move(to: CGPoint(x: tipX, y: y))
        path.addLine(to: CGPoint(x: tipX + back, y: y - 4.5))
        path.addLine(to: CGPoint(x: tipX + back, y: y + 4.5))
        path.closeSubpath()
        return path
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
    @State private var importing: KnownHostsImportRequest?

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    Button {
                        Task { @MainActor in
                            do {
                                importing = try await KnownHostsFilePicker.choose(vault: app.vault)
                                error = nil
                            } catch {
                                self.error = error.displayMessage
                            }
                        }
                    } label: {
                        Label("Import", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(NKToolbarButtonStyle(prominent: true))
                    .help("Trust keys from a known_hosts file")
                    .accessibilityIdentifier("importKnownHosts")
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
                    FormError(message: error).padding(.top, NK.space.md)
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
        .sheet(item: $importing) { KnownHostsImportSheet(request: $0) }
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
