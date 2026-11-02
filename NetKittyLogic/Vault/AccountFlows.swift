import Foundation
import Observation

/// The account address. The server takes only a plain `local@domain`, and refusing anything
/// else here saves a round trip and says why. It trims, as the server does.
enum AccountEmail {
    private static let refused = CharacterSet.whitespacesAndNewlines
        .union(.controlCharacters)
        .union(CharacterSet(charactersIn: "<>\"()[],;:\\"))

    static func cleaned(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isPlain(_ text: String) -> Bool {
        let email = cleaned(text)
        guard email.utf8.count <= 254, email.rangeOfCharacter(from: refused) == nil else {
            return false
        }
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && !parts[1].isEmpty
    }

    /// Why a typed address won't do, or nil when it will or nothing has been typed yet.
    static func problem(with text: String) -> String? {
        cleaned(text).isEmpty || isPlain(text) ? nil : "Enter a plain address, like name@example.com."
    }
}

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
    /// The outcome is unknown. Send the same object again, and never prepare a new one: that
    /// would throw away the credentials the user just saved.
    case retry
    /// A rate limit. The same object goes again in a moment, and nothing went wrong.
    case busy(retryAfter: UInt64?)
    /// It may have landed, and sending it again can't tell. Only signing in with the saved
    /// credentials can.
    case signInToCheck
    /// Nothing changed, so what the user saved is no use.
    case startOver(String)

    init(_ error: Error) {
        switch error {
        case CoreError.CredentialChangeUnknown(let mayRetry):
            self = mayRetry ? .retry : .signInToCheck
        case _ where error.isRateLimited:
            self = .busy(retryAfter: error.retryAfterSeconds)
        default:
            self = .startOver(error.displayMessage)
        }
    }

    /// The screen this leads to, or nil when the flow starts over.
    var step: CommitStep? {
        switch self {
        case .retry: .retryCommit
        case .busy(let retryAfter): .waitAndRetry(retryAfter: retryAfter)
        case .signInToCheck: .checkBySigningIn
        case .startOver: nil
        }
    }

    /// True while the same pending object can still be sent.
    var keepsPending: Bool {
        switch self {
        case .retry, .busy: true
        case .signInToCheck, .startOver: false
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
    /// The server asked to wait. The same object goes again when the user is ready.
    case waitAndRetry(retryAfter: UInt64?)
    /// The outcome is unknown, and only signing in can settle it.
    case checkBySigningIn
}

/// A flow in progress. It lives in `AppModel` rather than in a view, because a pending object
/// exists only in memory, and an auto-lock must not throw it away with the screen.
@MainActor
enum CredentialFlow: Identifiable {
    case signIn
    /// Signing in to find out whether a change landed. Being refused means it did not.
    case confirmChange(needsSecretKey: Bool)
    case register(RegisterFlow)
    case recover(RecoveryFlow)
    case changePassword(ChangePasswordFlow)

    nonisolated var id: String {
        switch self {
        case .signIn: "signIn"
        case .confirmChange: "confirmChange"
        case .register: "register"
        case .recover: "recover"
        case .changePassword: "changePassword"
        }
    }

    /// True while quitting would lose something that exists nowhere else.
    var holdsPendingChange: Bool {
        switch self {
        case .signIn, .confirmChange: false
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
    /// Nil until the user picks: the two modes are a real trade-off, so neither is a default.
    var security: AccountSecurity?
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
    /// `prepareRegistration` makes a vault on a device with none. Walking away has to take
    /// it back, or it would stand in the way of signing in to an existing account.
    @ObservationIgnored private var madeVault = false

    init(app: AppModel) {
        self.app = app
    }

    var canSubmit: Bool { AccountEmail.isPlain(email) && security != nil && canSetPassword }

    var commitStep: CommitStep? {
        if case .commit(let step) = step { return step }
        return nil
    }

    func prepare() async {
        guard let core = app.core, let security else { return }
        isWorking = true
        defer { isWorking = false }
        error = nil
        let hadVault = (try? core.status().hasVault) ?? true
        defer {
            if !hadVault, (try? core.status().hasVault) == true { madeVault = true }
        }
        do {
            let pending = try await core.prepareRegistration(
                email: AccountEmail.cleaned(email), password: newPassword, security: security,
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
            madeVault = false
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
        if !failure.keepsPending { pending = nil }
        if let next = failure.step {
            // From here the vault may belong to an account that exists.
            madeVault = false
            step = .commit(next)
        } else if case .startOver(let message) = failure {
            issued = nil
            savedConfirmed = false
            step = .details
            error = message + " Nothing changed. Please start again."
        }
    }

    /// Stops sending, when the user would rather find out by signing in later.
    func stopTrying() {
        pending = nil
        step = .commit(.checkBySigningIn)
    }

    /// The user walked away before anything reached the server.
    func abandon() async {
        pending = nil
        guard madeVault else { return }
        madeVault = false
        try? await app.removeVaultFromDevice()
    }

    /// The user left the email step. The account exists, so the app moves on without it.
    func leaveVerification() async {
        newPassword = ""
        confirmPassword = ""
        await app.didUnlock()
    }

    func verify() async {
        guard let core = app.core else { return }
        isWorking = true
        defer { isWorking = false }
        error = nil
        do {
            try await core.verifyEmail(token: verificationToken)
        } catch {
            self.error = error.displayMessage
            return
        }
        do {
            try await app.signIn(
                email: AccountEmail.cleaned(email), password: newPassword, secretKey: nil
            )
            newPassword = ""
            confirmPassword = ""
            step = .finished
        } catch CoreError.SecretKeyRequired {
            // This Mac couldn't keep the key, so signing in has to ask for it.
            newPassword = ""
            confirmPassword = ""
            app.credentialFlow = .confirmChange(needsSecretKey: true)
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
    /// Nil until the user picks. The core does not say which mode an account is in, and a
    /// preselected one would quietly move a secret key account to password only.
    var security: AccountSecurity?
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

    var canSubmit: Bool { !currentPassword.isEmpty && security != nil && canSetPassword }

    var commitStep: CommitStep? {
        if case .commit(let step) = step { return step }
        return nil
    }

    func prepare() async {
        guard let core = app.core, let security else { return }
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
            let failure = CommitFailure(error)
            if !failure.keepsPending { self.pending = nil }
            if let next = failure.step {
                step = .commit(next)
            } else if case .startOver(let message) = failure {
                issued = nil
                savedConfirmed = false
                step = .details
                self.error = message + " Your password has not changed."
            }
        }
    }

    func stopTrying() {
        pending = nil
        step = .commit(.checkBySigningIn)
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
    /// Nil until the user picks, for the same reason as in `ChangePasswordFlow`.
    var security: AccountSecurity?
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

    var canChoosePassword: Bool { security != nil && canSetPassword }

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
            recovery = try await core.beginRecovery(
                email: AccountEmail.cleaned(email), recoveryCode: recoveryCode
            )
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
        guard let core = app.core, let recovery, let security else { return }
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
            let failure = CommitFailure(error)
            if !failure.keepsPending { self.recovery = nil }
            if let next = failure.step {
                step = .commit(next)
            } else if case .startOver(let message) = failure {
                issued = nil
                savedConfirmed = false
                step = .code
                self.error = message + " Nothing changed. Please start again."
            }
        }
    }

    func stopTrying() {
        recovery = nil
        step = .commit(.checkBySigningIn)
    }
}
