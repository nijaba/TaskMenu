import Foundation
import Observation

/// One Google account as the UI shows it.
struct AccountSummary: Equatable, Sendable, Identifiable {
    /// The stable Google account ID, or `pendingID` for a sign-in whose ID
    /// is not known yet.
    let id: String
    let email: String?
    let isDefault: Bool
    let needsSignIn: Bool
    /// The account's short name and color; shown only with two or more
    /// accounts.
    var shortName: String? = nil
    var colorHex: String? = nil
    var iconName: String? = nil

    /// The short name, else the email.
    var displayName: String {
        shortName ?? email ?? "Google Account"
    }

    static let pendingID = ""
}

/// One signed-in Google account: its sign-in and its Tasks client.
@MainActor
@Observable
final class GoogleAccountSession {
    let api: any TasksAPIProtocol
    let auth: GoogleAuthService?
    private let fixedAccountID: String?
    private let fixedEmail: String?
    /// The account's sign-in expired or was revoked; its lists are hidden
    /// until it signs in again.
    var needsSignIn: Bool

    init(auth: GoogleAuthService, api: (any TasksAPIProtocol)? = nil) {
        self.auth = auth
        self.api = api ?? GoogleTasksAPI(authService: auth)
        self.fixedAccountID = nil
        self.fixedEmail = nil
        self.needsSignIn = !auth.isSignedIn
    }

    /// A session without a Google sign-in: tests, the testing window.
    init(accountID: String?, email: String?, api: any TasksAPIProtocol, needsSignIn: Bool = false) {
        self.auth = nil
        self.api = api
        self.fixedAccountID = accountID
        self.fixedEmail = email
        self.needsSignIn = needsSignIn
    }

    var accountID: String? {
        auth?.accountID ?? fixedAccountID
    }

    var email: String? {
        auth?.accountProfile?.displayEmail ?? fixedEmail
    }
}

/// Stored accounts besides the one `AppState` starts with, and adding,
/// removing and ordering them.
@MainActor
protocol GoogleAccountProviding: AnyObject {
    /// Account IDs in the user's order.
    var accountOrder: [String] { get }
    var defaultAccountID: String? { get }
    /// A session for every stored account except `accountID`, in order.
    func storedSessions(excluding accountID: String?) -> [GoogleAccountSession]
    /// Runs Google's account chooser and returns the signed-in account.
    func signInAccount() async throws -> GoogleAccountSession
    /// Signs out and revokes one account; `false` when revocation failed.
    func removeAccount(_ session: GoogleAccountSession) async -> Bool
    func saveOrder(_ accountIDs: [String])
    func setDefaultAccount(_ accountID: String)
    /// After a restart, iOS can launch the app in the background before the
    /// first unlock. The sign-ins can't be read then, which does not mean that
    /// there are none.
    var isKeychainLocked: Bool { get }
}

extension GoogleAccountProviding {
    var isKeychainLocked: Bool { false }
}

enum GoogleAccountError: LocalizedError, Equatable {
    /// Google did not say which account signed in.
    case accountNotIdentified
    /// The current sign-in has not been tied to its account yet.
    case accountNotReady

    var errorDescription: String? {
        switch self {
        case .accountNotIdentified:
            return "Google didn't say which account signed in. Please try again."
        case .accountNotReady:
            return "TaskMenu is still setting up this account. Try again in a moment."
        }
    }
}
