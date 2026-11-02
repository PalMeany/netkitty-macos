import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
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
