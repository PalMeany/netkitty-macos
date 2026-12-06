import Foundation
import Observation

/// One of the two panes of the SFTP tab.
enum SftpPaneSide: Hashable, CaseIterable {
    case left, right

    var other: SftpPaneSide { self == .left ? .right : .left }
}

/// What a pane can show, as Termius offers it: this Mac, or any host.
enum SftpPaneSource: Equatable {
    case local
    case host(String)
}

/// Entries one remote pane asks the other to copy in. Each request is new, so that the
/// same files asked for twice still go twice.
struct RemoteCopyRequest: Equatable {
    let id = UUID()
    let source: SftpBrowserModel
    let entries: [RemoteEntry]

    static func == (a: RemoteCopyRequest, b: RemoteCopyRequest) -> Bool { a.id == b.id }
}

/// The two panes of the SFTP tab. Either can be this Mac or a host, so files go Local to
/// Remote, Remote to Local, between two hosts, or between two folders of one host.
@MainActor
@Observable
final class SftpPanes {
    enum Content {
        case local(LocalBrowserModel)
        case remote(SftpBrowserModel)
        /// Waiting for a host, or this Mac, to be picked.
        case picker

        var remote: SftpBrowserModel? {
            if case .remote(let model) = self { model } else { nil }
        }

        var local: LocalBrowserModel? {
            if case .local(let model) = self { model } else { nil }
        }

        var source: SftpPaneSource? {
            switch self {
            case .local: .local
            case .remote(let model): .host(model.hostId)
            case .picker: nil
            }
        }
    }

    private(set) var left: Content
    private(set) var right: Content = .picker
    /// Files a local pane sends to the pane on that side.
    var uploadRequests: [SftpPaneSide: [URL]] = [:]
    /// Entries a remote pane sends to the pane on that side.
    var copyRequests: [SftpPaneSide: RemoteCopyRequest] = [:]

    /// The left pane's folder on this Mac. It keeps its folder while the pane shows a host.
    let local: LocalBrowserModel
    /// The right pane's, made the first time that pane shows this Mac.
    @ObservationIgnored private var rightLocal: LocalBrowserModel?
    @ObservationIgnored private let makeLocal: () -> LocalBrowserModel
    @ObservationIgnored private let makeRemote: (String) -> SftpBrowserModel?

    init(
        local: LocalBrowserModel, makeLocal: @escaping () -> LocalBrowserModel,
        makeRemote: @escaping (String) -> SftpBrowserModel?
    ) {
        self.local = local
        self.left = .local(local)
        self.makeLocal = makeLocal
        self.makeRemote = makeRemote
    }

    subscript(side: SftpPaneSide) -> Content {
        side == .left ? left : right
    }

    /// Every connected or connecting pane.
    var remotes: [SftpBrowserModel] { [left.remote, right.remote].compactMap { $0 } }

    /// The side a remote pane is on, if it is still showing.
    func side(of model: SftpBrowserModel) -> SftpPaneSide? {
        SftpPaneSide.allCases.first { self[$0].remote === model }
    }

    /// The pane with this id, for a drag that names it.
    func remote(id: UUID) -> SftpBrowserModel? {
        remotes.first { $0.id == id }
    }

    /// Shows `source` on `side`, or the picker for nil. A host already showing there stays
    /// as it is; anything else is closed first. Returns a new remote pane, which the caller
    /// starts.
    @discardableResult
    func show(_ source: SftpPaneSource?, on side: SftpPaneSide) -> SftpBrowserModel? {
        let current = self[side]
        if let source, current.source == source { return nil }
        let next: Content
        switch source {
        case .local:
            next = .local(side == .left ? local : (rightLocal ?? makeLocal()))
            if side == .right, rightLocal == nil { rightLocal = next.local }
        case .host(let hostId):
            guard let model = makeRemote(hostId) else { return nil }
            next = .remote(model)
        case nil:
            next = .picker
        }
        current.remote?.close()
        uploadRequests[side] = nil
        copyRequests[side] = nil
        set(next, on: side)
        return next.remote
    }

    /// Closes every host, as when the vault they came from leaves this Mac. The left pane
    /// goes back to this Mac, the right one to the picker, as at the start.
    func closeRemotes() {
        if left.remote != nil { show(.local, on: .left) }
        if right.remote != nil { show(nil, on: .right) }
    }

    private func set(_ content: Content, on side: SftpPaneSide) {
        if side == .left { left = content } else { right = content }
    }
}
