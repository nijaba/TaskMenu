import Foundation

/// Outcome of one run of `AccountKeychainMigration`.
enum AccountKeychainMigrationResult: Equatable, Sendable {
    /// Signed out, or already migrated: nothing changed.
    case nothingToMigrate
    /// A sign-in is stored, but its profile has no Google account ID yet.
    case waitingForAccountID
    /// The unqualified items now live under this account.
    case migrated(accountID: String)
    /// Unqualified items left by an interrupted run were removed.
    case cleanedUpLeftovers
    /// A write or its read-back failed; the unqualified items are untouched.
    case failed
}

protocol AccountKeychainMigrating: Sendable {
    @discardableResult
    func migrateIfNeeded() -> AccountKeychainMigrationResult
}

/// Moves the unqualified OAuth items into per-account items.
struct AccountKeychainMigration: AccountKeychainMigrating {
    private let keychain: any KeychainServiceProtocol

    init(keychain: any KeychainServiceProtocol) {
        self.keychain = keychain
    }

    @discardableResult
    func migrateIfNeeded() -> AccountKeychainMigrationResult {
        .nothingToMigrate // stub
    }
}
