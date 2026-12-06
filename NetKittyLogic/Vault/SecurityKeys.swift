import Foundation
import Observation

/// What the security key asks of the user right now.
enum SecurityKeyPrompt: Equatable, Identifiable {
    /// Waiting for a touch, until the core says it is done.
    case touch(SecurityKeyRequest)
    /// The key's PIN. `retry` after a wrong one.
    case pin(SecurityKeyRequest, retry: Bool)

    var id: String {
        switch self {
        case .touch: "touch"
        case .pin(_, let retry): retry ? "pin-retry" : "pin"
        }
    }

    var request: SecurityKeyRequest {
        switch self {
        case .touch(let request), .pin(let request, _): request
        }
    }
}

extension SecurityKeyRequest {
    /// Where the key is used, in a line: whose sign-in, or that a key is being made.
    var purposeText: String {
        switch purpose {
        case .generate:
            return "To make a new key on it."
        case .signIn:
            let user = username.map { "\(UntrustedText.singleLine($0, limit: 60))@" } ?? ""
            let where_ = host.map { UntrustedText.singleLine($0, limit: 120) } ?? "the server"
            let port = self.port.map { $0 == 22 ? "" : ":\($0)" } ?? ""
            if let jumpIndex {
                return "To sign in to jump host \(jumpIndex + 1), \(user)\(where_)\(port)."
            }
            return "To sign in to \(user)\(where_)\(port)."
        }
    }
}

/// Tells the user to touch their FIDO2 security key, and asks for its PIN. One for the
/// app, registered with the core at startup. The PIN goes straight back to the core and
/// is never kept or logged.
@MainActor
@Observable
final class SecurityKeyPrompts {
    private(set) var current: SecurityKeyPrompt?
    /// Cancel while a touch is awaited: the app stops the connections that are signing in,
    /// which ends the wait.
    @ObservationIgnored var onCancelTouch: (() -> Void)?
    @ObservationIgnored private var pinReply: CheckedContinuation<String?, Never>?
    /// What the core calls, on its own threads.
    @ObservationIgnored private(set) var bridge: SecurityKeyBridge!

    init() {
        bridge = SecurityKeyBridge(owner: self)
    }

    /// Whether this build can use security keys at all.
    nonisolated static var supported: Bool { securityKeysSupported() }

    func touchNeeded(_ request: SecurityKeyRequest) {
        // A PIN prompt on screen stays: the touch comes after it.
        if case .pin = current { return }
        current = .touch(request)
    }

    func touchFinished() {
        if case .touch = current { current = nil }
    }

    /// Asks for the PIN. Nil means cancelled. A second ask cancels the first.
    func askPin(_ request: SecurityKeyRequest, retry: Bool) async -> String? {
        answerPin(nil)
        return await withCheckedContinuation { continuation in
            pinReply = continuation
            current = .pin(request, retry: retry)
        }
    }

    func answerPin(_ pin: String?) {
        guard let reply = pinReply else { return }
        pinReply = nil
        if case .pin = current { current = nil }
        reply.resume(returning: pin.flatMap { $0.isEmpty ? nil : $0 })
    }

    /// Cancel on the prompt.
    func cancel() {
        switch current {
        case .pin:
            answerPin(nil)
        case .touch:
            current = nil
            onCancelTouch?()
        case nil:
            break
        }
    }
}

/// The core's `SecurityKeyPrompter`. Its calls arrive on core threads and go to the main
/// actor in order.
final class SecurityKeyBridge: SecurityKeyPrompter, @unchecked Sendable {
    private weak var owner: SecurityKeyPrompts?

    init(owner: SecurityKeyPrompts) {
        self.owner = owner
    }

    func onTouchNeeded(request: SecurityKeyRequest) {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.owner?.touchNeeded(request) }
        }
    }

    func onTouchFinished() {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.owner?.touchFinished() }
        }
    }

    func requestPin(request: SecurityKeyRequest, retry: Bool) async -> String? {
        guard let owner else { return nil }
        return await withTaskCancellationHandler {
            await owner.askPin(request, retry: retry)
        } onCancel: {
            Task { @MainActor in owner.answerPin(nil) }
        }
    }
}

extension ConnectionPool {
    /// Stops every connection that is still signing in.
    func cancelConnecting() {
        for connection in connections.values where connection.state == .connecting {
            connection.cancel()
        }
    }
}

@MainActor
extension VaultModel {
    /// Makes a key on the plugged-in FIDO2 token. The token asks for a touch, and its PIN
    /// if it has one, through the app's `SecurityKeyPrompts`.
    @discardableResult
    func generateSecurityKey(label: String, type: SecurityKeyType, requirePin: Bool) async throws -> String {
        guard let core else { throw CoreError.NotInitialized }
        let id = try await core.generateSecurityKey(label: label, keyType: type, requirePin: requirePin)
        try reload()
        onLocalChange?()
        return id
    }
}

extension SecurityKeyType {
    var title: String {
        switch self {
        case .ed25519: "Ed25519-SK"
        case .ecdsaP256: "ECDSA-SK"
        }
    }

    var note: String {
        switch self {
        case .ed25519: "Most keys made since 2020 support it."
        case .ecdsaP256: "Every FIDO2 key supports it."
        }
    }
}
