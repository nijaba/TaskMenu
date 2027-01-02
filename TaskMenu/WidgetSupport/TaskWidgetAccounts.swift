import Foundation

/// One account the widget can be set to: its stable Google account ID and
/// the email shown in the widget's settings. The email is read from the
/// shared Keychain when the settings are shown and never written to the
/// shared snapshot.
struct TaskWidgetAccountEntry: Sendable, Equatable, Identifiable {
    let id: String
    let email: String?
}

/// Which credentials a widget uses.
enum TaskWidgetAccountResolution: Sendable, Equatable {
    case account(String)
    /// The unqualified sign-in, or nothing (signed out).
    case pending
    /// The widget was set to an account TaskMenu no longer has.
    case removed
    /// The list may be of an account that has to sign in again: nobody is
    /// asked, as Google would tell another account that the list is gone.
    case needsSignIn
}

/// The widget's account choices and credentials, read from the shared
/// Keychain's account index. Foundation only, so the logic behind
/// `TaskAccountEntityQuery` and `TaskListWidgetProvider` is testable from
/// the app target.
enum TaskWidgetAccounts {
    /// Names a picked list that is gone from the snapshot while
    /// `mayNeedSignIn(forList:in:keychain:)`, which also takes its title.
    static let signedOutListTitle = "Signed-out list"

    /// Whether a list may be gone from the snapshot because Google refused its
    /// account's sign-in, which takes that account's lists out. Nothing says
    /// whose list it was, so any account without a sign-in counts. One that
    /// can't be read now, as on a locked device, doesn't.
    static func mayNeedSignIn(
        forList listID: String, in snapshot: TaskWidgetSnapshot, keychain: any KeychainServiceProtocol
    ) -> Bool {
        guard !snapshot.lists.contains(where: { $0.id == listID }) else { return false }
        let accountIDs = GoogleAccountKeychain(keychain: keychain).readIndex()?.accountIDs ?? []
        return accountIDs.contains { accountID in
            let key = GoogleAccountKeychain.key(SharedConstants.Keychain.refreshTokenKey, for: .account(accountID))
            do { return try (keychain.readString(key: key) ?? "").isEmpty } catch { return false }
        }
    }

    /// Every account TaskMenu has, in its order.
    static func entries(keychain: any KeychainServiceProtocol) -> [TaskWidgetAccountEntry] {
        let accounts = GoogleAccountKeychain(keychain: keychain)
        guard let index = accounts.readIndex() else { return [] }
        return index.accountIDs.map { TaskWidgetAccountEntry(id: $0, email: accounts.email(of: $0)) }
    }

    /// The default account: what a new widget shows.
    static func defaultEntry(keychain: any KeychainServiceProtocol) -> TaskWidgetAccountEntry? {
        let accounts = GoogleAccountKeychain(keychain: keychain)
        guard let accountID = accounts.readIndex()?.resolvedDefaultAccountID else { return nil }
        return TaskWidgetAccountEntry(id: accountID, email: accounts.email(of: accountID))
    }

    /// The account a widget reads and completes with. A widget saved before
    /// accounts could be chosen has none: it follows its list's account, so
    /// a list of another account keeps loading, else the default account.
    static func resolve(
        configuredAccountID: String?,
        listID: String?,
        snapshot: TaskWidgetSnapshot,
        keychain: any KeychainServiceProtocol
    ) -> TaskWidgetAccountResolution {
        let accounts = GoogleAccountKeychain(keychain: keychain)
        let index = accounts.readIndex()
        if let configuredAccountID {
            return index?.accountIDs.contains(configuredAccountID) == true ? .account(configuredAccountID) : .removed
        }
        if accounts.hasRefreshToken(at: .pending) {
            return .pending
        }
        if let listAccountID = snapshot.lists.first(where: { $0.id == listID })?.accountID,
           index?.accountIDs.contains(listAccountID) == true {
            return .account(listAccountID)
        }
        if let listID, mayNeedSignIn(forList: listID, in: snapshot, keychain: keychain) {
            return .needsSignIn
        }
        if let defaultAccountID = index?.resolvedDefaultAccountID {
            return .account(defaultAccountID)
        }
        return .pending
    }

    /// After Google definitively rejects an account: expire its tokens
    /// (the app then asks it to sign in again) and drop its cached lists.
    /// When no account is left signed in, or the rejected sign-in was not
    /// an account yet, clear the whole widget as before. Returns whether
    /// the shared snapshot changed.
    @discardableResult
    static func handleRejection(
        accountID: String?,
        keychain: any KeychainServiceProtocol,
        store: TaskWidgetSnapshotStore
    ) -> Bool {
        let accounts = GoogleAccountKeychain(keychain: keychain)
        let location = accountID.map(GoogleCredentialLocation.account) ?? accounts.activeLocation()
        guard case .account(let rejectedID) = location else {
            try? accounts.clear(.pending)
            return (try? store.clear()) != nil
        }
        try? accounts.expireTokens(of: rejectedID)
        let index = accounts.readIndex()
        let othersSignedIn = (index?.accountIDs ?? []).contains { other in
            other != rejectedID && accounts.hasRefreshToken(at: .account(other))
        }
        guard othersSignedIn else {
            return (try? store.clear()) != nil
        }
        return (try? store.removeLists(ofAccount: rejectedID, defaultAccountID: index?.resolvedDefaultAccountID)) != nil
    }
}
