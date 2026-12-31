@testable import TaskMenu
import Foundation

/// Made-up Google account IDs and seeding helpers for the per-account
/// Keychain tests.
enum AccountKeychainFixtures {
    static let first = "100000000000000000001"
    static let second = "100000000000000000002"

    static let accessKey = SharedConstants.Keychain.accessTokenKey
    static let refreshKey = SharedConstants.Keychain.refreshTokenKey
    static let expirationKey = SharedConstants.Keychain.expirationKey
    static let profileKey = SharedConstants.Keychain.accountProfileKey

    /// The key of `baseKey` for one account, as the spec names it:
    /// `<base>.<accountID>`.
    static func accountKey(_ baseKey: String, _ accountID: String) -> String {
        "\(baseKey).\(accountID)"
    }

    static func profileData(email: String, sub: String?) -> Data {
        var object: [String: String] = ["email": email]
        if let sub { object["sub"] = sub }
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }

    static func expirationString(_ date: Date) -> String {
        String(date.timeIntervalSince1970)
    }

    /// Today's single sign-in, under the unqualified keys.
    static func seedUnqualified(
        _ keychain: any KeychainServiceProtocol,
        access: String? = "access-1",
        refresh: String? = "refresh-1",
        expiration: Date? = Date(timeIntervalSince1970: 2_000_000_000),
        email: String? = "person@example.com",
        sub: String? = first
    ) throws {
        if let access { try keychain.save(key: accessKey, string: access) }
        if let refresh { try keychain.save(key: refreshKey, string: refresh) }
        if let expiration { try keychain.save(key: expirationKey, string: expirationString(expiration)) }
        if let email { try keychain.save(key: profileKey, data: profileData(email: email, sub: sub)) }
    }

    /// One account's items under its own keys.
    static func seedAccount(
        _ keychain: any KeychainServiceProtocol,
        _ accountID: String,
        access: String? = nil,
        refresh: String? = nil,
        expiration: Date? = Date(timeIntervalSince1970: 2_000_000_000),
        email: String = "person@example.com"
    ) throws {
        try keychain.save(key: accountKey(accessKey, accountID), string: access ?? "access-\(accountID)")
        try keychain.save(key: accountKey(refreshKey, accountID), string: refresh ?? "refresh-\(accountID)")
        if let expiration {
            try keychain.save(key: accountKey(expirationKey, accountID), string: expirationString(expiration))
        }
        try keychain.save(key: accountKey(profileKey, accountID), data: profileData(email: email, sub: accountID))
    }

    static func seedIndex(
        _ keychain: any KeychainServiceProtocol,
        _ accountIDs: [String],
        defaultAccountID: String?
    ) throws {
        let index = GoogleAccountIndex(accountIDs: accountIDs, defaultAccountID: defaultAccountID)
        try keychain.save(key: GoogleAccountKeychain.indexKey, data: JSONEncoder().encode(index))
    }

    static func readIndex(_ keychain: any KeychainServiceProtocol) -> GoogleAccountIndex? {
        guard let data = (try? keychain.read(key: GoogleAccountKeychain.indexKey)) ?? nil else { return nil }
        return try? JSONDecoder().decode(GoogleAccountIndex.self, from: data)
    }

    static let unqualifiedKeys = [accessKey, refreshKey, expirationKey, profileKey]

    static func accountKeys(_ accountID: String) -> [String] {
        unqualifiedKeys.map { accountKey($0, accountID) }
    }
}
