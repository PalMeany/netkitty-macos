import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set once at launch, for the quit warning.
    @MainActor static weak var app: AppModel?

    /// A pending credential change exists only in memory.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard Self.app?.credentialFlow?.holdsPendingChange == true else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Quit before finishing?"
        alert.informativeText =
            "Your account change isn’t finished, and it can’t be resumed after quitting. "
            + "Any credentials you saved for it may not work."
        alert.addButton(withTitle: "Keep Working")
        alert.addButton(withTitle: "Quit Anyway")
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct NetKittyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var app: AppModel
    @State private var sessions: SessionManager
    @State private var lockMonitor: AutoLockMonitor

    init() {
        // Fonts that ship in the bundle, for this process only. See `BundledFonts`.
        if let resources = Bundle.main.resourceURL { BundledFonts.register(from: resources) }
        let app = AppModel(environment: .live())
        _app = State(initialValue: app)
        _sessions = State(initialValue: SessionManager(app: app))
        let lockMonitor = AutoLockMonitor(autoLock: app.autoLock)
        _lockMonitor = State(initialValue: lockMonitor)
        AppDelegate.app = app
        app.start()
        lockMonitor.install()
    }

    var body: some Scene {
        Window("NetKitty", id: "main") {
            RootView()
                .environment(app)
                .environment(sessions)
                .modifier(AppearanceApplier(setting: app.appearance))
        }
        .defaultSize(width: 1280, height: 800)
        .windowToolbarStyle(.unifiedCompact(showsTitle: false))
        .commands {
            NetKittyCommands(app: app, sessions: sessions)
        }

        Settings {
            SettingsView()
                .environment(app)
                .environment(sessions)
        }
    }
}

/// Sets the whole app light, dark or back to the system's choice.
private struct AppearanceApplier: ViewModifier {
    let setting: AppearanceSetting

    func body(content: Content) -> some View {
        content
            .onAppear(perform: apply)
            .onChange(of: setting.mode) { _, _ in apply() }
    }

    private func apply() {
        switch setting.forcesDark {
        case nil: NSApp.appearance = nil
        case true?: NSApp.appearance = NSAppearance(named: .darkAqua)
        case false?: NSApp.appearance = NSAppearance(named: .aqua)
        }
    }
}
