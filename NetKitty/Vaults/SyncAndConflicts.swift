import SwiftUI

/// The server replayed or altered data. This must be impossible to miss.
struct IntegrityBanner: View {
    let warning: SyncCenter.IntegrityWarning
    let onDismiss: () -> Void

    private var detail: String {
        var parts: [String] = []
        if warning.replays > 0 {
            parts.append("offered older versions of \(warning.replays) items")
        }
        if warning.tampered > 0 {
            parts.append("sent \(warning.tampered) items that failed their integrity check")
        }
        if warning.unreadableRows > 0 {
            parts.append("sent \(warning.unreadableRows) rows too damaged to read")
        }
        if warning.vaultsRefused > 0 {
            parts.append("listed \(warning.vaultsRefused) vaults that could not be read")
        }
        return "The sync server " + ListFormatter.localizedString(byJoining: parts)
            + ". NetKitty refused them, so your vault is intact, but the server may be "
            + "compromised."
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.shield.fill")
                .font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text("Your sync server may be tampering with data")
                    .font(.headline)
                Text(verbatim: detail)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Dismiss", action: onDismiss)
                .buttonStyle(.bordered)
                .tint(.white)
        }
        .padding(12)
        .foregroundStyle(.white)
        .background(.red)
        .accessibilityIdentifier("integrityWarning")
    }
}

/// Sync state at the foot of the sidebar.
struct SyncFooter: View {
    @Environment(AppModel.self) private var app
    @State private var confirmDetach = false
    @State private var detachError: String?

    private var line: (text: String, symbol: String) {
        guard app.status?.signedIn == true else {
            return ("Local vault", "internaldrive")
        }
        if app.sync.isSyncing { return ("Syncing…", "arrow.triangle.2.circlepath") }
        if app.sync.isPostponed { return ("Server busy, trying again shortly", "clock") }
        if app.sync.lastError != nil { return ("Sync failed", "exclamationmark.icloud") }
        switch app.sync.liveState {
        case .connected: return ("Up to date", "checkmark.icloud")
        case .polling: return ("Syncing periodically", "icloud")
        case nil: return ("Not syncing", "icloud.slash")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Rectangle().fill(NK.Palette.subtleBorder).frame(height: 1).padding(.bottom, 4)
            HStack(spacing: 6) {
                Image(systemName: line.symbol)
                Text(verbatim: line.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer()
                if app.status?.signedIn == true, let pending = app.status?.pendingItems, pending > 0 {
                    Text("\(pending) waiting")
                        .foregroundStyle(NK.Palette.tertiaryText)
                }
                if app.status?.signedIn == true {
                    Button {
                        Task { await app.syncNow() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help("Sync Now")
                    .disabled(app.sync.isSyncing)
                }
            }
            if let error = app.sync.lastError {
                Text(verbatim: error).lineLimit(3)
                    .help(error)
            }
            if app.sync.sessionEnded {
                HStack {
                    Button("Sign In…") { app.present(.signIn) }
                    Button("Keep Vault…") { confirmDetach = true }
                        .help("For an account that no longer exists, or that you can’t sign in to.")
                }
                .accessibilityIdentifier("sessionEnded")
            }
            FormError(message: detachError)
            ForEach(app.sync.problems, id: \.self) { problem in
                Text(verbatim: problem).lineLimit(3)
            }
            if let count = app.status?.itemsNeedingUpdate, count > 0 {
                Text("\(count) items need a newer NetKitty.")
            }
            if app.keychainMode == .loginKeychain {
                Text("Development build: secrets are in the login keychain, without Touch ID.")
                    .foregroundStyle(NK.Palette.warning)
            }
        }
        .font(NK.Fonts.caption)
        .foregroundStyle(NK.Palette.secondaryText)
        .padding(.horizontal, NK.space.xs)
        .padding(.bottom, NK.space.md)
        .confirmationDialog(
            "Keep the vault and leave this account?", isPresented: $confirmDetach,
            titleVisibility: .visible
        ) {
            Button("Keep Vault and Leave Account") {
                Task {
                    do {
                        try await app.detachFromServer()
                        detachError = nil
                    } catch {
                        detachError = error.displayMessage
                    }
                }
            }
        } message: {
            Text(verbatim: LeaveAccount.explanation)
        }
    }
}

/// What leaving an account does, in the words every place that offers it uses.
enum LeaveAccount {
    static let explanation =
        "Everything stays on this Mac, and it stops syncing. You can register it under a new "
        + "address. Signing in to an existing account stays refused while this vault is here, "
        + "because vaults can’t merge."
}

struct ConflictsView: View {
    @Environment(AppModel.self) private var app
    @State private var error: String?

    private func title(_ entry: ConflictEntry) -> String {
        let vault = app.vault
        if let host = vault.host(entry.itemId) { return host.label }
        if let identity = vault.identity(entry.itemId) { return identity.label }
        if let key = vault.sshKey(entry.itemId) { return key.label }
        if let group = vault.group(entry.itemId) { return group.name }
        return entry.kind
    }

    /// Cards on the app's ground, as the other sections: what was kept, what happened,
    /// and the two answers.
    var body: some View {
        Group {
            if app.vault.conflicts.isEmpty {
                NKEmptyState(
                    symbol: "checkmark.circle", title: "No conflicts",
                    message: "When two devices change the same item, the version not kept shows up here.")
            } else {
                NKScrollView {
                    VStack(alignment: .leading, spacing: NK.space.md) {
                        GridSectionTitle(title: "Conflicts")
                        ForEach(app.vault.conflicts, id: \.conflictId) { entry in
                            card(entry)
                        }
                        FormError(message: error)
                    }
                    .padding(NK.space.xl)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NK.Palette.app)
    }

    private func card(_ entry: ConflictEntry) -> some View {
        HStack(alignment: .top, spacing: NK.space.md) {
            SymbolBadge(symbol: "exclamationmark.arrow.triangle.2.circlepath", color: NK.Palette.group)
            VStack(alignment: .leading, spacing: NK.space.xs) {
                Text(verbatim: title(entry)).font(NK.Fonts.bodyMedium).foregroundStyle(NK.Palette.text)
                Text(verbatim:
                    "\(entry.kind), kept "
                    + Date(timeIntervalSince1970: Double(entry.recordedAtMs) / 1000)
                    .formatted(date: .abbreviated, time: .shortened)
                )
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.secondaryText)
                Text(verbatim: entry.direction.summary)
                    .font(NK.Fonts.body)
                    .foregroundStyle(NK.Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: NK.space.sm) {
                    Spacer()
                    Button(entry.direction.restoreTitle) {
                        run { try app.vault.restoreConflict(entry.conflictId) }
                    }
                    .buttonStyle(NKToolbarButtonStyle(prominent: true))
                    .help(entry.direction.restoreHelp)
                    Button(entry.direction.keepTitle) {
                        run { try app.vault.dismissConflict(entry.conflictId) }
                    }
                    .buttonStyle(NKPrimaryButtonStyle())
                    .help(entry.direction.keepHelp)
                }
                .padding(.top, NK.space.xs)
            }
        }
        .padding(NK.space.md)
        .background(RoundedRectangle(cornerRadius: NK.radius.lg).fill(NK.Palette.surface))
    }

    private func run(_ action: () throws -> Void) {
        do {
            try action()
            error = nil
        } catch {
            self.error = error.displayMessage
        }
    }
}
