import Foundation
import Observation

enum PasswordRules {
    /// Why a new password is refused, or nil when it is fine.
    static func problem(with password: String) -> String? {
        guard !password.isEmpty else { return nil }
        do {
            try checkNewPassword(password: password)
            return nil
        } catch CoreError.WeakPassword(let reason) {
            return reason
        } catch {
            return error.displayMessage
        }
    }
}

/// The server URL field, used by first run and by Settings.
@MainActor
@Observable
final class ServerForm {
    var url: String
    var allowInsecure: Bool
    private(set) var info: ServerInfo?
    private(set) var error: String?
    private(set) var isChecking = false

    init(url: String, allowInsecure: Bool) {
        self.url = url
        self.allowInsecure = allowInsecure
    }

    var trimmedUrl: String { url.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Confirms the URL is a compatible server, and makes it the one the core uses.
    @discardableResult
    func apply(to app: AppModel) async -> Bool {
        isChecking = true
        defer { isChecking = false }
        error = nil
        info = nil
        do {
            info = try await app.setServer(url: trimmedUrl, allowInsecure: allowInsecure)
            return true
        } catch {
            self.error = error.displayMessage
            return false
        }
    }

    /// Reads the server's rules without changing anything.
    func check() async {
        isChecking = true
        defer { isChecking = false }
        error = nil
        do {
            info = try await validateServer(url: trimmedUrl, allowInsecure: allowInsecure)
        } catch {
            info = nil
            self.error = error.displayMessage
        }
    }
}

/// Talks to the core's recovery. Everything that depends on the core's current shape is in
/// this one type.
struct RecoveryCommit {
    let core: NetKittyCore

    /// Produces the new credentials to show. Today's core commits on the server in this
    /// same call. The screens already run in the order the two-phase core needs, so moving
    /// to `prepareRecovery` and `completeRecovery` only changes this type.
    func prepare(
        _ recovery: PendingRecovery, newPassword: String, security: AccountSecurity
    ) async throws -> IssuedCredentials {
        try await core.completeRecovery(
            recovery: recovery, newPassword: newPassword, security: security
        )
    }

    func commit(_ recovery: PendingRecovery) async throws {}
}

/// Recovery, one step at a time: the code, the new password, the new credentials, and only
/// then the commit, so that nobody ends up with an account whose credentials they never saw.
@MainActor
@Observable
final class RecoveryFlow {
    enum Step: Equatable {
        case code
        case newPassword
        case saveCredentials
        case finished
    }

    var email = ""
    var recoveryCode = ""
    var newPassword = ""
    var confirmPassword = ""
    var security: AccountSecurity = .password
    var savedConfirmed = false
    private(set) var step: Step = .code
    private(set) var isWorking = false
    var error: String?
    /// The device's vault belongs to someone else, and the user has to decide about it.
    var needsVaultRemoval = false
    private(set) var issued: IssuedSecrets?

    @ObservationIgnored private var recovery: PendingRecovery?
    @ObservationIgnored private let app: AppModel

    init(app: AppModel) {
        self.app = app
    }

    var codeIsValid: Bool { isValidRecoveryCode(text: recoveryCode) }

    var passwordProblem: String? {
        if let problem = PasswordRules.problem(with: newPassword) { return problem }
        if !confirmPassword.isEmpty, confirmPassword != newPassword {
            return "The passwords do not match."
        }
        return nil
    }

    var canSetPassword: Bool {
        !newPassword.isEmpty && newPassword == confirmPassword && passwordProblem == nil
    }

    func begin() async {
        guard let core = app.core else { return }
        isWorking = true
        defer { isWorking = false }
        error = nil
        do {
            recovery = try await core.beginRecovery(email: email, recoveryCode: recoveryCode)
            recoveryCode = ""
            step = .newPassword
        } catch CoreError.LocalVaultExists {
            needsVaultRemoval = true
        } catch {
            self.error = error.displayMessage
        }
    }

    func removeVaultAndBegin() async {
        do {
            try await app.removeVaultFromDevice()
            await begin()
        } catch {
            self.error = error.displayMessage
        }
    }

    func prepare() async {
        guard let core = app.core, let recovery else { return }
        isWorking = true
        defer { isWorking = false }
        error = nil
        do {
            let credentials = try await RecoveryCommit(core: core).prepare(
                recovery, newPassword: newPassword, security: security
            )
            issued = IssuedSecrets(
                recoveryCode: credentials.recoveryCode, secretKey: credentials.secretKey
            )
            newPassword = ""
            confirmPassword = ""
            step = .saveCredentials
        } catch {
            self.error = error.displayMessage
        }
    }

    func commit() async {
        guard let core = app.core, let recovery, savedConfirmed else { return }
        isWorking = true
        defer { isWorking = false }
        error = nil
        do {
            try await RecoveryCommit(core: core).commit(recovery)
            issued = nil
            step = .finished
            await app.didUnlock()
        } catch {
            self.error = error.displayMessage
        }
    }
}
