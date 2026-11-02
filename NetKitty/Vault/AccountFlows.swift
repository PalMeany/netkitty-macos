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

/// What to do after a `complete…` call fails. Pending objects hold the exact bytes for the
/// server, so whether the same object may be sent again is the whole question.
enum CommitFailure: Equatable {
    /// The outcome is unknown, or the server is busy. Send the same object again, and never
    /// prepare a new one: that would throw away the credentials the user just saved.
    case retry
    /// It may have landed, and sending it again can't tell. Only signing in with the saved
    /// credentials can.
    case signInToCheck
    /// Nothing changed, so what the user saved is no use.
    case startOver(String)

    init(_ error: Error) {
        switch error {
        case CoreError.CredentialChangeUnknown(let mayRetry):
            self = mayRetry ? .retry : .signInToCheck
        case CoreError.Server(429, _, _, _):
            self = .retry
        default:
            self = .startOver(error.displayMessage)
        }
    }
}

/// The in-force notice for `CredentialsCommitted.secretStoreFailure`. The change happened,
/// so this is not a failure of it.
func secretStoreNotice(_ failure: String?) -> String? {
    guard failure != nil else { return nil }
    return "Your change is in force, but this Mac couldn’t store the secret key. The next "
        + "time you sign in here, NetKitty will ask for the key you saved."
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

/// The steps each credential flow has after its details: show, confirm, commit, and what
/// happens if the commit can't be confirmed.
enum CommitStep: Equatable {
    case saveCredentials
    /// The outcome is unknown, and the same object can be sent again.
    case retryCommit
    /// The outcome is unknown, and only signing in can settle it.
    case checkBySigningIn
}

/// A flow in progress. It lives in `AppModel` rather than in a view, because a pending object
/// exists only in memory, and an auto-lock must not throw it away with the screen.
@MainActor
enum CredentialFlow: Identifiable {
    case signIn
    case register(RegisterFlow)
    case recover(RecoveryFlow)
    case changePassword(ChangePasswordFlow)

    var id: String {
        switch self {
        case .signIn: "signIn"
        case .register: "register"
        case .recover: "recover"
        case .changePassword: "changePassword"
        }
    }

    /// True while quitting would lose something that exists nowhere else.
    var holdsPendingChange: Bool {
        switch self {
        case .signIn: false
        case .register(let flow): flow.commitStep != nil
        case .recover(let flow): flow.commitStep != nil
        case .changePassword(let flow): flow.commitStep != nil
        }
    }
}

/// Creating an account.
@MainActor
@Observable
final class RegisterFlow: NewPasswordForm {
    enum Step: Equatable {
        case details
        case commit(CommitStep)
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
    private(set) var notice: String?
    var error: String?
    var needsVaultRemoval = false

    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private var pending: PendingRegistration?

    init(app: AppModel) {
        self.app = app
    }

    var canSubmit: Bool { !email.isEmpty && canSetPassword }

    var commitStep: CommitStep? {
        if case .commit(let step) = step { return step }
        return nil
    }

    func prepare() async {
        guard let core = app.core else { return }
        isWorking = true
        defer { isWorking = false }
        error = nil
        do {
            let pending = try await core.prepareRegistration(
                email: email, password: newPassword, security: security,
                inviteCode: inviteCode.isEmpty ? nil : inviteCode
            )
            self.pending = pending
            issued = pending.credentials().map {
                IssuedSecrets(recoveryCode: $0.recoveryCode, secretKey: $0.secretKey)
            }
            step = .commit(.saveCredentials)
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

    /// Commits, the first time and on every retry, with the same object.
    func commit() async {
        guard let core = app.core, let pending, savedConfirmed else { return }
        isWorking = true
        defer { isWorking = false }
        error = nil
        do {
            let committed = try await core.completeRegistration(pending: pending)
            self.pending = nil
            issued = nil
            notice = secretStoreNotice(committed.secretStoreFailure)
            if committed.verificationPending {
                step = .verifyEmail
            } else {
                newPassword = ""
                confirmPassword = ""
                step = .finished
                await app.didUnlock()
            }
        } catch {
            handle(CommitFailure(error))
        }
    }

    private func handle(_ failure: CommitFailure) {
        switch failure {
        case .retry:
            step = .commit(.retryCommit)
        case .signInToCheck:
            pending = nil
            step = .commit(.checkBySigningIn)
        case .startOver(let message):
            pending = nil
            issued = nil
            savedConfirmed = false
            step = .details
            error = message + " Nothing changed. Please start again."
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

/// Changing the password. The saved-credentials step appears only if the change issued a
/// new secret key. Without one there is nothing to show, so it commits straight away.
@MainActor
@Observable
final class ChangePasswordFlow: NewPasswordForm {
    enum Step: Equatable {
        case details
        case commit(CommitStep)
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
    private(set) var notice: String?
    var error: String?

    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private var pending: PendingPasswordChange?

    init(app: AppModel) {
        self.app = app
    }

    var canSubmit: Bool { !currentPassword.isEmpty && canSetPassword }

    var commitStep: CommitStep? {
        if case .commit(let step) = step { return step }
        return nil
    }

    func prepare() async {
        guard let core = app.core else { return }
        isWorking = true
        error = nil
        do {
            let pending = try await core.preparePasswordChange(
                currentPassword: currentPassword, newPassword: newPassword, security: security
            )
            self.pending = pending
            currentPassword = ""
            newPassword = ""
            confirmPassword = ""
            isWorking = false
            if let secretKey = pending.newSecretKey() {
                issued = IssuedSecrets(recoveryCode: nil, secretKey: secretKey)
                step = .commit(.saveCredentials)
            } else {
                savedConfirmed = true
                await commit()
            }
        } catch {
            isWorking = false
            self.error = error.displayMessage
        }
    }

    func commit() async {
        guard let core = app.core, let pending, savedConfirmed else { return }
        isWorking = true
        defer { isWorking = false }
        error = nil
        do {
            let committed = try await core.completePasswordChange(pending: pending)
            self.pending = nil
            issued = nil
            notice = secretStoreNotice(committed.secretStoreFailure)
            step = .finished
        } catch {
            switch CommitFailure(error) {
            case .retry:
                step = .commit(.retryCommit)
            case .signInToCheck:
                self.pending = nil
                step = .commit(.checkBySigningIn)
            case .startOver(let message):
                self.pending = nil
                issued = nil
                savedConfirmed = false
                step = .details
                self.error = message + " Your password has not changed."
            }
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
        case commit(CommitStep)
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
    private(set) var notice: String?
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

    var commitStep: CommitStep? {
        if case .commit(let step) = step { return step }
        return nil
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
            let credentials = try await core.prepareRecovery(
                recovery: recovery, newPassword: newPassword, security: security
            )
            issued = IssuedSecrets(
                recoveryCode: credentials.recoveryCode, secretKey: credentials.secretKey
            )
            newPassword = ""
            confirmPassword = ""
            step = .commit(.saveCredentials)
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
            let committed = try await core.completeRecovery(recovery: recovery)
            self.recovery = nil
            issued = nil
            notice = secretStoreNotice(committed.secretStoreFailure)
            step = .finished
            await app.didUnlock()
        } catch {
            switch CommitFailure(error) {
            case .retry:
                step = .commit(.retryCommit)
            case .signInToCheck:
                self.recovery = nil
                step = .commit(.checkBySigningIn)
            case .startOver(let message):
                self.recovery = nil
                issued = nil
                savedConfirmed = false
                step = .code
                self.error = message + " Nothing changed. Please start again."
            }
        }
    }
}
