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
    }
}

extension View {
    /// The Teams, Share to Team and shared-session sheets.
    func teamSheets() -> some View {
        modifier(TeamSheets())
    }
}
