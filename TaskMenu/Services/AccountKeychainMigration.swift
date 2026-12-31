import Foundation

/// Outcome of one run of `AccountKeychainMigration`.
enum AccountKeychainMigrationResult: Equatable, Sendable {
    /// Signed out, or already migrated: nothing changed.
    case nothingToMigrate
    /// A sign-in is stored, but its profile has no Google account ID yet.
    /// `GoogleAuthService` fetches it from userinfo on the next token use.
    case waitingForAccountID
    /// The unqualified items now live under this account.
    case migrated(accountID: String)
    /// Unqualified items left by an interrupted run were removed.
    case cleanedUpLeftovers
    /// A write or its read-back failed; the unqualified items are untouched
    /// and the next run starts again.
    case failed
}

protocol AccountKeychainMigrating: Sendable {
    /// Safe to call on every launch and after every profile load.
    @discardableResult
    func migrateIfNeeded() -> AccountKeychainMigrationResult
}

/// Moves the unqualified OAuth items (today's single sign-in, or a new
/// sign-in whose account ID was not known when its tokens were saved) under
/// the account's own keys, then lists the account in the index.
///
/// The steps, each safe to interrupt:
/// 1. Copy every unqualified item to the account's key and read it back.
///    An item the unqualified set lacks is deleted from the account, so the
///    newer set replaces the older one as a whole.
/// 2. Add the account to the index (read back). It becomes the default when
///    there is none, or the default has lost its refresh token.
/// 3. Delete the unqualified refresh token, then the other unqualified items.
///
/// Until step 3 starts, the unqualified refresh token keeps
/// `GoogleAccountKeychain.activeLocation()` on the unqualified items, which
/// are intact; after it, the index points at the copied ones. A crash between
/// any two writes therefore never hides the sign-in, and the next run either
/// redoes steps 1–3 (the copies are idempotent) or, finding only leftovers
/// without a refresh token while an index exists, finishes step 3.
///
/// The unqualified set always wins over an account's existing items: it is
/// only ever newer (a sign-in, a widget refresh during the move, or an
/// interrupted run). That is the reverse of `KeychainMigration`, where the
/// legacy copy is the old one.
///
/// Runs on the current location after `KeychainMigration`. App-only: the
/// widget never migrates.
struct AccountKeychainMigration: AccountKeychainMigrating {
    private let keychain: any KeychainServiceProtocol
    private let store: GoogleAccountKeychain

    init(keychain: any KeychainServiceProtocol) {
        self.keychain = keychain
        self.store = GoogleAccountKeychain(keychain: keychain)
    }

    @discardableResult
    func migrateIfNeeded() -> AccountKeychainMigrationResult {
        // Not while the original items hold a sign-in: `accounts` may name its
        // account as the first slot, which is true until step 2. A failure is
        // retried at the next run; the sign-ins don't need the list.
        defer {
            if !store.hasRefreshToken(at: .pending) { try? store.updateAccountList() }
        }
        guard store.hasRefreshToken(at: .pending) else {
            return cleanUpLeftovers()
        }
        guard let accountID = pendingAccountID() else {
            return .waitingForAccountID
        }
        let location = GoogleCredentialLocation.account(accountID)

        // 1. Copy, verified.
        for baseKey in GoogleAccountKeychain.credentialKeys {
            let target = GoogleAccountKeychain.key(baseKey, for: location)
            do {
                if let value = read(baseKey) {
                    try keychain.save(key: target, data: value)
                    guard read(target) == value else { return .failed }
                } else {
                    try keychain.delete(key: target)
                }
            } catch {
                return .failed
            }
        }

        // 2. Index, verified.
        var index = store.readIndex() ?? GoogleAccountIndex()
        if !index.accountIDs.contains(accountID) {
            index.accountIDs.append(accountID)
        }
        if let currentDefault = index.resolvedDefaultAccountID,
           currentDefault == accountID || store.hasRefreshToken(at: .account(currentDefault)) {
            index.defaultAccountID = currentDefault
        } else {
            index.defaultAccountID = accountID
        }
        do {
            try store.writeIndex(index)
        } catch {
            return .failed
        }

        // 3. Remove the unqualified items, refresh token first.
        deleteUnqualifiedItems()
        return .migrated(accountID: accountID)
    }

    // MARK: - Private

    private func pendingAccountID() -> String? {
        guard let data = read(SharedConstants.Keychain.accountProfileKey),
              let profile = try? JSONDecoder().decode(GoogleAccountProfile.self, from: data),
              let sub = profile.sub,
              GoogleAccountKeychain.isValidAccountID(sub)
        else {
            return nil
        }
        return sub
    }

    /// Without a refresh token the unqualified items are not a sign-in.
    /// Once an index exists they can only be what an interrupted step 3
    /// left behind; without one they were never ours, so leave them.
    private func cleanUpLeftovers() -> AccountKeychainMigrationResult {
        let leftovers = GoogleAccountKeychain.credentialKeys.filter { read($0) != nil }
        guard !leftovers.isEmpty, store.readIndex() != nil else {
            return .nothingToMigrate
        }
        deleteUnqualifiedItems()
        return .cleanedUpLeftovers
    }

    private func deleteUnqualifiedItems() {
        let refreshKey = SharedConstants.Keychain.refreshTokenKey
        try? keychain.delete(key: refreshKey)
        for baseKey in GoogleAccountKeychain.credentialKeys where baseKey != refreshKey {
            try? keychain.delete(key: baseKey)
        }
    }

    private func read(_ key: String) -> Data? {
        (try? keychain.read(key: key)) ?? nil
    }
}
