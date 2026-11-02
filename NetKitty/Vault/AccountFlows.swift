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

/// Every call that issues credentials, in one place. Register, recovery and a change of
/// password all run the same way: prepare, show what was issued, have the user confirm they
/// saved it, then commit, so that nobody ends up with an account whose credentials they
/// never saw.
///
/// Today's core commits inside `prepare`. The flows and screens below already run in the
/// order the two-phase core needs, so moving to it only changes this type.
struct CredentialCalls {
    let core: NetKittyCore

    func prepareRegistration(
        email: String, password: String, security: AccountSecurity, inviteCode: String?
    ) async throws -> IssuedCredentials {
        try await core.register(
            email: email, password: password, security: security, inviteCode: inviteCode
        )
    }

    func commitRegistration() async throws {}

    func prepareRecovery(
        _ recovery: PendingRecovery, newPassword: String, security: AccountSecurity
    ) async throws -> IssuedCredentials {
        try await core.completeRecovery(
            recovery: recovery, newPassword: newPassword, security: security
        )
    }

    func commitRecovery(_ recovery: PendingRecovery) async throws {}

    /// Returns a new secret key to show, if the change of mode made one.
    func preparePasswordChange(
        current: String, new: String, security: AccountSecurity
    ) async throws -> String? {
        try await core.changePassword(
            currentPassword: current, newPassword: new, security: security
        )
    }

    func commitPasswordChange() async throws {}
}

/// The password rules every credential flow shares.
@MainActor
protocol NewPasswordForm: AnyObject {
    var newPassword: String { get }
    var confirmPassword: String { get }
}

extension NewPasswordForm {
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
}

/// Creating an account.
@MainActor
@Observable
final class RegisterFlow: NewPasswordForm {
    enum Step: Equatable {
        case details
        case saveCredentials
        /// The address has to be confirmed before this device can sign in.
        case verifyEmail
        case finished
    }

    var email = ""
    var newPassword = ""
    var confirmPassword = ""
    var security: AccountSecurity = .password
    var inviteCode = ""
    var savedConfirmed = false
    var verificationToken = ""
    private(set) var step: Step = .details
    private(set) var isWorking = false
    private(set) var issued: IssuedSecrets?
    var error: String?
    var needsVaultRemoval = false

    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private var verificationPending = false

    init(app: AppModel) {
        self.app = app
    }

    var canSubmit: Bool { !email.isEmpty && canSetPassword }

    func prepare() async {
        guard let core = app.core else { return }
        isWorking = true
        defer { isWorking = false }
        error = nil
        do {
            let credentials = try await CredentialCalls(core: core).prepareRegistration(
                email: email, password: newPassword, security: security,
                inviteCode: inviteCode.isEmpty ? nil : inviteCode
            )
            verificationPending = credentials.verificationPending
            issued = IssuedSecrets(
                recoveryCode: credentials.recoveryCode, secretKey: credentials.secretKey
            )
            step = .saveCredentials
        } catch CoreError.LocalVaultExists {
            needsVaultRemoval = true
        } catch {
            self.error = error.displayMessage
        }
    }

    func removeVaultAndPrepare() async {
        do {
            try await app.removeVaultFromDevice()
            await prepare()
        } catch {
            self.error = error.displayMessage
        }
    }

    func commit() async {
        guard let core = app.core, savedConfirmed else { return }
        isWorking = true
        defer { isWorking = false }
        error = nil
        do {
            try await CredentialCalls(core: core).commitRegistration()
            issued = nil
            if verificationPending {
                step = .verifyEmail
            } else {
                newPassword = ""
                confirmPassword = ""
                step = .finished
                await app.didUnlock()
            }
        } catch {
            self.error = error.displayMessage
        }
    }

    func verify() async {
        guard let core = app.core else { return }
        isWorking = true
        defer { isWorking = false }
        error = nil
        do {
            try await core.verifyEmail(token: verificationToken)
            try await app.signIn(email: email, password: newPassword, secretKey: nil)
            newPassword = ""
            confirmPassword = ""
            step = .finished
        } catch {
            self.error = error.displayMessage
        }
    }
}

/// Changing the password. The credentials step only appears if the change issued a key.
@MainActor
@Observable
final class ChangePasswordFlow: NewPasswordForm {
    enum Step: Equatable {
        case details
        case saveCredentials
        case finished
    }

    var currentPassword = ""
    var newPassword = ""
    var confirmPassword = ""
    var security: AccountSecurity = .password
    var savedConfirmed = false
    private(set) var step: Step = .details
    private(set) var isWorking = false
    private(set) var issued: IssuedSecrets?
    var error: String?

    @ObservationIgnored private let app: AppModel

    init(app: AppModel) {
        self.app = app
    }

    var canSubmit: Bool { !currentPassword.isEmpty && canSetPassword }

    func prepare() async {
        guard let core = app.core else { return }
        isWorking = true
        defer { isWorking = false }
        error = nil
        do {
            let secretKey = try await CredentialCalls(core: core).preparePasswordChange(
                current: currentPassword, new: newPassword, security: security
            )
            currentPassword = ""
            newPassword = ""
            confirmPassword = ""
            if let secretKey {
                issued = IssuedSecrets(recoveryCode: nil, secretKey: secretKey)
                step = .saveCredentials
            } else {
                try await CredentialCalls(core: core).commitPasswordChange()
                step = .finished
            }
        } catch {
            self.error = error.displayMessage
        }
    }

    func commit() async {
        guard let core = app.core, savedConfirmed else { return }
        isWorking = true
        defer { isWorking = false }
        error = nil
        do {
            try await CredentialCalls(core: core).commitPasswordChange()
            issued = nil
            step = .finished
        } catch {
            self.error = error.displayMessage
        }
    }
}

/// Recovery: the code, the new password, the new credentials, and only then the commit.
@MainActor
@Observable
final class RecoveryFlow: NewPasswordForm {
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
            let credentials = try await CredentialCalls(core: core).prepareRecovery(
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
            try await CredentialCalls(core: core).commitRecovery(recovery)
            issued = nil
            step = .finished
            await app.didUnlock()
        } catch {
            self.error = error.displayMessage
        }
    }
}
