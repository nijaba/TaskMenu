import Foundation
import Security
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// `GoogleAccountProviding` backed by the per-account Keychain items and
/// the account index (`GoogleAccountKeychain`).
@MainActor
final class KeychainGoogleAccountProvider: GoogleAccountProviding {
    private let keychain: any KeychainServiceProtocol
    private let legacyKeychain: (any KeychainServiceProtocol)?
    private let session: URLSession
    private let webAuthenticator: (any WebAuthenticating)?

    init(
        keychain: any KeychainServiceProtocol = KeychainService(accessGroup: SharedConstants.keychainAccessGroup),
        legacyKeychain: (any KeychainServiceProtocol)? = KeychainService.legacyLoginKeychain,
        session: URLSession = .shared,
        webAuthenticator: (any WebAuthenticating)? = nil
    ) {
        self.keychain = keychain
        self.legacyKeychain = legacyKeychain
        self.session = session
        self.webAuthenticator = webAuthenticator
    }

    var isKeychainLocked: Bool {
        do {
            _ = try keychain.read(key: GoogleAccountKeychain.indexKey)
            return false
        } catch KeychainError.readFailed(errSecInteractionNotAllowed) {
            return true
        } catch {
            return false
        }
    }

    private var store: GoogleAccountKeychain { GoogleAccountKeychain(keychain: keychain) }

    var accountOrder: [String] {
        store.readIndex()?.accountIDs ?? []
    }

    var defaultAccountID: String? {
        store.readIndex()?.resolvedDefaultAccountID
    }

    func storedSessions(excluding accountID: String?) -> [GoogleAccountSession] {
        accountOrder
            .filter { $0 != accountID }
            .map { GoogleAccountSession(auth: makeAuth(startingLocation: .account($0))) }
    }

    /// Signs in through Google's account chooser on the unqualified keys,
    /// then lets `AccountKeychainMigration` move it under its account. The
    /// new account never becomes the default unless the default has no
    /// sign-in left. An account already present gets its new tokens.
    func signInAccount() async throws -> GoogleAccountSession {
        let auth = makeAuth(startingLocation: .pending)
        try await auth.signIn(selectAccount: true)
        guard let accountID = auth.accountID else {
            // Leave nothing behind that the app would take for its own
            // pending sign-in on the next launch.
            auth.signOut()
            throw GoogleAccountError.accountNotIdentified
        }
        return GoogleAccountSession(auth: makeAuth(startingLocation: .account(accountID)))
    }

    func removeAccount(_ session: GoogleAccountSession) async -> Bool {
        guard let auth = session.auth else { return true }
        return await auth.disconnect()
    }

    /// Keeps only accounts the index already lists, in the given order,
    /// then any it lists that the order left out.
    func saveOrder(_ accountIDs: [String]) {
        guard var index = store.readIndex() else { return }
        let known = Set(index.accountIDs)
        var ordered = accountIDs.filter { known.contains($0) }
        ordered += index.accountIDs.filter { !ordered.contains($0) }
        index.accountIDs = ordered
        try? store.writeIndex(index)
    }

    func setDefaultAccount(_ accountID: String) {
        guard var index = store.readIndex(), index.accountIDs.contains(accountID) else { return }
        index.defaultAccountID = accountID
        try? store.writeIndex(index)
    }

    private func makeAuth(startingLocation: GoogleCredentialLocation) -> GoogleAuthService {
        GoogleAuthService(
            keychain: keychain,
            legacyKeychain: legacyKeychain,
            session: session,
            webAuthenticator: webAuthenticator,
            startingLocation: startingLocation
        )
    }
}
