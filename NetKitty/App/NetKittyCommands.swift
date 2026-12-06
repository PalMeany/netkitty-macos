import AppKit
import SwiftUI

/// What the menus ask the main window to do.
@MainActor
@Observable
final class MainWindowRequests {
    static let shared = MainWindowRequests()
    var newHost = false
    var newGroup = false
    /// Pick an SSH config and review its hosts, on Vaults → Hosts.
    var importSshConfig = false
    /// Import Hosts… and Cloud Import…, from the File menu.
    var importHosts = false
    var cloudImport = false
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
            .shortcut(.newHost)
            .disabled(app.isLocked || app.awaitingFirstVault)

            Button("New Group…") {
                openWindow(id: "main")
                sessions.strip.select(.vaults)
                MainWindowRequests.shared.section = .hosts
                MainWindowRequests.shared.newGroup = true
            }
            .shortcut(.newGroup)
            .disabled(app.isLocked || app.awaitingFirstVault)

            Button("Import from SSH Config…") {
                openWindow(id: "main")
                sessions.strip.select(.vaults)
                MainWindowRequests.shared.section = .hosts
                MainWindowRequests.shared.importSshConfig = true
            }
            .disabled(app.isLocked || app.awaitingFirstVault)

            Button("Import Hosts…") {
                openWindow(id: "main")
                sessions.strip.select(.vaults)
                MainWindowRequests.shared.section = .hosts
                MainWindowRequests.shared.importHosts = true
            }
            .disabled(app.isLocked || app.awaitingFirstVault)

            Button("Cloud Import…") {
                openWindow(id: "main")
                sessions.strip.select(.vaults)
                MainWindowRequests.shared.section = .hosts
                MainWindowRequests.shared.cloudImport = true
            }
            .disabled(app.isLocked || app.awaitingFirstVault)

            Button("New Tab…") {
                openWindow(id: "main")
                MainWindowRequests.shared.palette = .hosts
            }
            .shortcut(.newTab)
            .disabled(app.isLocked || app.awaitingFirstVault)

            Button("New Local Terminal") {
                openWindow(id: "main")
                sessions.openLocalTerminal()
            }
            .shortcut(.newLocalTerminal)
            .disabled(app.isLocked || app.awaitingFirstVault)
            Button("Join Shared Session…") {
                openWindow(id: "main")
                TeamRequests.shared.joinSession = true
            }
            .disabled(app.isLocked)

            Button("Command Palette…") {
                openWindow(id: "main")
                MainWindowRequests.shared.palette = .hosts
            }
            .shortcut(.commandPalette)
            .disabled(app.isLocked || app.awaitingFirstVault)

            Button("Jump To…") {
                openWindow(id: "main")
                MainWindowRequests.shared.palette = .jump
            }
            .shortcut(.jumpTo)
            .disabled(app.isLocked || app.awaitingFirstVault)

            Button("Duplicate Tab") {
                if let id = sessions.strip.selectedSession { sessions.duplicate(id) }
            }
            .shortcut(.duplicateTab)
            .disabled(app.isLocked || sessions.activeTab == nil)

            Button("Reopen Closed Tab") {
                openWindow(id: "main")
                sessions.reopenClosedTab()
            }
            .shortcut(.reopenClosedTab)
            .disabled(app.isLocked || app.awaitingFirstVault || sessions.closedTabs.isEmpty)
        }

        CommandGroup(replacing: .saveItem) {
            Button(sessions.activeTab == nil ? "Close Window" : "Close Tab") {
                sessions.closeActive()
            }
            .shortcut(.closeTab)
            Button("Save Workspace…") {
                if let id = sessions.strip.selectedSession { WorkspaceRequests.shared.naming = .save(tab: id) }
            }
            .shortcut(.saveWorkspace)
            .disabled(app.isLocked || sessions.activeTab.map(sessions.canSaveWorkspace) != true)
        }

        CommandGroup(before: .windowList) {
            Button("Show Vaults") {
                openWindow(id: "main")
                sessions.strip.select(.vaults)
            }
            .shortcut(.showVaults)
            Button("Show Port Forwarding") {
                openWindow(id: "main")
                sessions.strip.select(.vaults)
                MainWindowRequests.shared.section = .forwards
            }
            .shortcut(.showPortForwarding)
            .disabled(app.isLocked)
            Button("Show Snippets") {
                openWindow(id: "main")
                sessions.strip.select(.vaults)
                MainWindowRequests.shared.section = .snippets
            }
            .shortcut(.showSnippets)
            .disabled(app.isLocked)
            Button("Show Logs") {
                openWindow(id: "main")
                sessions.strip.select(.vaults)
                MainWindowRequests.shared.section = .logs
            }
            .shortcut(.showLogs)
            .disabled(app.isLocked)
            Button("Show SFTP") { sessions.strip.select(.sftp) }
                .shortcut(.showSFTP)
                .disabled(app.isLocked)
            Divider()
            Button("Next Tab") { sessions.strip.selectNext() }
                .shortcut(.nextTab)
            Button("Previous Tab") { sessions.strip.selectPrevious() }
                .shortcut(.previousTab)
            Button("Move Tab Left") { sessions.strip.moveSelected(by: -1) }
                .shortcut(.moveTabLeft)
                .disabled(sessions.activeTab == nil)
            Button("Move Tab Right") { sessions.strip.moveSelected(by: 1) }
                .shortcut(.moveTabRight)
                .disabled(sessions.activeTab == nil)
            ForEach(1..<10) { number in
                Button(number == 9 ? "Last Tab" : "Tab \(number)") {
                    sessions.strip.select(number: number)
                }
                .shortcut(.selectTab, at: number - 1)
            }
            Divider()
        }

        CommandGroup(after: .newItem) {
            Divider()
            Button("Lock NetKitty") { app.lock() }
                .shortcut(.lock)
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
            .shortcut(.find)
            Button("Find Next") {
                if sessions.activeTab != nil { sessions.findNext() } else { sendFind(.nextMatch) }
            }
            .shortcut(.findNext)
            Button("Find Previous") {
                if sessions.activeTab != nil { sessions.findPrevious() } else { sendFind(.previousMatch) }
            }
            .shortcut(.findPrevious)
            Divider()
            Button("Clear Screen") { sessions.activeTab?.terminal.clearScreen() }
                .shortcut(.clearScreen)
                .disabled(sessions.activeTab == nil)
        }

        CommandGroup(after: .toolbar) {
            Button("Bigger") { app.terminalSettings.increaseFont() }
                .shortcut(.biggerText)
            Button("Smaller") { app.terminalSettings.decreaseFont() }
                .shortcut(.smallerText)
            Button("Actual Size") { app.terminalSettings.resetFont() }
                .shortcut(.actualSize)
            Divider()
            Button("Scroll to Top") { sessions.activeTab?.terminal.view.scrollToTop() }
                .shortcut(.scrollToTop)
                .disabled(sessions.activeTab == nil)
            Button("Scroll to Bottom") { sessions.activeTab?.terminal.view.scrollToBottom() }
                .shortcut(.scrollToBottom)
                .disabled(sessions.activeTab == nil)
            Button("Page Up") { sessions.activeTab?.terminal.view.pageUp() }
                .shortcut(.pageUp)
                .disabled(sessions.activeTab == nil)
            Button("Page Down") { sessions.activeTab?.terminal.view.pageDown() }
                .shortcut(.pageDown)
                .disabled(sessions.activeTab == nil)
            Divider()
            Button(sessions.sidePanel == nil ? "Show Side Panel" : "Hide Side Panel") {
                sessions.toggleSidePanel()
            }
            .shortcut(.sidePanel)
            .disabled(sessions.activeTab?.isLive != true)
            Divider()
        }

        CommandMenu("Session") {
            Button("Share Session…") {
                if let tab = sessions.activeTab { TeamRequests.shared.shareSession = tab.terminal.model.id }
            }
            .disabled(app.isLocked || sessions.activeTab.map { sessions.canShare($0.terminal) } != true)
            Divider()
            Button("Split Right") { sessions.split(.horizontal) }
                .shortcut(.splitRight)
                .disabled(sessions.activeTab?.layout.canSplit != true)
            Button("Split Down") { sessions.split(.vertical) }
                .shortcut(.splitDown)
                .disabled(sessions.activeTab?.layout.canSplit != true)
            Button("Split with Host…") {
                MainWindowRequests.shared.splitAxis = .horizontal
                MainWindowRequests.shared.palette = .hosts
            }
            .shortcut(.splitWithHost)
            .disabled(sessions.activeTab?.layout.canSplit != true)
            Button("Next Pane") { sessions.activeTab?.focusNext() }
                .shortcut(.nextPane)
                .disabled(sessions.activeTab?.layout.isSplit != true)
            Button("Previous Pane") { sessions.activeTab?.focusPrevious() }
                .shortcut(.previousPane)
                .disabled(sessions.activeTab?.layout.isSplit != true)
            Menu("Move Focus") {
                Button("Left") { sessions.activeTab?.focus(.left) }
                    .shortcut(.focusPane, at: 0)
                Button("Right") { sessions.activeTab?.focus(.right) }
                    .shortcut(.focusPane, at: 1)
                Button("Up") { sessions.activeTab?.focus(.up) }
                    .shortcut(.focusPane, at: 2)
                Button("Down") { sessions.activeTab?.focus(.down) }
                    .shortcut(.focusPane, at: 3)
            }
            .disabled(sessions.activeTab?.layout.isSplit != true)
            Button("Move Pane to New Tab") {
                if let tab = sessions.activeTab { sessions.moveToNewTab(tab.layout.focused, from: tab.id) }
            }
            .shortcut(.movePaneToNewTab)
            .disabled(sessions.activeTab?.layout.isSplit != true)
            Button(sessions.activeTab?.layout.zoomed == nil ? "Maximize Pane" : "Show All Panes") {
                if let tab = sessions.activeTab { tab.toggleZoom(tab.layout.focused) }
            }
            .shortcut(.maximizePane)
            .disabled(sessions.activeTab?.layout.isSplit != true)
            Toggle("Broadcast Input", isOn: Binding(
                get: { sessions.activeTab?.broadcast == true },
                set: { _ in sessions.toggleBroadcast() }
            ))
            .shortcut(.broadcast)
            .disabled(sessions.activeTab?.layout.isSplit != true)
            Divider()
            Button("Reconnect") { sessions.activeTerminal?.reconnect() }
                .shortcut(.reconnect)
                .disabled(
                    app.isLocked || sessions.activeTerminal == nil
                        || sessions.activeTerminal?.isLive == true
                )
            Button("Disconnect") { sessions.activeTerminal?.disconnect() }
                .shortcut(.disconnect)
                .disabled(sessions.activeTerminal?.isLive != true)
            Divider()
            Button(sessions.activeTerminal?.isRecording == true ? "Stop Recording Output" : "Start Recording Output") {
                sessions.toggleRecording()
            }
            .disabled(sessions.activeTerminal == nil)
            Button("Show Session Logs") { sessions.showSessionLogs() }
            Divider()
            Button("Open Files") {
                if let hostId = sessions.activeHostId {
                    sessions.openFiles(hostId: hostId)
                }
            }
            .shortcut(.openFiles)
            .disabled(app.isLocked || sessions.activeHostId == nil)
            Divider()
            Button("Sync Now") { Task { await app.syncNow() } }
                .shortcut(.syncNow)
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
