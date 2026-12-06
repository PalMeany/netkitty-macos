import SwiftUI

/// What the Serial sheet is open for: a new connection, or a saved one to edit.
struct SerialSheetRequest: Identifiable {
    var existing: SerialHostRecord?
    var groupId: String?

    var id: String { existing?.id ?? "new" }
}

/// Serial, as Termius has it beside Terminal: pick a port and its settings, then connect
/// at once or save it as a card in Hosts. Listing ports opens none of them; a port opens
/// only on Connect.
struct SerialSheet: View {
    let request: SerialSheetRequest
    var lister: () throws -> [SerialPortRecord] = { try listSerialPorts() }
    @Environment(AppModel.self) private var app
    @Environment(SessionManager.self) private var sessions
    @Environment(\.dismiss) private var dismiss
    @State private var form: SerialForm
    @State private var ports: SerialPortList?
    @State private var error: String?

    init(request: SerialSheetRequest, lister: @escaping () throws -> [SerialPortRecord] = { try listSerialPorts() }) {
        self.request = request
        self.lister = lister
        _form = State(initialValue: request.existing.map(SerialForm.init) ?? SerialForm())
    }

    private var baudChoices: [UInt32] {
        SerialForm.baudChoices(common: commonBaudRates(), current: form.baudRate)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(request.existing == nil ? "Serial" : "Edit Serial Connection")
                    .font(NK.Fonts.title)
                    .foregroundStyle(NK.Palette.text)
                Text("Connect to a device on a serial port, such as a router’s console.")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
            }
            .padding(NK.space.lg)
            Divider().overlay(NK.Palette.subtleBorder)
            NKScrollView {
                VStack(spacing: NK.space.md) {
                    portSection
                    settingsSection
                    InspectorSection(title: "Label") {
                        NKField(symbol: "tag", prompt: form.resolvedLabel.isEmpty ? "Label" : form.resolvedLabel,
                                text: $form.label, identifier: "serialLabel")
                        Text("Used when you save it to Hosts.")
                            .font(NK.Fonts.caption)
                            .foregroundStyle(NK.Palette.tertiaryText)
                    }
                    FormError(message: error)
                }
                .padding(NK.space.lg)
            }
            Divider().overlay(NK.Palette.subtleBorder)
            HStack(spacing: NK.space.sm) {
                Button("Cancel") { dismiss() }
                    .buttonStyle(NKToolbarButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(request.existing == nil ? "Save to Hosts" : "Save", action: save)
                    .buttonStyle(NKToolbarButtonStyle(prominent: true))
                    .disabled(!form.isValid)
                    .accessibilityIdentifier("serialSave")
                Button("Connect", action: connect)
                    .buttonStyle(NKPrimaryButtonStyle())
                    .fixedSize()
                    .disabled(!form.isValid)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("serialConnect")
            }
            .padding(NK.space.lg)
        }
        .frame(width: 480, height: 640)
        .background(NK.Palette.app)
        .onAppear {
            if ports == nil {
                let list = SerialPortList(lister: lister)
                list.refresh()
                ports = list
                // One device plugged in: take it, as there is nothing else to pick.
                if form.path.isEmpty, list.ports.count == 1 { form.path = list.ports[0].path }
            }
        }
    }

    // MARK: Sections

    private var portSection: some View {
        InspectorSection {
            HStack {
                Text("Port").font(NK.Fonts.bodyMedium).foregroundStyle(NK.Palette.text)
                Spacer()
                Button {
                    ports?.refresh()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.plain)
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.accent)
                .accessibilityIdentifier("serialRefresh")
            }
            if let ports {
                if let message = ports.error {
                    NKNotice(text: message, color: NK.Palette.danger)
                } else if ports.ports.isEmpty {
                    Text("No serial ports found. Plug the device in, then Refresh.")
                        .font(NK.Fonts.caption)
                        .foregroundStyle(NK.Palette.secondaryText)
                        .accessibilityIdentifier("serialNoPorts")
                }
                ForEach(ports.ports, id: \.path) { port in
                    PortRowButton(port: port, selected: form.path == port.path) { form.path = port.path }
                }
            }
            FilledLabel(title: "Device path", filled: !form.path.isEmpty) {
                NKField(symbol: "cable.connector", prompt: "Device path, such as /dev/cu.usbserial-1410",
                        text: $form.path, identifier: "serialPath")
            }
        }
    }

    private var settingsSection: some View {
        InspectorSection(title: "Settings") {
            HStack {
                Text("Baud rate").font(NK.Fonts.body).foregroundStyle(NK.Palette.text)
                Spacer()
                NKInlineMenu(selection: $form.baudRate, options: baudChoices.map { ($0, String($0)) })
                    .accessibilityIdentifier("serialBaud")
            }
            labeled("Data bits") {
                NKSegments(selection: $form.dataBits, options: SerialForm.dataBitsChoices.map { ($0, String($0)) })
            }
            labeled("Parity") {
                NKSegments(selection: $form.parity, options: choices(SerialForm.parityChoices, current: form.parity))
            }
            labeled("Stop bits") {
                NKSegments(selection: $form.stopBits, options: SerialForm.stopBitsChoices.map { ($0, String($0)) })
            }
            labeled("Flow control") {
                NKSegments(selection: $form.flowControl, options: choices(SerialForm.flowChoices, current: form.flowControl))
            }
            HostToggleRow(
                symbol: "character.cursor.ibeam", title: "Local echo",
                detail: form.localEcho ? "Shows what you type, for devices that don’t echo it back." : nil,
                isOn: $form.localEcho, identifier: "serialLocalEcho")
        }
    }

    private func labeled<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title).font(NK.Fonts.micro).foregroundStyle(NK.Palette.secondaryText)
            content()
        }
    }

    /// The known choices, and a value a newer version wrote, so it stays selectable.
    private func choices(_ known: [(String, String)], current: String) -> [(String, String)] {
        known.contains { $0.0 == current } ? known : known + [(current, current)]
    }

    // MARK: Actions

    @discardableResult
    private func saveRecord() -> String? {
        var record = form.record(updating: request.existing.flatMap { app.vault.serialHost($0.id) } ?? request.existing)
        if request.existing == nil { record.groupId = request.groupId }
        do {
            let id = try app.vault.save(record)
            error = nil
            return id
        } catch {
            self.error = error.displayMessage
            return nil
        }
    }

    private func save() {
        if saveRecord() != nil { dismiss() }
    }

    /// A saved connection connects as saved, with this sheet's changes; a new one opens
    /// without being saved.
    private func connect() {
        if request.existing != nil {
            guard let id = saveRecord() else { return }
            sessions.openTerminal(hostId: id)
        } else {
            sessions.openTerminal(hostId: app.pool.registerSerial(form.settings, label: form.resolvedLabel))
        }
        dismiss()
    }
}

/// One port in the list: its name, then its path and maker.
private struct PortRowButton: View {
    let port: SerialPortRecord
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: NK.space.sm) {
                SymbolBadge(symbol: "cable.connector", size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: port.title).font(NK.Fonts.body).foregroundStyle(NK.Palette.text)
                    Text(verbatim: port.detail).font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(NK.Palette.accent)
                }
            }
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: NK.radius.md)
                    .fill(selected ? NK.Palette.accentSoft : .clear))
            .overlay(
                RoundedRectangle(cornerRadius: NK.radius.md)
                    .strokeBorder(selected ? NK.Palette.accent : NK.Palette.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("serialPort")
    }
}
