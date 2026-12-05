import AppKit
import SwiftUI

/// What the menus ask the main window to do.
@MainActor
@Observable
final class MainWindowRequests {
    static let shared = MainWindowRequests()
    var newHost = false
    var newGroup = false
    /// Put the cursor in the omnibox on Vaults.
    var focusSearch = false
    /// ⌘K, ⌘J, ⌘T and `+` open the palette.
    var palette: PaletteMode?
    /// An address chosen in the palette, for the Hosts screen to connect to.
    var quickConnect: QuickConnectTarget?
    /// A Vaults section chosen in the palette.
    var section: VaultSection?
    /// A host to open in the inspector, from the connection screen.
    var editHost: String?
    /// Set while the palette picks a host for a new pane rather than a new tab.
    var splitAxis: PaneLayout.Axis?
}

struct NetKittyCommands: Commands {
    let app: AppModel
    let sessions: SessionManager
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Host…") {
                openWindow(id: "main")
                // From any tab, as in Termius: the host is made on Vaults → Hosts.
                sessions.strip.select(.vaults)
                MainWindowRequests.shared.section = .hosts
                MainWindowRequests.shared.newHost = true
            }
            .keyboardShortcut("n")
            .disabled(app.isLocked || app.awaitingFirstVault)

            Button("New Group…") {
                openWindow(id: "main")
                sessions.strip.select(.vaults)
                MainWindowRequests.shared.section = .hosts
                MainWindowRequests.shared.newGroup = true
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(app.isLocked || app.awaitingFirstVault)

            Button("New Tab…") {
                openWindow(id: "main")
                MainWindowRequests.shared.palette = .hosts
            }
            .keyboardShortcut("t")
            .disabled(app.isLocked || app.awaitingFirstVault)

            Button("New Local Terminal") {
                openWindow(id: "main")
                sessions.openLocalTerminal()
            }
            .keyboardShortcut("l")
            .disabled(app.isLocked || app.awaitingFirstVault)

            Button("Command Palette…") {
                openWindow(id: "main")
                MainWindowRequests.shared.palette = .hosts
            }
            .keyboardShortcut("k")
            .disabled(app.isLocked || app.awaitingFirstVault)

            Button("Jump To…") {
                openWindow(id: "main")
                MainWindowRequests.shared.palette = .jump
            }
            .keyboardShortcut("j")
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
            Button("Show Port Forwarding") {
                openWindow(id: "main")
                sessions.strip.select(.vaults)
                MainWindowRequests.shared.section = .forwards
            }
            .keyboardShortcut("p")
            .disabled(app.isLocked)
            Button("Show Snippets") {
                openWindow(id: "main")
                sessions.strip.select(.vaults)
                MainWindowRequests.shared.section = .snippets
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])
            .disabled(app.isLocked)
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
            // In a terminal tab, Find is the side panel's Search page, as in Termius.
            Button("Find…") {
                if sessions.activeTab != nil {
                    sessions.openSearch()
                } else if sessions.strip.selection == .vaults {
                    // On Vaults, Find goes to the search field of the screen.
                    MainWindowRequests.shared.focusSearch = true
                } else {
                    sendFind(.showFindInterface)
                }
            }
            .keyboardShortcut("f")
            Button("Find Next") {
                if sessions.activeTab != nil { sessions.findNext() } else { sendFind(.nextMatch) }
            }
            .keyboardShortcut("g")
            Button("Find Previous") {
                if sessions.activeTab != nil { sessions.findPrevious() } else { sendFind(.previousMatch) }
            }
            .keyboardShortcut("g", modifiers: [.command, .shift])
        }

        CommandGroup(after: .toolbar) {
            Button("Bigger") { app.terminalSettings.increaseFont() }
                .keyboardShortcut("+")
            Button("Smaller") { app.terminalSettings.decreaseFont() }
                .keyboardShortcut("-")
            Button("Actual Size") { app.terminalSettings.resetFont() }
                .keyboardShortcut("0", modifiers: [.command, .option])
            Button(sessions.sidePanel == nil ? "Show Side Panel" : "Hide Side Panel") {
                sessions.toggleSidePanel()
            }
            .keyboardShortcut(".")
            .disabled(sessions.activeTab?.isLive != true)
            Divider()
        }

        CommandMenu("Session") {
            Button("Split Right") { sessions.split(.horizontal) }
                .keyboardShortcut("d")
                .disabled(sessions.activeTab?.layout.canSplit != true)
            Button("Split Down") { sessions.split(.vertical) }
                .keyboardShortcut("d", modifiers: [.command, .option])
                .disabled(sessions.activeTab?.layout.canSplit != true)
            Button("Split with Host…") {
                MainWindowRequests.shared.splitAxis = .horizontal
                MainWindowRequests.shared.palette = .hosts
            }
            .disabled(sessions.activeTab?.layout.canSplit != true)
            Button("Next Pane") { sessions.activeTab?.focusNext() }
                .keyboardShortcut("]")
                .disabled(sessions.activeTab?.layout.isSplit != true)
            Menu("Move Focus") {
                Button("Left") { sessions.activeTab?.focus(.left) }
                    .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                Button("Right") { sessions.activeTab?.focus(.right) }
                    .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                Button("Up") { sessions.activeTab?.focus(.up) }
                    .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                Button("Down") { sessions.activeTab?.focus(.down) }
                    .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            }
            .disabled(sessions.activeTab?.layout.isSplit != true)
            Button(sessions.activeTab?.layout.zoomed == nil ? "Maximize Pane" : "Show All Panes") {
                if let tab = sessions.activeTab { tab.toggleZoom(tab.layout.focused) }
            }
            .keyboardShortcut(.return, modifiers: [.command, .shift])
            .disabled(sessions.activeTab?.layout.isSplit != true)
            Toggle("Broadcast Input", isOn: Binding(
                get: { sessions.activeTab?.broadcast == true },
                set: { _ in sessions.toggleBroadcast() }
            ))
            .keyboardShortcut("b")
            .disabled(sessions.activeTab?.layout.isSplit != true)
            Divider()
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
