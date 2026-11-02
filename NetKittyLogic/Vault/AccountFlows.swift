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

/// What to say after `detachFromServer`, when what the user wanted was to sign in or recover.
enum VaultDetached {
    static let message =
        "The vault stays on this Mac, and it no longer belongs to the old account. Signing in to "
        + "an existing account or recovering one is still refused while it’s here, because vaults "
        + "can’t merge. You can create a new account with it."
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

/// Sorts failures for one flow. It remembers what an earlier failure proved, so that a later
/// refusal can't be read as "nothing changed" when the change may have landed.
struct CommitTracker {
    private var mayHaveLanded = false
    private var pendingWasEmptied = false

    /// A lock empties the pending object, so nothing can be sent again after one.
    mutating func noteLock() {
        pendingWasEmptied = true
    }

    mutating func judge(_ error: Error) -> CommitFailure {
        let failure = CommitFailure(error)
        if case .retry = failure { mayHaveLanded = true }
        if pendingWasEmptied, failure.keepsPending { return .signInToCheck }
        if mayHaveLanded, case .startOver = failure { return .signInToCheck }
        return failure
    }
}

/// What a lock leaves of a flow. The core empties pending objects on lock, so a flow can't go
/// on from where it was, and it must not fail silently when the user comes back.
enum LockOutcome {
    case untouched
    /// Nothing was sent, so what the user saved is no use.
    case startOver
    /// It may have been sent, and only signing in with what they saved can tell.
    case signInToCheck

    init(_ step: CommitStep?) {
        switch step {
        case nil, .checkBySigningIn: self = .untouched
        case .saveCredentials: self = .startOver
        case .retryCommit, .waitAndRetry: self = .signInToCheck
        }
    }

    static let startOverMessage =
        "NetKitty locked before this was sent, so nothing changed, and what you saved won’t work. "
        + "Please start again."
    static let signInMessage =
        "NetKitty locked before this could be confirmed, and it can’t send it again."
}

/// Why the core refused to prepare over an earlier change of the same kind. New secrets over a
/// change that may have landed would leave the user holding the wrong ones.
enum UndecidedChange {
    static let message =
        "An earlier change is still waiting for an answer from the server, and what you saved "
        + "for it may be in force. Go back to it and try again, or stop trying and sign in with "
        + "what you saved. Locking NetKitty also ends it."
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

    /// True while a lock would cost the user this flow's progress.
    var wouldLoseWorkOnLock: Bool {
        if case .recover(let flow) = self, flow.step == .newPassword { return true }
        return holdsPendingChange
    }

    func vaultLocked() {
        switch self {
        case .signIn, .confirmChange: break
        case .register(let flow): flow.vaultLocked()
        case .recover(let flow): flow.vaultLocked()
        case .changePassword(let flow): flow.vaultLocked()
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
        /// The address is confirmed, and this device was never given the key.
        case enterSecretKey
        case finished
    }

    /// Before the user saves what was issued: the key comes back into it.
    static let secretKeyNote =
        "If this server asks you to confirm your email, you’ll type the secret key here right "
        + "after, so keep it at hand."
    /// After the commit, while the address is waiting to be confirmed.
    static let verificationSecretKeyNote =
        "After this you’ll type the secret key you saved. NetKitty keeps nothing from a "
        + "registration until the address is confirmed, so this Mac doesn’t have the key."

    var email = ""
    var newPassword = ""
    var confirmPassword = ""
    /// Nil until the user picks: the two modes are a real trade-off, so neither is a default.
    var security: AccountSecurity?
    var inviteCode = ""
    var savedConfirmed = false
    var verificationToken = ""
    var secretKey = ""
    private(set) var step: Step = .details
    private(set) var isWorking = false
    private(set) var issued: IssuedSecrets?
    private(set) var notice: String?
    /// The answer to Resend, which never says whether a mail went out.
    private(set) var resendNotice: String?
    var error: String?
    var needsVaultRemoval = false

    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private var pending: PendingRegistration?
    @ObservationIgnored private var tracker = CommitTracker()
    /// A token works once, so signing in again must not spend it again.
    @ObservationIgnored private var addressConfirmed = false

    init(app: AppModel) {
        self.app = app
    }

    var canSubmit: Bool { AccountEmail.isPlain(email) && security != nil && canSetPassword }

    var usesSecretKey: Bool { security == .passwordAndSecretKey }
    var canFinishWithSecretKey: Bool { isValidSecretKey(text: secretKey) }

    var commitStep: CommitStep? {
        if case .commit(let step) = step { return step }
        return nil
    }

    func prepare() async {
        guard let core = app.core, let security else { return }
        isWorking = true
        defer { isWorking = false }
        error = nil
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
        } catch CoreError.CredentialChangeUnknown {
            self.error = UndecidedChange.message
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

    /// Keeps every item, and registers them under this address instead of the old account.
    func detachAndPrepare() async {
        do {
            try await app.detachFromServer()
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
                // An address someone else holds gets the same answer, so a fresh device stays
                // fresh, and the core stores nothing until the sign-in after verifying.
                app.refresh()
                step = .verifyEmail
            } else {
                newPassword = ""
                confirmPassword = ""
                step = .finished
                await app.didUnlock()
            }
        } catch {
            handle(tracker.judge(error))
        }
    }

    private func handle(_ failure: CommitFailure) {
        if !failure.keepsPending { pending = nil }
        if let next = failure.step {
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

    func vaultLocked() {
        tracker.noteLock()
        // A commit on its way sorts itself out when it returns.
        guard !isWorking else { return }
        switch LockOutcome(commitStep) {
        case .untouched:
            break
        case .startOver:
            pending = nil
            issued = nil
            savedConfirmed = false
            step = .details
            error = LockOutcome.startOverMessage
        case .signInToCheck:
            pending = nil
            step = .commit(.checkBySigningIn)
            error = LockOutcome.signInMessage
        }
    }

    /// Asks for the mail again. The server answers the same whatever it did, so that this
    /// can't be used to find out who has an account, and the words here can't claim more.
    func resendVerification() async {
        guard let core = app.core else { return }
        isWorking = true
        defer { isWorking = false }
        error = nil
        resendNotice = nil
        do {
            try await core.resendVerification(email: AccountEmail.cleaned(email))
            resendNotice = "If this address is still waiting to be confirmed, a new email is on "
                + "its way. It can take a minute."
        } catch {
            self.error = error.displayMessage
        }
    }

    /// The address was wrong or the email never comes. The items stay on this Mac, and the
    /// form comes back to register them under another address.
    func useDifferentAddress() async {
        isWorking = true
        defer { isWorking = false }
        error = nil
        do {
            // Only a vault that was here already joined the account. A fresh device has
            // nothing to leave behind.
            if app.status?.signedIn == true {
                try await app.detachFromServer()
            }
            verificationToken = ""
            resendNotice = nil
            issued = nil
            savedConfirmed = false
            step = .details
        } catch {
            self.error = error.displayMessage
        }
    }

    /// The user left the email step, or the key step after it. Signing in finishes this
    /// later. Until then a fresh device has no vault, and goes back to the welcome screen.
    func leaveVerification() async {
        newPassword = ""
        confirmPassword = ""
        secretKey = ""
        await app.didUnlock()
    }

    func verify() async {
        guard let core = app.core else { return }
        isWorking = true
        defer { isWorking = false }
        error = nil
        if !addressConfirmed {
            do {
                try await core.verifyEmail(token: verificationToken)
                addressConfirmed = true
            } catch {
                self.error = error.displayMessage
                return
            }
        }
        if usesSecretKey {
            step = .enterSecretKey
        } else {
            await signIn(secretKey: nil)
        }
    }

    func finishWithSecretKey() async {
        isWorking = true
        defer { isWorking = false }
        error = nil
        await signIn(secretKey: secretKey)
    }

    /// The first sign-in. This is what stores the account on this Mac, and the first sync
    /// after it is what brings the vault to a fresh device.
    private func signIn(secretKey: String?) async {
        do {
            try await app.signIn(
                email: AccountEmail.cleaned(email), password: newPassword, secretKey: secretKey
            )
            newPassword = ""
            confirmPassword = ""
            self.secretKey = ""
            step = .finished
        } catch CoreError.SecretKeyRequired {
            step = .enterSecretKey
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
    /// Starts on the account's own mode, so that nothing can quietly move a secret key
    /// account to password only. Nil when the device doesn't know, and then the user picks.
    var security: AccountSecurity?
    var savedConfirmed = false
    private(set) var step: Step = .details
    private(set) var isWorking = false
    private(set) var issued: IssuedSecrets?
    private(set) var notice: String?
    var error: String?

    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private var pending: PendingPasswordChange?
    @ObservationIgnored private var tracker = CommitTracker()

    init(app: AppModel) {
        self.app = app
        security = app.status?.security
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
        } catch CoreError.CredentialChangeUnknown {
            isWorking = false
            self.error = UndecidedChange.message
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
            let failure = tracker.judge(error)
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

    func vaultLocked() {
        tracker.noteLock()
        guard !isWorking else { return }
        switch LockOutcome(commitStep) {
        case .untouched:
            break
        case .startOver:
            pending = nil
            issued = nil
            savedConfirmed = false
            step = .details
            error = LockOutcome.startOverMessage
        case .signInToCheck:
            pending = nil
            step = .commit(.checkBySigningIn)
            error = LockOutcome.signInMessage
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
    /// Starts on what this device knows of the account, for the same reason as in
    /// `ChangePasswordFlow`. A device that has never signed in doesn't, so the user picks.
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
    @ObservationIgnored private var tracker = CommitTracker()

    init(app: AppModel) {
        self.app = app
        security = app.status?.security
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
        } catch CoreError.CredentialChangeUnknown {
            self.error = UndecidedChange.message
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

    /// Keeps the vault's items on this Mac, out of the old account. Recovering is still
    /// refused while a vault is here, so this ends the flow rather than continuing it.
    func detach() async {
        do {
            try await app.detachFromServer()
            error = VaultDetached.message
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
            let failure = tracker.judge(error)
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

    func vaultLocked() {
        tracker.noteLock()
        guard !isWorking else { return }
        if step == .newPassword {
            recovery = nil
            step = .code
            error = "NetKitty locked, so recovery has to start again. Nothing changed."
            return
        }
        switch LockOutcome(commitStep) {
        case .untouched:
            break
        case .startOver:
            recovery = nil
            issued = nil
            savedConfirmed = false
            step = .code
            error = LockOutcome.startOverMessage
        case .signInToCheck:
            recovery = nil
            step = .commit(.checkBySigningIn)
            error = LockOutcome.signInMessage
        }
    }
}
