import SwiftUI

// The settings under Host Details' Show more that are more than one field: agent
// forwarding, jump hosts (Termius's Host Chaining), the proxy, environment variables and the
// charset. Each sits in a row that opens in place, as Termius lists them.

/// A row that names a setting and its current value, and opens its editor below it.
struct HostOptionRow<Editor: View>: View {
    let symbol: String
    let title: String
    let summary: String?
    var identifier: String
    @Binding var expanded: Bool
    @ViewBuilder var editor: Editor

    var body: some View {
        VStack(alignment: .leading, spacing: NK.space.sm) {
            Button {
                withAnimation(.easeOut(duration: NK.T.Motion.panel)) { expanded.toggle() }
            } label: {
                HStack(spacing: NK.space.sm) {
                    Image(systemName: symbol)
                        .font(.system(size: 12))
                        .foregroundStyle(NK.Palette.tertiaryText)
                        .frame(width: 16)
                    Text(verbatim: title)
                        .font(NK.Fonts.body)
                        .foregroundStyle(NK.Palette.text)
                    Spacer(minLength: NK.space.sm)
                    if let summary {
                        Text(verbatim: summary)
                            .font(NK.Fonts.caption)
                            .foregroundStyle(NK.Palette.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(NK.Palette.tertiaryText)
                }
                .padding(.horizontal, NK.space.sm)
                .frame(height: NK.size.field)
                .background(RoundedRectangle(cornerRadius: NK.radius.md).strokeBorder(NK.Palette.border))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(summary ?? "")
            .accessibilityIdentifier(identifier)
            if expanded {
                VStack(alignment: .leading, spacing: NK.space.sm) { editor }
                    .padding(.leading, NK.space.sm)
            }
        }
    }
}

/// A setting that is on or off, in a row like the others.
struct HostToggleRow: View {
    let symbol: String
    let title: String
    var detail: String?
    @Binding var isOn: Bool
    var identifier: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: NK.space.sm) {
                Image(systemName: symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(NK.Palette.tertiaryText)
                    .frame(width: 16)
                Text(verbatim: title).font(NK.Fonts.body).foregroundStyle(NK.Palette.text)
                Spacer()
                Toggle(title, isOn: $isOn)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                    .tint(NK.Palette.accentFill)
                    .accessibilityIdentifier(identifier)
            }
            .padding(.horizontal, NK.space.sm)
            .frame(height: NK.size.field)
            .background(RoundedRectangle(cornerRadius: NK.radius.md).strokeBorder(NK.Palette.border))
            if let detail {
                Text(verbatim: detail)
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 2)
            }
        }
    }
}

// MARK: Jump hosts

/// The saved hosts to go through first, in order, with the whole route drawn above them.
struct HostChainEditor: View {
    let hostId: String?
    let hostLabel: String
    @Binding var jumpIds: [String]
    /// The host's own proxy, which the route starts with.
    let proxy: HostProxyRecord?
    @Environment(AppModel.self) private var app
    @State private var expanded: Bool

    init(hostId: String?, hostLabel: String, jumpIds: Binding<[String]>, proxy: HostProxyRecord?) {
        self.hostId = hostId
        self.hostLabel = hostLabel
        _jumpIds = jumpIds
        self.proxy = proxy
        _expanded = State(initialValue: !jumpIds.wrappedValue.isEmpty)
    }

    private var route: HostRoute {
        app.vault.route(jumpIds: jumpIds, destinationId: hostId, proxy: proxy)
    }

    private var summary: String {
        switch jumpIds.count {
        case 0: "None"
        case 1: "1 host"
        default: "\(jumpIds.count) hosts"
        }
    }

    var body: some View {
        HostOptionRow(
            symbol: "point.3.connected.trianglepath.dotted", title: "Jump hosts", summary: summary,
            identifier: "hostJumpHosts", expanded: $expanded
        ) {
            Text("Connect through these saved hosts first, in this order. Each signs in with its own credentials.")
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if !jumpIds.isEmpty {
                RouteChips(route: route, destination: hostLabel.isEmpty ? "This host" : hostLabel)
                ForEach(Array(jumpIds.enumerated()), id: \.offset) { index, id in
                    row(index: index, id: id)
                }
            }
            if let problem = route.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            addMenu
        }
    }

    private func row(index: Int, id: String) -> some View {
        let host = app.vault.host(id)
        return HStack(spacing: NK.space.sm) {
            Text(verbatim: "\(index + 1)")
                .font(NK.Fonts.micro.monospacedDigit())
                .foregroundStyle(NK.Palette.secondaryText)
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: host?.label ?? "Removed host")
                    .font(NK.Fonts.body)
                    .foregroundStyle(host == nil ? NK.Palette.danger : NK.Palette.text)
                    .lineLimit(1)
                if let host {
                    Text(verbatim: host.port == 22 ? host.address : "\(host.address):\(host.port)")
                        .font(NK.Fonts.micro)
                        .foregroundStyle(NK.Palette.secondaryText)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Button { jumpIds.move(at: index, by: -1) } label: { Image(systemName: "chevron.up") }
                .buttonStyle(NKIconButtonStyle())
                .disabled(index == 0)
                .help("Earlier")
                .accessibilityLabel("Move up")
            Button { jumpIds.move(at: index, by: 1) } label: { Image(systemName: "chevron.down") }
                .buttonStyle(NKIconButtonStyle())
                .disabled(index == jumpIds.count - 1)
                .help("Later")
                .accessibilityLabel("Move down")
            Button { jumpIds.remove(at: index) } label: { Image(systemName: "minus.circle") }
                .buttonStyle(NKIconButtonStyle(tint: NK.Palette.danger))
                .help("Remove from the route")
                .accessibilityLabel("Remove")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("jumpHost\(index)")
    }

    @ViewBuilder
    private var addMenu: some View {
        let candidates = HostRoute.candidates(for: hostId, chosen: jumpIds, among: app.vault.hosts)
        if candidates.isEmpty {
            Text(jumpIds.isEmpty ? "Save another host to go through it." : "Every other saved host is on the route.")
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.tertiaryText)
        } else {
            Menu {
                ForEach(candidates, id: \.itemId) { host in
                    Button("\(host.label) — \(host.address)") { jumpIds.append(host.itemId) }
                }
            } label: {
                Label("Add jump host", systemImage: "plus")
                    .font(NK.Fonts.body)
                    .foregroundStyle(NK.Palette.accent)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityIdentifier("addJumpHost")
        }
    }
}

/// The way a connection goes, as chips: this Mac, the proxy, each jump host, the host.
/// `failedAt` marks where an attempt failed.
struct RouteChips: View {
    let route: HostRoute
    let destination: String
    var failedAt: HostRoute.Point? = nil

    var body: some View {
        FlowLayout(spacing: 4) {
            chip("This Mac", symbol: "laptopcomputer", point: nil)
            if let proxy = route.proxy {
                arrow
                chip("\(proxy.kind.uppercased()) \(proxy.host)", symbol: "arrow.left.arrow.right", point: .proxy)
            }
            ForEach(Array(route.hops.enumerated()), id: \.offset) { index, hop in
                arrow
                chip(hop.label, symbol: "server.rack", point: .jump(index))
            }
            arrow
            chip(destination, symbol: "terminal", point: .destination, isDestination: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityIdentifier("routeChips")
    }

    private var accessibilityText: String {
        var parts = ["This Mac"]
        if let proxy = route.proxy { parts.append("proxy \(proxy.host)") }
        parts += route.hops.map(\.label)
        parts.append(destination)
        return "Route: " + parts.joined(separator: ", then ")
    }

    private var arrow: some View {
        Image(systemName: "arrow.right")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(NK.Palette.tertiaryText)
            .frame(height: 22)
    }

    private func chip(_ text: String, symbol: String, point: HostRoute.Point?, isDestination: Bool = false) -> some View {
        let failed = point != nil && point == failedAt
        let tint = failed ? NK.Palette.danger : (isDestination ? NK.Palette.accent : NK.Palette.text)
        return HStack(spacing: 4) {
            Image(systemName: failed ? "xmark.circle.fill" : symbol).font(.system(size: 9, weight: .semibold))
            Text(verbatim: text).font(NK.Fonts.caption).lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .frame(height: 22)
        .background(
            Capsule().fill(failed ? NK.Palette.danger.opacity(0.14) : (isDestination ? NK.Palette.accentSoft : NK.Palette.hover)))
        .frame(maxWidth: 200, alignment: .leading)
    }
}

// MARK: Proxy

struct ProxyEditor: View {
    @Binding var form: ProxyForm
    @State private var expanded: Bool

    init(form: Binding<ProxyForm>) {
        _form = form
        _expanded = State(initialValue: form.wrappedValue.kind != .none)
    }

    private var summary: String {
        switch form.kind {
        case .none: return "None"
        case .other(let kind): return kind
        case .socks5, .http:
            let host = form.host.trimmingCharacters(in: .whitespaces)
            return host.isEmpty ? form.kind.title : "\(form.kind.title) \(host)"
        }
    }

    private var kinds: [(ProxyForm.Kind, String)] {
        var list: [ProxyForm.Kind] = [.socks5, .http]
        if case .other = form.kind { list.append(form.kind) }
        return list.map { ($0, $0.title) }
    }

    var body: some View {
        HostOptionRow(
            symbol: "arrow.left.arrow.right", title: "Proxy", summary: summary, identifier: "hostProxy",
            expanded: $expanded
        ) {
            NKPickerField(
                symbol: "network", prompt: "Proxy type",
                selection: Binding(
                    get: { form.kind == .none ? nil : form.kind },
                    set: { form.choose($0 ?? .none) }),
                options: kinds, noneTitle: "No proxy", label: "Type", noneIsChoice: true)
            switch form.kind {
            case .socks5, .http:
                HStack(spacing: NK.space.sm) {
                    FilledLabel(title: "Proxy host", filled: !form.host.isEmpty) {
                        NKField(symbol: "server.rack", prompt: "Proxy host", text: $form.host, identifier: "proxyHost")
                    }
                    FilledLabel(title: "Port", filled: !form.port.isEmpty) {
                        NKField(prompt: "Port", text: $form.port, identifier: "proxyPort")
                    }
                    .frame(width: 70)
                }
                FilledLabel(title: "Username", filled: !form.username.isEmpty) {
                    NKField(symbol: "person", prompt: "Username (optional)", text: $form.username, identifier: "proxyUsername")
                }
                NKField(symbol: "key", prompt: "Password (optional)", text: $form.password, secure: true, identifier: "proxyPassword")
                if let problem = form.problem {
                    Text(verbatim: problem)
                        .font(NK.Fonts.caption)
                        .foregroundStyle(NK.Palette.warning)
                }
                Text("With jump hosts, the proxy carries the connection to the first one.")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            case .other:
                Text("A newer NetKitty set this proxy. It is kept as it is.")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
            case .none:
                EmptyView()
            }
        }
    }
}

// MARK: Environment

struct EnvVarsEditor: View {
    @Binding var rows: [EnvVarRow]
    @State private var expanded: Bool

    init(rows: Binding<[EnvVarRow]>) {
        _rows = rows
        _expanded = State(initialValue: !rows.wrappedValue.isEmpty)
    }

    private var summary: String {
        let count = EnvVarRow.records(rows).count
        return switch count {
        case 0: "None"
        case 1: "1 variable"
        default: "\(count) variables"
        }
    }

    var body: some View {
        HostOptionRow(
            symbol: "dollarsign.square", title: "Environment", summary: summary, identifier: "hostEnvironment",
            expanded: $expanded
        ) {
            Text("Set before the shell starts. A server may refuse some; the connection log says which.")
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            ForEach($rows) { $row in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        NKField(prompt: "NAME", text: $row.name, identifier: "envName")
                            .overlay(
                                RoundedRectangle(cornerRadius: NK.radius.md)
                                    .strokeBorder(row.problem == nil ? .clear : NK.Palette.danger))
                        Text("=").font(NK.Fonts.body).foregroundStyle(NK.Palette.tertiaryText)
                        NKField(prompt: "value", text: $row.value, identifier: "envValue")
                        Button {
                            rows.removeAll { $0.id == row.id }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(NKIconButtonStyle(tint: NK.Palette.danger))
                        .help("Remove")
                        .accessibilityLabel("Remove variable")
                    }
                    if let problem = row.problem {
                        Text(verbatim: problem)
                            .font(NK.Fonts.caption)
                            .foregroundStyle(NK.Palette.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Button {
                rows.append(EnvVarRow())
            } label: {
                Label("Add variable", systemImage: "plus")
                    .font(NK.Fonts.body)
                    .foregroundStyle(NK.Palette.accent)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("addEnvVar")
        }
    }
}

// MARK: Charset and Backspace

struct CharsetPicker: View {
    @Binding var charset: String?

    private var options: [(String, String)] {
        var list = TerminalCharset.options.dropFirst().map { ($0.id, $0.title) }
        // A name another app wrote stays a choice, so that looking does not change it.
        if let charset, TerminalCharset.option(named: charset) == nil {
            list.insert((charset, TerminalCharset.title(for: charset)), at: 0)
        }
        return list
    }

    var body: some View {
        NKPickerField(
            symbol: "character.textbox", prompt: "Charset",
            selection: Binding(
                get: { charset.flatMap { TerminalCharset.option(named: $0)?.id ?? $0 }.flatMap { $0 == TerminalCharset.utf8 ? nil : $0 } },
                set: { charset = $0.flatMap(TerminalCharset.stored) }),
            options: options, noneTitle: "UTF-8", label: "Charset", noneIsChoice: true)
            .help("How the terminal reads and writes text on this host")
    }
}

struct BackspacePicker: View {
    @Binding var stored: String?

    private var mode: BackspaceMode { BackspaceMode(stored: stored) }

    private var options: [(BackspaceMode, String)] {
        var list: [BackspaceMode] = [.controlH]
        if case .other = mode { list.append(mode) }
        return list.map { ($0, $0.title) }
    }

    var body: some View {
        NKPickerField(
            symbol: "delete.left", prompt: "Backspace",
            selection: Binding(
                get: { mode == .del ? nil : mode },
                set: { stored = ($0 ?? .del).stored }),
            options: options, noneTitle: BackspaceMode.del.title, label: "Backspace sends", noneIsChoice: true)
            .help("What the Backspace key sends. Some older systems want Ctrl-H.")
    }
}
