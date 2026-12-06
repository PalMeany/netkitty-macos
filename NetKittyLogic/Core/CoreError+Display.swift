import Foundation

extension SshAuthKind {
    var displayName: String {
        switch self {
        case .publicKey: "SSH key"
        case .password: "password"
        case .keyboardInteractive: "keyboard-interactive"
        }
    }
}

/// Words a failed sign-in. An empty `attempted` means the server offered nothing this
/// identity can use, which is a different problem from a rejected credential.
func authFailureMessage(
    attempted: [SshAuthKind], offered: [SshAuthKind], keyUnusable: Bool
) -> String {
    func list(_ kinds: [SshAuthKind]) -> String {
        ListFormatter.localizedString(byJoining: kinds.map(\.displayName))
    }
    var parts: [String] = []
    if attempted.isEmpty {
        if offered.isEmpty {
            parts.append("The server offered no sign-in method that NetKitty supports.")
        } else {
            parts.append(
                "The server accepts only \(list(offered)), and this identity has nothing for that."
            )
        }
    } else {
        parts.append("The server rejected the \(list(attempted)).")
        let untried = offered.filter { !attempted.contains($0) }
        if !untried.isEmpty {
            parts.append("It would also accept \(list(untried)).")
        }
    }
    if keyUnusable {
        parts.append(
            "The saved SSH key could not be read, so it was skipped. Check its passphrase."
        )
    }
    return parts.joined(separator: " ")
}

/// What a `429 rate_limited` says, wherever it lands. It means "not yet", so it never reads
/// as something having gone wrong.
enum RateLimit {
    private static let lead = "The server is busy."

    static func message(retryAfter: UInt64?) -> String {
        guard let retryAfter, retryAfter > 0 else { return "\(lead) Try again shortly." }
        return "\(lead) Try again in about \(wait(retryAfter))."
    }

    private static func wait(_ seconds: UInt64) -> String {
        if seconds < 90 { return seconds == 1 ? "1 second" : "\(seconds) seconds" }
        let minutes = (seconds + 59) / 60
        return minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }

    /// True for text made by `message`, so that a form can show it calmly.
    static func isMessage(_ text: String) -> Bool {
        text.hasPrefix(lead)
    }
}

extension Error {
    /// True for the server's rate limit.
    var isRateLimited: Bool {
        if case .Server(429, _, _, _)? = self as? CoreError { return true }
        return false
    }

    /// How long the server asked to wait, if it said.
    var retryAfterSeconds: UInt64? {
        if case .Server(_, _, _, let retryAfter)? = self as? CoreError { return retryAfter }
        return nil
    }

    /// True for what the user chose to do, which must not be shown as a failure.
    var isUserChoice: Bool {
        switch self as? CoreError {
        case .AuthCancelled, .Cancelled: true
        default: false
        }
    }

    /// Text for the UI. Nothing from a secret can reach this: core errors never carry one.
    var displayMessage: String {
        guard let error = self as? CoreError else { return localizedDescription }
        switch error {
        case .Locked: return "The vault is locked."
        case .NotInitialized: return "There is no vault on this Mac yet."
        case .NotSignedIn: return "You are not signed in."
        case .SessionExpired: return "Your session has ended. Sign in again."
        case .SecretKeyRequired: return "This account needs its secret key."
        case .WrongCredentials: return "The email, password or secret key is wrong."
        case .WrongRecoveryCode: return "That recovery code is wrong."
        case .CredentialChangeUnknown:
            return "NetKitty couldn’t confirm whether the server made the change."
        case .WeakPassword(let reason): return "That password is too weak: \(reason)."
        case .KdfRejected(let reason):
            return "The server offered unsafe key derivation settings, so NetKitty stopped. "
                + "Your password was not used. Details: \(reason)"
        case .InvalidServerUrl(let reason): return "That server URL is not valid: \(reason)."
        case .NotNetKitty(let reason): return "That is not a compatible NetKitty server: \(reason)."
        case .Network(let reason): return "Could not reach the server: \(reason)."
        case .Server(let status, let code, let message, let retryAfter):
            if status == 429 || code == "rate_limited" {
                return RateLimit.message(retryAfter: retryAfter)
            }
            if code == "registration_closed" {
                return "This server is not accepting new accounts."
            }
            return "The server said: \(message) (\(code), \(status))"
        case .Protocol(let reason): return "The server broke the protocol: \(reason)."
        case .ReadOnly: return "This is read-only: it is in a team vault you can only view, or a newer NetKitty wrote it."
        case .NotFound: return "That item no longer exists."
        case .InvalidInput(let reason): return "That is not valid: \(reason)."
        case .KdfChanged:
            return "The sign-in settings for this account changed. Sign out, then sign in again "
                + "to review that."
        case .LocalVaultExists:
            return "This Mac already has a vault that belongs to another account."
        case .HostKeyChanged(let host, _, _, _): return "The host key for \(host) changed."
        case .HostKeyRejected: return "The host key was not trusted."
        case .AuthFailed(let attempted, let offered, let keyUnusable):
            return authFailureMessage(
                attempted: attempted, offered: offered, keyUnusable: keyUnusable
            )
        case .AuthCancelled: return "Sign-in was cancelled."
        case .InvalidKey: return "The private key is invalid, or the passphrase is wrong."
        case .InvalidCertificate(let reason): return "That certificate can’t be used: \(reason)."
        case .JumpHostFailed(let hop, let host, let port, let reason):
            let place = port == 22 ? host : "\(host):\(port)"
            return "Jump host \(hop + 1) (\(place)) failed: \(reason)."
        case .JumpChainInvalid(let reason): return "The jump host route is not valid: \(reason)."
        case .ProxyFailed(let reason): return "The proxy failed: \(reason)."
        case .SerialFailed(let reason): return "The serial port failed: \(reason)."
        case .MoshFailed(let reason): return "Mosh could not start: \(reason)."
        case .SecurityKeyFailed(let reason): return "The security key failed: \(reason)."
        case .NoIdentity:
            return "This host has no identity, so there is no username to sign in with. "
                + "Choose one in the host's settings, or set a default on its group."
        case .Cancelled: return "Cancelled."
        case .Ssh(let reason): return "SSH error: \(reason)."
        case .SecretStore(let reason): return "Keychain error: \(reason)."
        case .Internal(let reason): return "Internal error: \(reason)."
        }
    }
}
