import Foundation

/// Where one Google sign-in's OAuth items live in a Keychain location.
enum GoogleCredentialLocation: Equatable, Sendable {
    /// The unqualified keys (`refresh_token`, …): a sign-in or an upgraded
    /// install whose Google account ID is not known yet, or nothing at all
    /// when signed out.
    case pending
    /// The keys of one account, suffixed with its stable Google account ID
    /// (the OpenID `sub`, never the email).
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

    var resolvedDefaultAccountID: String? {
        nil // stub
    }
}

/// Per-account OAuth items and the account index, in one Keychain location.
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

    static func isValidAccountID(_ accountID: String) -> Bool {
        false // stub
    }

    static func key(_ baseKey: String, for location: GoogleCredentialLocation) -> String {
        baseKey // stub
    }

    func readIndex() -> GoogleAccountIndex? {
        nil // stub
    }

    func writeIndex(_ index: GoogleAccountIndex) throws {
        // stub
    }

    func activeLocation() -> GoogleCredentialLocation {
        .pending // stub
    }

    func removeAccount(_ accountID: String) throws {
        // stub
    }

    func clear(_ location: GoogleCredentialLocation) throws {
        // stub
    }

    func clearActiveCredentials() throws {
        // stub
    }
}
