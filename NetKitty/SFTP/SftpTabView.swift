import SwiftUI

/// The pinned SFTP tab: two panes, each this Mac or a host, as in Termius. Files go
/// between them by drag and drop or by the Actions menus, whichever side they are on.
struct SftpTabView: View {
    @Environment(SessionManager.self) private var sessions

    var body: some View {
        HStack(spacing: 0) {
            pane(.left)
                .frame(minWidth: 320)
            Divider().overlay(NK.Palette.subtleBorder)
            pane(.right)
                .frame(minWidth: 320)
        }
    }

    @ViewBuilder
    private func pane(_ side: SftpPaneSide) -> some View {
        let panes = sessions.panes
        let other = panes[side.other]
        let switcher = PaneSwitch(current: panes[side].source) { source in
            sessions.showFiles(source, on: side)
        }
        switch panes[side] {
        case .local(let model):
            LocalPaneView(
                model: model,
                onUpload: other.remote == nil ? nil : { panes.uploadRequests[side.other] = $0 },
                switcher: switcher
            )
            .id(ObjectIdentifier(model))
        case .remote(let model):
            SftpBrowserView(
                model: model, onClose: { sessions.showFiles(nil, on: side) },
                localFolder: other.local?.folder,
                onDownloaded: { sessions.panes[side.other].local?.reload() },
                uploadRequest: Binding(
                    get: { panes.uploadRequests[side] ?? [] },
                    set: { panes.uploadRequests[side] = $0.isEmpty ? nil : $0 }),
                copyTarget: other.remote,
                onCopy: { entries in
                    panes.copyRequests[side.other] = RemoteCopyRequest(source: model, entries: entries)
                },
                copyRequest: Binding(
                    get: { panes.copyRequests[side] }, set: { panes.copyRequests[side] = $0 }),
                paneWithId: { panes.remote(id: $0) },
                switcher: switcher
            )
            .id(ObjectIdentifier(model))
        case .picker:
            SftpPanePicker(switcher: switcher)
        }
    }
}
