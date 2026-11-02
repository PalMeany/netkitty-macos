import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set once at launch, for the quit warning.
    static weak var app: AppModel?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // A test host never needs a Dock icon or a window, and must not take focus.
        if AppEnvironment.isHostingTests {
            NSApp.setActivationPolicy(.prohibited)
        }
    }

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

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
            // Scripted screenshots of both appearances, whatever the Mac is set to.
            switch ProcessInfo.processInfo.environment["NETKITTY_APPEARANCE"] {
            case "light": NSApp.appearance = NSAppearance(named: .aqua)
            case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
            default: break
            }
        #endif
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

    init() {
        let app = AppModel(environment: .live())
        _app = State(initialValue: app)
        _sessions = State(initialValue: SessionManager(app: app))
        AppDelegate.app = app
        if !AppEnvironment.isHostingTests {
            app.start()
            app.autoLock.install()
        }
    }

    var body: some Scene {
        Window("NetKitty", id: "main") {
            RootView()
                .environment(app)
                .environment(sessions)
        }
        .defaultSize(width: 980, height: 620)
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
