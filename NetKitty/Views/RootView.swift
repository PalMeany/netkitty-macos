import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        Group {
            switch app.phase {
            case .launching:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .unavailable(let reason):
                ContentUnavailableView {
                    Label("NetKitty can’t start", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(verbatim: reason)
                }
            case .welcome:
                WelcomeView().plainTitleBar()
            case .locked:
                UnlockView().plainTitleBar()
            case .unlocked:
                if app.awaitingFirstVault {
                    FirstVaultView().plainTitleBar()
                } else {
                    MainShell()
                }
            }
        }
        .frame(minWidth: 720, minHeight: 460)
        // A security key waiting for a touch or its PIN, over everything.
        .overlay { SecurityKeyOverlay() }
        .sheet(
            item: Binding(
                // Hidden while locked, and back after unlocking, with its pending object.
                get: { app.phase == .locked ? nil : app.credentialFlow },
                set: { if $0 == nil, app.phase != .locked { app.credentialFlow = nil } }
            )
        ) { flow in
            switch flow {
            case .signIn: SignInSheet()
            case .confirmChange(let needsSecretKey):
                SignInSheet(confirmingChange: true, startsWithSecretKey: needsSecretKey)
            case .register(let flow): RegisterSteps(flow: flow)
            case .recover(let flow): RecoverSteps(flow: flow)
            case .changePassword(let flow): ChangePasswordSteps(flow: flow)
            }
        }
    }
}

/// Signed in on a new device, before the first sync has brought the vault or made one. Live
/// sync keeps trying, and this goes away by itself when one works.
struct FirstVaultView: View {
    @Environment(AppModel.self) private var app

    private var needsSignIn: Bool { app.sync.sessionEnded || app.status?.signedIn == false }

    var body: some View {
        ContentUnavailableView {
            Label("Setting up your vault", systemImage: "icloud.and.arrow.down")
        } description: {
            if let error = app.sync.lastError {
                Text(verbatim: error)
            } else if needsSignIn {
                Text("Sign in to bring your vault to this Mac.")
            } else if app.sync.isPostponed {
                Text("The server is busy. NetKitty will try again shortly.")
            } else {
                Text("Your vault arrives with the first sync.")
            }
        } actions: {
            if app.sync.isSyncing {
                ProgressView().controlSize(.small)
            } else if needsSignIn {
                Button("Sign In…") { app.present(.signIn) }
            } else {
                Button("Try Again") { Task { await app.syncNow() } }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A list of problems or a single error line at the bottom of a form. A rate limit comes
/// through here too, and it means "not yet", so it doesn't get the look of a failure.
struct FormError: View {
    let message: String?

    var body: some View {
        if let message {
            let waiting = RateLimit.isMessage(message)
            Label {
                Text(verbatim: message)
            } icon: {
                Image(systemName: waiting ? "clock" : "exclamationmark.triangle.fill")
            }
            .foregroundStyle(waiting ? NK.Palette.secondaryText : NK.Palette.danger)
            .font(NK.Fonts.caption)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("formError")
        }
    }
}

/// The Cancel and confirm buttons at the bottom of a sheet.
struct SheetButtons: View {
    let confirm: String
    var enabled = true
    var working = false
    var destructive = false
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        HStack {
            if working {
                ProgressView().controlSize(.small)
            }
            Spacer()
            Button("Cancel", role: .cancel, action: onCancel)
                .buttonStyle(NKToolbarButtonStyle(prominent: true))
                .keyboardShortcut(.cancelAction)
            Group {
                if destructive {
                    Button(confirm, role: .destructive, action: onConfirm)
                        .buttonStyle(NKChipButtonStyle(tint: NK.Palette.danger))
                } else {
                    Button(confirm, action: onConfirm)
                        .buttonStyle(NKPrimaryButtonStyle())
                }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!enabled || working)
            .accessibilityIdentifier("sheetConfirm")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }
}

extension View {
    /// A form as a macOS sheet: grouped rows with the buttons underneath.
    func sheetForm(width: CGFloat = 480) -> some View {
        self.formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(width: width)
    }
}

private extension View {
    /// The page's own colour up under the title bar, rather than a white band above it.
    func plainTitleBar() -> some View {
        self.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(NK.Palette.app.ignoresSafeArea())
            .toolbarBackground(.hidden, for: .windowToolbar)
    }
}
