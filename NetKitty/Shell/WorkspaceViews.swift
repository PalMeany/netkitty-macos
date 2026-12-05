import AppKit
import Observation
import SwiftUI

/// Asks the main window for a workspace's name: Save Workspace (⌘S), or Rename from the
/// palette.
@MainActor
@Observable
final class WorkspaceRequests {
    static let shared = WorkspaceRequests()

    enum Naming: Equatable {
        case save(tab: UUID)
        case rename(UUID)
    }

    var naming: Naming?
}

extension View {
    /// The name prompt of Save Workspace and Rename.
    func workspaceNaming() -> some View {
        modifier(WorkspaceNamingAlert())
    }
}

private struct WorkspaceNamingAlert: ViewModifier {
    @Environment(SessionManager.self) private var sessions
    @State private var name = ""

    private var requests: WorkspaceRequests { .shared }

    private var isSaving: Bool {
        if case .save? = requests.naming { return true }
        return false
    }

    func body(content: Content) -> some View {
        content
            .alert(
                isSaving ? "Save Workspace" : "Rename Workspace",
                isPresented: Binding(
                    get: { requests.naming != nil },
                    set: { if !$0 { requests.naming = nil } })
            ) {
                TextField("Name", text: $name)
                Button(isSaving ? "Save" : "Rename", action: commit)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(isSaving
                    ? "Saves this tab’s layout and hosts. Open it again from ⌘K or +."
                    : "")
            }
            .onChange(of: requests.naming) { _, naming in
                switch naming {
                case .save(let tabId)?:
                    // The tab's own name, or the host's for one pane; a split is a Workspace.
                    let tab = sessions.tabs[tabId]
                    let base = tab?.customTitle ?? (tab?.layout.isSplit == false ? tab?.title : nil)
                    name = sessions.workspaces.suggestedName(base ?? "Workspace")
                case .rename(let id)?:
                    name = sessions.workspaces.workspace(id)?.name ?? ""
                case nil:
                    break
                }
            }
    }

    private func commit() {
        switch requests.naming {
        case .save(let tabId)?:
            if sessions.saveWorkspace(of: tabId, name: name) == nil, let error = sessions.workspaces.lastError {
                let alert = NSAlert()
                alert.messageText = "Can’t save the workspace"
                alert.informativeText = error
                alert.runModal()
            }
        case .rename(let id)?:
            sessions.workspaces.rename(id, to: name)
        case nil:
            break
        }
        requests.naming = nil
    }
}

extension SessionManager {
    /// Asks before a workspace goes. Its hosts stay.
    func confirmDeleteWorkspace(_ workspace: Workspace) {
        let alert = NSAlert()
        alert.messageText = "Delete “\(workspace.name)”?"
        alert.informativeText = "Only the saved layout goes. Its hosts stay in the vault."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { workspaces.delete(workspace.id) }
    }
}

/// A line above a tab's panes, such as the panes of a workspace that could not open.
struct TabNoteBar: View {
    let text: String
    let onDismiss: () -> Void
    @Environment(\.chrome) private var chrome

    var body: some View {
        HStack(spacing: NK.space.sm) {
            Image(systemName: "info.circle")
                .foregroundStyle(chrome.secondaryText)
            Text(verbatim: text)
                .font(NK.Fonts.body)
                .foregroundStyle(chrome.text)
                .lineLimit(2)
            Spacer()
            Button("OK", action: onDismiss)
                .buttonStyle(ChromeChipButtonStyle())
        }
        .padding(.horizontal, NK.space.md)
        .frame(minHeight: 34)
        .background(chrome.surface)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("tabNote")
    }
}
