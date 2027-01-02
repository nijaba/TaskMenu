import Foundation

/// Where one Google sign-in's OAuth items live in a Keychain location.
enum GoogleCredentialLocation: Equatable, Sendable {
    /// The unqualified keys (`refresh_token`, …): a sign-in or an upgraded
    /// install whose Google account ID is not known yet, or nothing at all
    /// when signed out. `AccountKeychainMigration` moves these under their
    /// account as soon as the ID is known.
    case pending
    /// The keys of one account, suffixed with its stable Google account ID
    /// (the OpenID `sub`, never the email, which can change).
    case account(String)
}

/// The ordered list of signed-in accounts and the default one.
struct GoogleAccountIndex: Codable, Equatable, Sendable {
    var accountIDs: [String]
    var defaultAccountID: String?

    init(accountIDs: [String] = [], defaultAccountID: String? = nil) {
        self.accountIDs = accountIDs
        self.defaultAccountID = defaultAccountID
    }

    /// The stored default when it is still listed, else the first account.
    var resolvedDefaultAccountID: String? {
        if let defaultAccountID, accountIDs.contains(defaultAccountID) {
            return defaultAccountID
        }
        return accountIDs.first
    }
}

/// Per-account OAuth items and the account index, in one Keychain location
/// (the shared access group in signed builds). Foundation only: compiled
/// into both the app and `TaskMenuWidget`.
///
/// Every item goes through the given `KeychainServiceProtocol`, so the
/// location rules of `KeychainService` (explicit access group, never an
/// unqualified data-protection query) apply unchanged.
struct GoogleAccountKeychain: Sendable {
    static let indexKey = "account_index"
    static let credentialKeys = [
        SharedConstants.Keychain.accessTokenKey,
        SharedConstants.Keychain.refreshTokenKey,
        SharedConstants.Keychain.expirationKey,
        SharedConstants.Keychain.accountProfileKey,
    ]

    let keychain: any KeychainServiceProtocol

    init(keychain: any KeychainServiceProtocol) {
        self.keychain = keychain
    }

    /// Google's `sub` is a numeric string; accept letters, digits, `_` and
    /// `-` so a key name can never be ambiguous (no `.`, no spaces).
    static func isValidAccountID(_ accountID: String) -> Bool {
        !accountID.isEmpty && accountID.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "_" || scalar == "-")
        }
    }

    static func key(_ baseKey: String, for location: GoogleCredentialLocation) -> String {
        switch location {
        case .pending:
            return baseKey
        case .account(let accountID):
            return "\(baseKey).\(accountID)"
        }
    }

    // MARK: - Index

    /// `nil` when there is no index, or it cannot be read or decoded.
    ///
    /// `account_index` is the fork's own item, `accounts` the one upstream
    /// keeps (`GoogleAccountStore`). Both are written. `account_index` is read
    /// first: a TaskMenu from before `accounts` changes only that one.
    func readIndex() -> GoogleAccountIndex? {
        if let data = (try? keychain.read(key: Self.indexKey)) ?? nil {
            return try? JSONDecoder().decode(GoogleAccountIndex.self, from: data)
        }
        guard let list = try? GoogleAccountStore(keychain: keychain).accountList(), !list.accounts.isEmpty else {
            return nil
        }
        return GoogleAccountIndex(accountIDs: list.accounts.map(\.id), defaultAccountID: list.defaultAccountID)
    }

    /// Saves the index and reads it back; an empty index deletes the items.
    func writeIndex(_ index: GoogleAccountIndex) throws {
        guard !index.accountIDs.isEmpty else {
            try keychain.delete(key: GoogleAccountStore.accountsKey)
            try keychain.delete(key: Self.indexKey)
            return
        }
        try keychain.save(key: Self.indexKey, data: Self.encode(index))
        guard readIndex() == index else {
            throw KeychainError.unexpectedData
        }
        // The index is what TaskMenu goes by, so a problem with `accounts`
        // must not stop a sign-in or a removal; the next launch tries again.
        try? writeAccountList(for: index)
    }

    /// Writes `accounts` when it doesn't say what the index says: at the first
    /// launch of a version that has it, after an older version changed the
    /// index, or when an account's email changed. No token is touched.
    func updateAccountList() throws {
        guard let index = readIndex(), !index.accountIDs.isEmpty else { return }
        try writeAccountList(for: index)
    }

    /// No account is in the first slot: every one has its own items, the ones
    /// `GoogleCredentialSlot.added` names.
    private func writeAccountList(for index: GoogleAccountIndex) throws {
        let store = GoogleAccountStore(keychain: keychain)
        let list = GoogleAccountList(
            accounts: index.accountIDs.map { GoogleAccount(id: $0, email: email(of: $0)) },
            defaultAccountID: index.resolvedDefaultAccountID,
            firstSlotAccountID: nil
        )
        // Throws when `accounts` can't be read: it may hold more than we know.
        guard try store.accountList() != list else { return }
        try keychain.save(key: GoogleAccountStore.accountsKey, data: Self.encode(list))
        guard try store.accountList() == list else {
            throw KeychainError.unexpectedData
        }
    }

    /// Sorted keys: the same value always gives the same bytes.
    private static func encode(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(value)
    }

    // MARK: - Locations

    /// Where the current sign-in is read from: an unqualified sign-in that
    /// is not migrated yet wins (it is always the newest), then the default
    /// account, else `.pending` (signed out).
    func activeLocation() -> GoogleCredentialLocation {
        if hasRefreshToken(at: .pending) {
            return .pending
        }
        if let accountID = readIndex()?.resolvedDefaultAccountID {
            return .account(accountID)
        }
        return .pending
    }

    /// Where one account's tokens are. Upstream's storage may have left it the
    /// original items, until the app's next launch moves them.
    func location(of accountID: String) -> GoogleCredentialLocation {
        if hasRefreshToken(at: .pending),
           (try? GoogleAccountStore(keychain: keychain).accountList())?.firstSlotAccountID == accountID {
            return .pending
        }
        return .account(accountID)
    }

    func hasRefreshToken(at location: GoogleCredentialLocation) -> Bool {
        let key = Self.key(SharedConstants.Keychain.refreshTokenKey, for: location)
        guard let value = (try? keychain.readString(key: key)) ?? nil else { return false }
        return !value.isEmpty
    }

    // MARK: - Removal

    /// Deletes one account's items, then drops it from the index (the
    /// default moves to the first remaining account). Other accounts are
    /// never touched. Items go first so a crash never leaves credentials of
    /// an account the index no longer lists.
    func removeAccount(_ accountID: String) throws {
        try deleteItems(at: .account(accountID))
        guard var index = readIndex() else { return }
        index.accountIDs.removeAll { $0 == accountID }
        if index.defaultAccountID == accountID {
            index.defaultAccountID = index.accountIDs.first
        }
        try writeIndex(index)
    }

    /// Clears one location: the unqualified items, or one whole account.
    func clear(_ location: GoogleCredentialLocation) throws {
        switch location {
        case .pending:
            try deleteItems(at: .pending)
        case .account(let accountID):
            try removeAccount(accountID)
        }
    }

    /// Deletes one account's tokens but keeps its profile and its place in
    /// the index, as the app does when Google rejects an account's refresh
    /// token: TaskMenu then lists it as needing to sign in again.
    func expireTokens(of accountID: String) throws {
        for baseKey in [
            SharedConstants.Keychain.accessTokenKey,
            SharedConstants.Keychain.refreshTokenKey,
            SharedConstants.Keychain.expirationKey,
        ] {
            try keychain.delete(key: Self.key(baseKey, for: .account(accountID)))
        }
    }

    /// The email saved with one account's profile, if any.
    func email(of accountID: String) -> String? {
        let key = Self.key(SharedConstants.Keychain.accountProfileKey, for: .account(accountID))
        let savedEmail = ((try? keychain.read(key: key)) ?? nil)
            .flatMap { try? JSONDecoder().decode(StoredProfile.self, from: $0) }?.email
        // An account upstream's storage added has its email in `accounts` only.
        let email = (savedEmail ?? listedEmail(of: accountID))?.trimmingCharacters(in: .whitespacesAndNewlines)
        return email?.isEmpty == false ? email : nil
    }

    private func listedEmail(of accountID: String) -> String? {
        (try? GoogleAccountStore(keychain: keychain).accountList())?
            .accounts.first { $0.id == accountID }?.email
    }

    /// The part of the app's `GoogleAccountProfile` the widget reads.
    private struct StoredProfile: Decodable {
        var email: String?
    }

    /// Clears whatever `activeLocation()` reads from.
    func clearActiveCredentials() throws {
        try clear(activeLocation())
    }

    private func deleteItems(at location: GoogleCredentialLocation) throws {
        for baseKey in Self.credentialKeys {
            try keychain.delete(key: Self.key(baseKey, for: location))
        }
    }
}
