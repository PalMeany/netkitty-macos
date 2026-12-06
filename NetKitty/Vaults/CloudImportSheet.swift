import SwiftUI

/// Cloud Import…: connect AWS, DigitalOcean or Azure with your own credentials, list the
/// machines, and import them as hosts. Credentials go to the Keychain; nothing else sees them.
struct CloudImportSheet: View {
    /// Set by the render script; the app makes its own on appear.
    @State var model: CloudImportModel?
    @State var adding: Bool = false
    @State private var form = CloudAccountForm()
    @State private var removing: CloudAccount?
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            ImportSheetHeader(
                title: "Cloud Import",
                subtitle: "List the machines in your cloud accounts and add them as hosts.")
            Divider().overlay(NK.Palette.subtleBorder)
            if let model {
                HStack(spacing: 0) {
                    accountList(model)
                    Divider().overlay(NK.Palette.subtleBorder)
                    Group {
                        if adding || model.accounts.isEmpty {
                            addForm(model)
                        } else if let account = model.selected {
                            instanceList(model, account)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                Divider().overlay(NK.Palette.subtleBorder)
                footer(model)
            } else {
                Spacer()
            }
        }
        // Shorter than the main window at its default size, so the sheet never hangs below it.
        .frame(width: 860, height: 540)
        .background(NK.Palette.app)
        .onAppear {
            if model == nil {
                let made = CloudImportModel(
                    store: CloudAccountStore(
                        defaults: app.environment.defaults, secrets: app.environment.secretStore),
                    client: URLSessionHTTPClient.ephemeral())
                model = made
                if made.selected != nil { Task { await made.load(vault: app.vault) } }
            }
        }
        .alert(
            "Remove this account?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { account in
            Button("Remove", role: .destructive) { model?.remove(account.id) }
        } message: { _ in
            Text("Its credentials are deleted from the Keychain. Hosts you imported stay in the vault.")
        }
    }

    // MARK: Accounts

    private func accountList(_ model: CloudImportModel) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Accounts")
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.tertiaryText)
                .padding(.horizontal, NK.space.sm)
                .padding(.bottom, NK.space.xs)
            ForEach(model.accounts) { account in
                AccountRow(account: account, isSelected: !adding && model.selectedId == account.id) {
                    adding = false
                    model.selectedId = account.id
                    Task { await model.load(vault: app.vault) }
                }
                .contextMenu {
                    Button("Remove Account…", systemImage: "trash", role: .destructive) { removing = account }
                }
            }
            Button {
                form = CloudAccountForm()
                model.error = nil
                adding = true
            } label: {
                Label("Add Account", systemImage: "plus")
                    .font(NK.Fonts.body)
                    .foregroundStyle(NK.Palette.accent)
                    .padding(.horizontal, NK.space.sm)
                    .frame(height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, NK.space.xs)
            .accessibilityIdentifier("cloudAddAccount")
            Spacer()
        }
        .padding(NK.space.md)
        .frame(width: 230)
        .frame(maxHeight: .infinity)
        .background(NK.Palette.sidebar)
    }

    // MARK: Add an account

    private func addForm(_ model: CloudImportModel) -> some View {
        NKScrollView {
            VStack(alignment: .leading, spacing: NK.space.lg) {
                Text("Connect an account")
                    .font(NK.Fonts.bodyMedium)
                    .foregroundStyle(NK.Palette.text)
                HStack(spacing: NK.space.sm) {
                    ForEach(CloudProvider.allCases) { provider in
                        ProviderTile(provider: provider, isSelected: form.provider == provider) {
                            form.provider = provider
                        }
                    }
                }
                VStack(alignment: .leading, spacing: NK.space.md) {
                    field("Name", text: $form.name, prompt: form.provider.title)
                    switch form.provider {
                    case .aws:
                        field("Access key ID", text: $form.accessKeyId, prompt: "AKIA…")
                        secret("Secret access key", text: $form.secretAccessKey)
                        field("Regions", text: $form.regions, prompt: "us-east-1, eu-west-1")
                    case .digitalOcean:
                        secret("Personal access token", text: $form.token)
                    case .azure:
                        field("Tenant ID", text: $form.tenantId, prompt: "contoso.onmicrosoft.com or an ID")
                        field("Client ID", text: $form.clientId, prompt: "The app registration's ID")
                        secret("Client secret", text: $form.clientSecret)
                        field("Subscription ID", text: $form.subscriptionId, prompt: "00000000-0000-…")
                    }
                }
                Text(verbatim: form.provider.credentialHelp)
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                PasswordNotice(text: "Saved in the macOS Keychain on this Mac, and only sent to \(form.provider.title).")
                FormError(message: model.error)
                HStack(spacing: NK.space.sm) {
                    Button("Connect") {
                        if model.add(form) {
                            adding = false
                            form = CloudAccountForm()
                            Task { await model.load(vault: app.vault) }
                        }
                    }
                    .buttonStyle(NKPrimaryButtonStyle())
                    .disabled(form.problem != nil)
                    .accessibilityIdentifier("cloudConnect")
                    if !model.accounts.isEmpty {
                        Button("Cancel") {
                            adding = false
                            model.error = nil
                        }
                        .buttonStyle(NKToolbarButtonStyle(prominent: true))
                    }
                }
            }
            .padding(NK.space.xxl)
        }
    }

    private func field(_ title: String, text: Binding<String>, prompt: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title).font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
            TextField(title, text: text, prompt: Text(verbatim: prompt))
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .labelsHidden()
        }
    }

    private func secret(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title).font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
            SecureField(title, text: text)
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
        }
    }

    // MARK: Machines

    private func instanceList(_ model: CloudImportModel, _ account: CloudAccount) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: NK.space.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: account.name).font(NK.Fonts.bodyMedium).foregroundStyle(NK.Palette.text)
                    Text(verbatim: account.detail).font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
                        .lineLimit(1)
                }
                Spacer()
                Toggle(
                    "Private addresses",
                    isOn: Binding(
                        get: { account.usePrivateAddress },
                        set: { model.setUsePrivateAddress($0, vault: app.vault) })
                )
                .toggleStyle(.switch)
                .controlSize(.small)
                .help("Use each machine's private address, for a VPN or a bastion inside the network.")
                Button {
                    Task { await model.load(vault: app.vault) }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(NKChipButtonStyle())
                .disabled(model.isLoading)
                .help("List the machines again and update the addresses of hosts imported from them.")
                .accessibilityIdentifier("cloudRefresh")
            }
            .padding(.horizontal, NK.space.xl)
            .padding(.vertical, NK.space.md)
            if model.isLoading {
                ProgressView("Listing machines…")
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.instances.isEmpty {
                NKEmptyState(
                    symbol: "cloud", title: model.error == nil ? "No machines listed" : "Could not list machines",
                    message: model.error ?? "Refresh to list the machines in this account.")
            } else {
                InstanceHeaderRow()
                NKScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.instances) { instance in
                            InstanceRow(
                                instance: instance, preferPrivate: account.usePrivateAddress,
                                isImported: model.importedIds.contains(instance.id),
                                canChoose: model.canChoose(instance),
                                isChosen: model.chosen.contains(instance.id)
                            ) { chosen in
                                if chosen { model.chosen.insert(instance.id) } else { model.chosen.remove(instance.id) }
                            }
                            Divider().overlay(NK.Palette.subtleBorder).padding(.leading, NK.space.xl)
                        }
                    }
                }
                if model.error != nil {
                    FormError(message: model.error).padding(.horizontal, NK.space.xl).padding(.vertical, NK.space.sm)
                }
            }
        }
    }

    // MARK: Footer

    private func footer(_ model: CloudImportModel) -> some View {
        HStack(spacing: NK.space.sm) {
            if !adding, let status = model.status {
                Label {
                    Text(verbatim: status)
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(NK.Palette.success)
                }
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.secondaryText)
                .lineLimit(2)
            }
            Spacer()
            Button("Done") { dismiss() }
                .buttonStyle(NKToolbarButtonStyle(prominent: true))
                .keyboardShortcut(.cancelAction)
            if !adding, model.selected != nil {
                let count = model.chosenCount
                Button(count == 1 ? "Import 1 Host" : "Import \(count) Hosts") {
                    model.importChosen(into: app.vault)
                }
                .buttonStyle(NKPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(count == 0 || model.isLoading)
                .accessibilityIdentifier("cloudImport")
            }
        }
        .padding(.horizontal, NK.space.xl)
        .padding(.vertical, 14)
    }
}

// MARK: Parts

private extension CloudProvider {
    /// Our own marks, not the providers' logos.
    var symbol: String {
        switch self {
        case .aws: "shippingbox"
        case .digitalOcean: "drop"
        case .azure: "triangle"
        }
    }

    var badgeColor: Color {
        switch self {
        case .aws: Color(red: 0.80, green: 0.47, blue: 0.10)
        case .digitalOcean: Color(red: 0.10, green: 0.45, blue: 0.85)
        case .azure: Color(red: 0.05, green: 0.42, blue: 0.70)
        }
    }

    var credentialHelp: String {
        switch self {
        case .aws:
            "Make an access key for an IAM user that may run ec2:DescribeInstances and "
                + "ec2:DescribeImages, and nothing more. NetKitty lists each region you name."
        case .digitalOcean:
            "In the DigitalOcean control panel, open API, Tokens and make a token with read "
                + "access to droplets."
        case .azure:
            "Register an app in Microsoft Entra ID, add a client secret, and give it the Reader "
                + "role on the subscription."
        }
    }
}

private struct ProviderTile: View {
    let provider: CloudProvider
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: NK.space.sm) {
                SymbolBadge(symbol: provider.symbol, color: provider.badgeColor, size: 28)
                Text(verbatim: provider.title)
                    .font(NK.Fonts.bodyMedium)
                    .foregroundStyle(NK.Palette.text)
                Spacer(minLength: 0)
            }
            .padding(NK.space.sm)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: NK.radius.lg)
                    .fill(isSelected ? NK.Palette.accentSoft : NK.Palette.surface))
            .overlay(
                RoundedRectangle(cornerRadius: NK.radius.lg)
                    .strokeBorder(isSelected ? NK.Palette.accent : NK.Palette.subtleBorder, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: NK.radius.lg))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(provider.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct AccountRow: View {
    let account: CloudAccount
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: NK.space.sm) {
                SymbolBadge(symbol: account.provider.symbol, color: account.provider.badgeColor, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: account.name)
                        .font(NK.Fonts.body)
                        .foregroundStyle(NK.Palette.text)
                        .lineLimit(1)
                    Text(verbatim: account.detail)
                        .font(NK.Fonts.micro)
                        .foregroundStyle(NK.Palette.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, NK.space.sm)
            .frame(height: 44)
            .background(
                RoundedRectangle(cornerRadius: NK.radius.md)
                    .fill(isSelected ? NK.Palette.selected : (hovering ? NK.Palette.hover : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private enum InstanceColumns {
    static let check: CGFloat = 22
    static let region: CGFloat = 100
    static let address: CGFloat = 130
    static let user: CGFloat = 80
    static let state: CGFloat = 76
}

private struct InstanceHeaderRow: View {
    var body: some View {
        HStack(spacing: NK.space.md) {
            Color.clear.frame(width: InstanceColumns.check, height: 1)
            Text("Machine").frame(maxWidth: .infinity, alignment: .leading)
            Text("Region").frame(width: InstanceColumns.region, alignment: .leading)
            Text("Address").frame(width: InstanceColumns.address, alignment: .leading)
            Text("User").frame(width: InstanceColumns.user, alignment: .leading)
            Text("State").frame(width: InstanceColumns.state, alignment: .leading)
        }
        .font(NK.Fonts.caption)
        .foregroundStyle(NK.Palette.tertiaryText)
        .padding(.horizontal, NK.space.xl)
        .padding(.vertical, 6)
        .background(NK.Palette.sidebar)
    }
}

private struct InstanceRow: View {
    let instance: CloudInstance
    let preferPrivate: Bool
    let isImported: Bool
    let canChoose: Bool
    let isChosen: Bool
    let onToggle: (Bool) -> Void

    private var note: String? {
        if isImported { return "Imported" }
        if instance.address(preferPrivate: preferPrivate) == nil { return "No address" }
        if instance.isWindows { return "Windows. Connect over SSH only if it runs OpenSSH." }
        return instance.image
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: NK.space.md) {
            Toggle("", isOn: Binding(get: { isImported || (isChosen && canChoose) }, set: { onToggle($0) }))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(!canChoose)
                .frame(width: InstanceColumns.check)
                .accessibilityLabel("Import \(instance.label)")
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: instance.label)
                    .font(NK.Fonts.body)
                    .foregroundStyle(NK.Palette.text)
                    .lineLimit(1)
                if let note {
                    Text(verbatim: note)
                        .font(NK.Fonts.caption)
                        .foregroundStyle(isImported ? NK.Palette.accent : NK.Palette.secondaryText)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: instance.region)
                .frame(width: InstanceColumns.region, alignment: .leading)
                .lineLimit(1)
            Text(verbatim: instance.address(preferPrivate: preferPrivate) ?? "—")
                .font(NK.Fonts.table.monospaced())
                .frame(width: InstanceColumns.address, alignment: .leading)
                .lineLimit(1)
            Text(verbatim: instance.username ?? "—")
                .frame(width: InstanceColumns.user, alignment: .leading)
                .lineLimit(1)
            HStack(spacing: 5) {
                if !instance.state.isEmpty {
                    Circle()
                        .fill(["running", "active"].contains(instance.state) ? NK.Palette.success : NK.Palette.tertiaryText)
                        .frame(width: 7, height: 7)
                }
                Text(verbatim: instance.state.isEmpty ? "—" : instance.state)
            }
            .frame(width: InstanceColumns.state, alignment: .leading)
        }
        .font(NK.Fonts.body)
        .foregroundStyle(NK.Palette.secondaryText)
        .padding(.horizontal, NK.space.xl)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture { if canChoose { onToggle(!isChosen) } }
    }
}
