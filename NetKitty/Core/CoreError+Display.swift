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

extension Error {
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
            if code == "rate_limited", let retryAfter {
                return "Too many attempts. Try again in \(retryAfter) seconds."
            }
            if code == "registration_closed" {
                return "This server is not accepting new accounts."
            }
            return "The server said: \(message) (\(code), \(status))"
        case .Protocol(let reason): return "The server broke the protocol: \(reason)."
        case .ReadOnly: return "This item is read-only until NetKitty is updated."
        case .NotFound: return "That item no longer exists."
        case .InvalidInput(let reason): return "That is not valid: \(reason)."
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
