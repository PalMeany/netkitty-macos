import AppKit
import SwiftUI

/// What the menus ask the main window to do.
@MainActor
@Observable
final class MainWindowRequests {
    static let shared = MainWindowRequests()
    var newHost = false
    var newGroup = false
    /// ⌘T and `+`: put the cursor in the omnibox on Vaults.
    var focusSearch = false
}

struct NetKittyCommands: Commands {
    let app: AppModel
    let sessions: SessionManager
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Host…") {
                openWindow(id: "main")
                MainWindowRequests.shared.newHost = true
            }
            .keyboardShortcut("n")
            .disabled(app.isLocked || app.awaitingFirstVault)

            Button("New Group…") {
                openWindow(id: "main")
                MainWindowRequests.shared.newGroup = true
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(app.isLocked || app.awaitingFirstVault)

            Button("New Tab") {
                openWindow(id: "main")
                sessions.strip.select(.vaults)
                MainWindowRequests.shared.focusSearch = true
            }
            .keyboardShortcut("t")
            .disabled(app.isLocked || app.awaitingFirstVault)

            Button("Duplicate Tab") {
                if let id = sessions.strip.selectedSession { sessions.duplicate(id) }
            }
            .keyboardShortcut("d", modifiers: [.command, .shift])
            .disabled(app.isLocked || sessions.activeTab == nil)
        }

        CommandGroup(replacing: .saveItem) {
            Button(sessions.activeTab == nil ? "Close Window" : "Close Tab") {
                sessions.closeActive()
            }
            .keyboardShortcut("w")
        }

        CommandGroup(before: .windowList) {
            Button("Show Vaults") {
                openWindow(id: "main")
                sessions.strip.select(.vaults)
            }
            .keyboardShortcut("0")
            Button("Show SFTP") { sessions.strip.select(.sftp) }
                .disabled(app.isLocked)
            Divider()
            Button("Next Tab") { sessions.strip.selectNext() }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Button("Previous Tab") { sessions.strip.selectPrevious() }
                .keyboardShortcut("[", modifiers: [.command, .shift])
            ForEach(1..<10) { number in
                Button(number == 9 ? "Last Tab" : "Tab \(number)") {
                    sessions.strip.select(number: number)
                }
                .keyboardShortcut(KeyEquivalent(Character("\(number)")))
            }
            Divider()
        }

        CommandGroup(after: .newItem) {
            Divider()
            Button("Lock NetKitty") { app.lock() }
                .keyboardShortcut("l", modifiers: [.command, .control])
                .disabled(app.isLocked)
        }

        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Find…") { sendFind(.showFindInterface) }
                .keyboardShortcut("f")
            Button("Find Next") { sendFind(.nextMatch) }
                .keyboardShortcut("g")
            Button("Find Previous") { sendFind(.previousMatch) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
        }

        CommandGroup(after: .toolbar) {
            Button("Bigger") { app.terminalSettings.increaseFont() }
                .keyboardShortcut("+")
            Button("Smaller") { app.terminalSettings.decreaseFont() }
                .keyboardShortcut("-")
            Button("Actual Size") { app.terminalSettings.resetFont() }
                .keyboardShortcut("0", modifiers: [.command, .option])
            Divider()
        }

        CommandMenu("Session") {
            Button("Reconnect") { sessions.activeTerminal?.reconnect() }
                .keyboardShortcut("r")
                .disabled(
                    app.isLocked || sessions.activeTerminal == nil
                        || sessions.activeTerminal?.isLive == true
                )
            Button("Disconnect") { sessions.activeTerminal?.disconnect() }
                .disabled(sessions.activeTerminal?.isLive != true)
            Divider()
            Button("Open Files") {
                if let hostId = sessions.activeHostId {
                    sessions.openFiles(hostId: hostId)
                }
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])
            .disabled(app.isLocked || sessions.activeHostId == nil)
            Divider()
            Button("Sync Now") { Task { await app.syncNow() } }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .disabled(app.isLocked || app.status?.signedIn != true)
        }
    }

    /// SwiftTerm reads the action from the sender's tag, as the standard Find menu sends it.
    private func sendFind(_ action: NSTextFinder.Action) {
        let item = NSMenuItem()
        item.tag = action.rawValue
        NSApp.sendAction(#selector(NSResponder.performTextFinderAction(_:)), to: nil, from: item)
    }
}
