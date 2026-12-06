import Foundation
import Observation

/// What a shared terminal reports, in order.
enum MultiplayerEvent: Sendable {
    case ready(participantId: String, canType: Bool)
    case output(Data)
    case resize(cols: UInt16, rows: UInt16)
    case input(participantId: String, bytes: Data)
    case presence([ParticipantRecord])
    case ended(String)
}

/// `MultiplayerDelegate`, called on a core thread. It only queues: the main actor reads the
/// queue in order, so output never overtakes output.
final class MultiplayerEvents: MultiplayerDelegate, @unchecked Sendable {
    let stream: AsyncStream<MultiplayerEvent>
    private let continuation: AsyncStream<MultiplayerEvent>.Continuation

    init() {
        (stream, continuation) = AsyncStream.makeStream(bufferingPolicy: .unbounded)
    }

    func onReady(participantId: String, canType: Bool) {
        continuation.yield(.ready(participantId: participantId, canType: canType))
    }

    func onOutput(bytes: Data) { continuation.yield(.output(bytes)) }

    func onResize(cols: UInt16, rows: UInt16) { continuation.yield(.resize(cols: cols, rows: rows)) }

    func onInput(participantId: String, bytes: Data) {
        continuation.yield(.input(participantId: participantId, bytes: bytes))
    }

    func onPresence(participants: [ParticipantRecord]) { continuation.yield(.presence(participants)) }

    func onEnded(reason: String) {
        continuation.yield(.ended(reason))
        continuation.finish()
    }

    func finish() { continuation.finish() }
}

/// What the owner chooses before sharing a terminal.
struct ShareSettings: Equatable {
    enum Expiry: UInt64, CaseIterable, Identifiable {
        case fifteenMinutes = 900
        case oneHour = 3600
        case fourHours = 14400
        case oneDay = 86400

        var id: UInt64 { rawValue }

        var title: String {
            switch self {
            case .fifteenMinutes: "15 minutes"
            case .oneHour: "1 hour"
            case .fourHours: "4 hours"
            case .oneDay: "24 hours"
            }
        }
    }

    /// Who may type into the owner's shell.
    enum Typing: String, CaseIterable, Identifiable {
        /// Viewers only watch. The owner's device drops every keystroke.
        case nobody
        /// The owner turns typing on for each person, once they have joined.
        case chosen
        /// Everyone who joins may type until the owner turns it off for them.
        case everyone

        var id: String { rawValue }

        var title: String {
            switch self {
            case .nobody: "Only me"
            case .chosen: "People I pick"
            case .everyone: "Everyone who joins"
            }
        }
    }

    var allowLink = true
    var expiry: Expiry = .oneHour
    var typing: Typing = .nobody
    /// Team members offered the share directly, with whether each may type.
    var grants: [TerminalShareGrant] = []

    /// A share nobody can reach would only use up one of the account's four.
    var canStart: Bool { allowLink || !grants.isEmpty }

    var options: TerminalShareOptions {
        TerminalShareOptions(
            expiresInSecs: expiry.rawValue, allowLink: allowLink,
            grants: grants.map { TerminalShareGrant(accountId: $0.accountId, canType: typing != .nobody && $0.canType) })
    }
}

/// The owner's side of a shared terminal: it forwards what the terminal shows and its
/// size, and writes viewers' keys to the shell only while that is allowed.
@MainActor
@Observable
final class MultiplayerShare: Identifiable {
    enum State: Equatable {
        case starting
        case live
        case ended(String)
        case failed(String)
    }

    let id = UUID()
    /// The terminal pane this shares.
    let paneId: UUID
    let title: String
    private(set) var state: State = .starting
    /// The link to hand out, when one was asked for. It holds the session key.
    private(set) var link: String?
    /// Everyone watching, without the owner.
    private(set) var participants: [ParticipantRecord] = []
    /// The owner's switch. Off, no keystroke from anyone reaches the shell.
    private(set) var inputAllowed = false
    private(set) var settings = ShareSettings()
    private(set) var startedAt: Date?

    /// Writes viewers' keys to the shell. The app points it at the pane.
    @ObservationIgnored var writeToShell: (([UInt8]) -> Void)?
    /// The terminal's size now, sent as soon as the share is up.
    @ObservationIgnored var currentSize: (() -> (cols: Int, rows: Int))?
    /// Called once when the share is over, for whoever keeps it.
    @ObservationIgnored var onFinished: (() -> Void)?

    @ObservationIgnored private var session: MultiplayerSessionProtocol?
    @ObservationIgnored private var events: MultiplayerEvents?
    @ObservationIgnored private var reader: Task<Void, Never>?
    @ObservationIgnored private var lastSize: (cols: UInt16, rows: UInt16)?
    /// Viewers the owner set typing for by hand, which "Everyone who joins" leaves alone.
    @ObservationIgnored private var setByHand: Set<String> = []

    /// Under the server's 64 KiB frame, with room for the envelope.
    static let chunkSize = 16 * 1024

    init(paneId: UUID, title: String) {
        self.paneId = paneId
        self.title = title
    }

    var isLive: Bool { state == .live }
    var isOver: Bool {
        switch state {
        case .ended, .failed: true
        case .starting, .live: false
        }
    }

    var expiresAt: Date? { startedAt.map { $0.addingTimeInterval(TimeInterval(settings.expiry.rawValue)) } }

    func start(backend: TeamsBackend, settings: ShareSettings) async {
        guard state == .starting, session == nil else { return }
        self.settings = settings
        let events = MultiplayerEvents()
        self.events = events
        do {
            let session = try await backend.startShare(options: settings.options, delegate: events)
            guard state == .starting else {
                // Stopped while it was starting.
                session.stop()
                return
            }
            self.session = session
            link = session.link()
            startedAt = Date()
            state = .live
            inputAllowed = settings.typing != .nobody
            session.allowInput(allow: inputAllowed)
            if let size = currentSize?() { terminalResized(cols: size.cols, rows: size.rows) }
            reader = Task { [weak self] in
                for await event in events.stream {
                    guard let self else { return }
                    self.handle(event)
                }
            }
        } catch {
            events.finish()
            self.events = nil
            let message =
                TeamsSupport.isUnsupported(error) ? TeamsSupport.sessionsUnsupportedMessage : error.displayMessage
            finish(.failed(message))
        }
    }

    /// What the terminal just showed, exactly as it got it.
    func terminalOutput(_ bytes: [UInt8]) {
        guard isLive, let session, !bytes.isEmpty else { return }
        var start = 0
        while start < bytes.count {
            let end = min(start + Self.chunkSize, bytes.count)
            session.sendOutput(bytes: Data(bytes[start..<end]))
            start = end
        }
    }

    func terminalResized(cols: Int, rows: Int) {
        let size = (cols: UInt16(clamping: max(cols, 1)), rows: UInt16(clamping: max(rows, 1)))
        guard isLive, let session else { return }
        if let lastSize, lastSize == size { return }
        lastSize = size
        session.resize(cols: size.cols, rows: size.rows)
    }

    /// The owner's switch for all input. Off holds whatever each viewer was given.
    func setInputAllowed(_ allowed: Bool) {
        guard isLive else { return }
        inputAllowed = allowed
        session?.allowInput(allow: allowed)
    }

    func setCanType(_ participantId: String, _ canType: Bool) {
        guard isLive, participantId != "owner" else { return }
        setByHand.insert(participantId)
        session?.setCanType(participantId: participantId, canType: canType)
        if let index = participants.firstIndex(where: { $0.id == participantId }) {
            participants[index].canType = canType
        }
    }

    func kick(_ participantId: String) {
        guard isLive, participantId != "owner" else { return }
        session?.kick(participantId: participantId)
        participants.removeAll { $0.id == participantId }
    }

    func stop(reason: String = "You stopped sharing.") {
        guard !isOver else { return }
        session?.stop()
        finish(.ended(reason))
    }

    func handle(_ event: MultiplayerEvent) {
        guard !isOver else { return }
        switch event {
        case .input(let participantId, let bytes):
            // The core already drops input from anyone not allowed; this is the owner's
            // own check on top, from what this device last heard.
            guard inputAllowed,
                participants.contains(where: { $0.id == participantId && $0.canType && !$0.isOwner })
            else { return }
            writeToShell?(Array(bytes))
        case .presence(let everyone):
            participants = everyone.filter { !$0.isOwner }
            if settings.typing == .everyone {
                for viewer in participants where !viewer.canType && !setByHand.contains(viewer.id) {
                    setByHand.insert(viewer.id)
                    session?.setCanType(participantId: viewer.id, canType: true)
                    if let index = participants.firstIndex(where: { $0.id == viewer.id }) {
                        participants[index].canType = true
                    }
                }
            }
        case .ended(let reason):
            finish(.ended(reason.isEmpty ? "The share ended." : reason))
        case .ready, .output, .resize:
            break
        }
    }

    private func finish(_ final: State) {
        state = final
        link = nil
        participants = []
        inputAllowed = false
        reader?.cancel()
        reader = nil
        events?.finish()
        events = nil
        session = nil
        writeToShell = nil
        let done = onFinished
        onFinished = nil
        done?()
    }
}

/// The viewer's side: a shell, as far as the terminal tab can tell, whose output comes from
/// someone else's terminal. Keys go back only while the owner lets this viewer type.
@MainActor
final class MultiplayerViewer: LocalShell {
    /// What to join: a pasted link, or a share a team member offered.
    enum Target: Equatable {
        case link(String)
        case offered(shareId: String)
    }

    private let target: Target
    private let backend: TeamsBackend
    /// The owner's terminal size, for the view to take.
    var onRemoteResize: ((Int, Int) -> Void)?
    private(set) var canType = false
    private(set) var participantId: String?
    private(set) var isJoined = false
    private var session: MultiplayerSessionProtocol?
    private var events: MultiplayerEvents?
    private var reader: Task<Void, Never>?
    private var output: (([UInt8]) -> Void)?
    private var exited: ((Int32?) -> Void)?
    /// Told when this viewer is done, for whoever keeps track of viewers.
    var onFinished: (() -> Void)?

    init(target: Target, backend: TeamsBackend) {
        self.target = target
        self.backend = backend
    }

    convenience init(link: String, backend: TeamsBackend) {
        self.init(target: .link(link), backend: backend)
    }

    func start(
        cols: Int, rows: Int, output: @escaping ([UInt8]) -> Void,
        exited: @escaping (Int32?) -> Void
    ) -> String? {
        if case .link(let link) = target, ShareLink.kind(of: link) != .terminalShare {
            return "That is not a shared session link."
        }
        self.output = output
        self.exited = exited
        let events = MultiplayerEvents()
        self.events = events
        note("Joining the shared session…")
        Task { [weak self] in
            guard let self else { return }
            do {
                let session: MultiplayerSessionProtocol
                switch self.target {
                case .link(let link):
                    session = try await self.backend.joinShare(
                        link: link.trimmingCharacters(in: .whitespacesAndNewlines), delegate: events)
                case .offered(let shareId):
                    session = try await self.backend.joinShare(shareId: shareId, delegate: events)
                }
                guard self.events === events else {
                    session.stop()
                    return
                }
                self.session = session
                self.isJoined = true
                self.reader = Task { [weak self] in
                    for await event in events.stream {
                        guard let self else { return }
                        self.handle(event)
                    }
                }
            } catch {
                let message =
                    TeamsSupport.isUnsupported(error)
                    ? TeamsSupport.sessionsUnsupportedMessage : error.displayMessage
                self.end("Could not join: \(message)")
            }
        }
        return nil
    }

    /// Keys typed here. Dropped unless the owner let this viewer type.
    func write(_ bytes: [UInt8]) {
        guard canType, let session, !bytes.isEmpty else { return }
        session.sendInput(bytes: Data(bytes))
    }

    /// The owner's terminal sets the size; this window's size changes nothing there.
    func resize(cols: Int, rows: Int) {}

    func terminate() {
        guard events != nil || session != nil else { return }
        session?.stop()
        session = nil
        reader?.cancel()
        reader = nil
        events?.finish()
        events = nil
        isJoined = false
        output = nil
        exited = nil
        let done = onFinished
        onFinished = nil
        done?()
    }

    /// Leaves for a reason of this Mac's own, such as a lock, and says so in the tab.
    func leave(reason: String) {
        guard events != nil || session != nil else { return }
        session?.stop()
        end("You left the shared session: \(reason)")
    }

    func handle(_ event: MultiplayerEvent) {
        switch event {
        case .ready(let participantId, let canType):
            self.participantId = participantId
            self.canType = canType
            note(canType ? "Joined. You can type in this session." : "Joined. You are watching; you can’t type.")
        case .output(let data):
            output?(Array(data))
        case .resize(let cols, let rows):
            onRemoteResize?(Int(cols), Int(rows))
        case .presence(let everyone):
            guard let me = everyone.first(where: { $0.id == participantId }) else { return }
            if me.canType != canType {
                canType = me.canType
                note(canType ? "The owner let you type." : "The owner turned off your typing.")
            }
        case .ended(let reason):
            end("The shared session ended\(reason.isEmpty ? "" : ": \(reason)").")
        case .input:
            break
        }
    }

    private func end(_ message: String) {
        note(message)
        let exited = self.exited
        session = nil
        reader?.cancel()
        reader = nil
        events?.finish()
        events = nil
        isJoined = false
        canType = false
        output = nil
        self.exited = nil
        exited?(nil)
        let done = onFinished
        onFinished = nil
        done?()
    }

    private func note(_ text: String) {
        output?(Array("\r\n\u{1B}[2m--- \(text) ---\u{1B}[0m\r\n".utf8))
    }
}

/// Every shared terminal on this Mac, as owner or viewer, so that a lock or sign-out can end
/// them all.
@MainActor
@Observable
final class MultiplayerCenter {
    @ObservationIgnored var backend: TeamsBackend?
    /// The owner's shares, by the pane they share.
    private(set) var shares: [UUID: MultiplayerShare] = [:]
    @ObservationIgnored private var viewers: [UUID: MultiplayerViewer] = [:]

    func share(for paneId: UUID) -> MultiplayerShare? { shares[paneId] }

    /// A share for a pane. One pane has one share at a time; one that is over stays, so
    /// that its sheet can say why, until a new one takes its place.
    func makeShare(paneId: UUID, title: String) -> MultiplayerShare {
        if let current = shares[paneId], !current.isOver { return current }
        let share = MultiplayerShare(paneId: paneId, title: title)
        shares[paneId] = share
        return share
    }

    /// Forgets a share that is over.
    func forget(paneId: UUID) {
        if shares[paneId]?.isOver == true { shares[paneId] = nil }
    }

    /// Whether any pane of these is being shared now.
    func isSharing(_ paneIds: [UUID]) -> Bool {
        paneIds.contains { shares[$0]?.isLive == true }
    }

    /// Forgets a share that never started, as when its sheet is closed.
    func discard(_ share: MultiplayerShare) {
        guard share.state == .starting, shares[share.paneId] === share else { return }
        shares[share.paneId] = nil
    }

    /// Terminal panes that show someone else's session. They are never saved as a
    /// workspace or reopened: the session is gone by then.
    @ObservationIgnored var viewerPanes: Set<UUID> = []

    func makeViewer(_ target: MultiplayerViewer.Target) throws -> MultiplayerViewer {
        guard let backend else { throw CoreError.NotInitialized }
        let viewer = MultiplayerViewer(target: target, backend: backend)
        let key = UUID()
        viewers[key] = viewer
        viewer.onFinished = { [weak self] in self?.viewers[key] = nil }
        return viewer
    }

    var viewerCount: Int { viewers.count }

    /// Shares team members offered this account, whose owner is online.
    func offeredShares() async throws -> [OfferedTerminalShare] {
        guard let backend else { throw CoreError.NotInitialized }
        return try await backend.listTerminalShares().filter { !$0.isOwner && $0.ownerOnline }
    }

    func stopAll(reason: String) {
        for share in shares.values { share.stop(reason: reason) }
        shares = [:]
        for viewer in viewers.values { viewer.leave(reason: reason) }
        viewers = [:]
    }
}
