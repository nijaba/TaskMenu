import Foundation

/// `GoogleAccountProviding` backed by the per-account Keychain items and
/// the account index (`GoogleAccountKeychain`).
@MainActor
final class KeychainGoogleAccountProvider: GoogleAccountProviding {
    private let keychain: any KeychainServiceProtocol
    private let legacyKeychain: any KeychainServiceProtocol
    private let session: URLSession
    private let webAuthenticator: (any WebAuthenticating)?

    init(
        keychain: any KeychainServiceProtocol = KeychainService(accessGroup: SharedConstants.keychainAccessGroup),
        legacyKeychain: any KeychainServiceProtocol = KeychainService(),
        session: URLSession = .shared,
        webAuthenticator: (any WebAuthenticating)? = nil
    ) {
        self.keychain = keychain
        self.legacyKeychain = legacyKeychain
        self.session = session
        self.webAuthenticator = webAuthenticator
    }

    var accountOrder: [String] { [] } // stub
    var defaultAccountID: String? { nil } // stub

    func storedSessions(excluding accountID: String?) -> [GoogleAccountSession] {
        [] // stub
    }

    func signInAccount() async throws -> GoogleAccountSession {
        throw GoogleAccountError.accountNotIdentified // stub
    }

    func removeAccount(_ session: GoogleAccountSession) async -> Bool {
        true // stub
    }

    func saveOrder(_ accountIDs: [String]) {}
    func setDefaultAccount(_ accountID: String) {}
}
