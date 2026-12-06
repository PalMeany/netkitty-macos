import SwiftUI

/// Presents what `TeamRequests` asks for, over the main window.
private struct TeamSheets: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        @Bindable var requests = TeamRequests.shared
        content
            .sheet(isPresented: $requests.manageTeams) {
                TeamsSheet().environment(app)
            }
            .sheet(item: Binding(
                get: { requests.shareHost.map(HostRequest.init) },
                set: { requests.shareHost = $0?.id }
            )) { request in
                ShareHostSheet(hostId: request.id).environment(app)
            }
    }
}

private struct HostRequest: Identifiable {
    let id: String
}

extension View {
    /// The Teams, Share to Team and shared-session sheets.
    func teamSheets() -> some View {
        modifier(TeamSheets())
    }
}
