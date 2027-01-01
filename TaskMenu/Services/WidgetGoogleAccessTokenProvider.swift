import Foundation

/// Refresh-only access-token provider for the `TaskMenuWidget` extension.
///
/// Reads OAuth state exclusively from the shared Keychain access group —
/// never the legacy app-only location; migration is exclusively the
/// containing app's responsibility (see `KeychainMigration`). Refreshes
/// through `GoogleTokenRefresher`, the same extension-safe request/response
/// policy `GoogleAuthService` uses, so the "definitive rejection" rule lives
/// in exactly one place. Never presents UI and never imports
/// `AuthenticationServices`/`AppKit`.
actor WidgetGoogleAccessTokenProvider: AccessTokenProviding {
    private let keychain: any KeychainServiceProtocol
    private let refresher: GoogleTokenRefresher
    /// The widget's chosen account; `nil` follows the default account.
    private let accountID: String?
    private var refreshTask: Task<String, any Error>?

    /// - Parameters:
    ///   - keychain: The shared access-group Keychain. Production callers
    ///     should pass `KeychainService(accessGroup: SharedConstants.keychainAccessGroup)`;
    ///     the default here does exactly that.
    ///   - refresher: The shared refresh-token request/response policy.
    ///   - accountID: The account whose items to use; `nil` for the
    ///     default account (or a sign-in not moved under its account yet).
    init(
        keychain: any KeychainServiceProtocol = KeychainService(accessGroup: SharedConstants.keychainAccessGroup),
        refresher: GoogleTokenRefresher = GoogleTokenRefresher(),
        accountID: String? = nil
    ) {
        self.keychain = keychain
        self.refresher = refresher
        self.accountID = accountID
    }

    func validAccessToken() async throws -> String {
        // The chosen account, else the default one (or a sign-in the app has
        // not moved under its account yet), resolved on every call: the app
        // may have migrated or switched accounts since the last one.
        let accounts = GoogleAccountKeychain(keychain: keychain)
        let location = accountID.map(accounts.location(of:)) ?? accounts.activeLocation()
        if let cached = cachedAccessTokenIfValid(at: location) {
            return cached
        }

        guard let refreshToken = try keychain.readString(key: Self.key(SharedConstants.Keychain.refreshTokenKey, location)),
              !refreshToken.isEmpty else {
            throw APIError.unauthorized
        }

        // Coalesce concurrent callers within this process onto one refresh.
        if let inFlight = refreshTask {
            return try await inFlight.value
        }

        let task = Task<String, any Error> {
            defer { self.refreshTask = nil }
            return try await self.performRefresh(refreshToken: refreshToken, location: location)
        }
        refreshTask = task
        return try await task.value
    }

    // MARK: - Private

    private static func key(_ baseKey: String, _ location: GoogleCredentialLocation) -> String {
        GoogleAccountKeychain.key(baseKey, for: location)
    }

    private func cachedAccessTokenIfValid(at location: GoogleCredentialLocation) -> String? {
        // `try?` on an already-Optional-returning throw flattens to a single
        // Optional (SE-0230): a thrown error and a stored nil both read as
        // `nil` here, which is the right behavior either way.
        guard let token = try? keychain.readString(key: Self.key(SharedConstants.Keychain.accessTokenKey, location)),
              !token.isEmpty else {
            return nil
        }
        guard let expirationString = try? keychain.readString(key: Self.key(SharedConstants.Keychain.expirationKey, location)),
              let interval = Double(expirationString) else {
            return nil
        }
        let expiration = Date(timeIntervalSince1970: interval)
        guard Date() < expiration else { return nil }
        return token
    }

    private func performRefresh(refreshToken: String, location: GoogleCredentialLocation) async throws -> String {
        do {
            let result = try await refresher.refresh(refreshToken: refreshToken)
            try requireCurrent(refreshToken, at: location)
            persist(result: result, at: location)
            return result.accessToken
        } catch GoogleTokenRefresherError.definitiveRejection {
            try requireCurrent(refreshToken, at: location)
            // Only this sign-in: other accounts keep their items. An account
            // keeps its profile and index entry, as in the app.
            let accounts = GoogleAccountKeychain(keychain: keychain)
            switch location {
            case .pending:
                try? accounts.clear(.pending)
            case .account(let accountID):
                try? accounts.expireTokens(of: accountID)
            }
            throw APIError.unauthorized
        } catch GoogleTokenRefresherError.transient(let apiError) {
            throw apiError
        }
    }

    /// Throws when TaskMenu signed out, or signed in again, while Google was
    /// answering: the answer belongs to a sign-in that is gone.
    private func requireCurrent(_ refreshToken: String, at location: GoogleCredentialLocation) throws {
        let stored = try keychain.readString(key: Self.key(SharedConstants.Keychain.refreshTokenKey, location))
        guard let stored, !stored.isEmpty else { throw APIError.unauthorized }
        // `.unauthorized` would delete the new sign-in, and a network error
        // would queue the tap as if offline.
        guard stored == refreshToken else { throw CancellationError() }
    }

    private func persist(result: GoogleTokenRefresherResult, at location: GoogleCredentialLocation) {
        do {
            try keychain.save(key: Self.key(SharedConstants.Keychain.accessTokenKey, location), string: result.accessToken)
            try keychain.save(
                key: Self.key(SharedConstants.Keychain.expirationKey, location),
                string: String(result.expiration.timeIntervalSince1970)
            )
            // Google omits the refresh token on most refreshes; when that
            // happens, keep the one already stored rather than clearing it.
            if let newRefreshToken = result.refreshToken {
                try keychain.save(key: Self.key(SharedConstants.Keychain.refreshTokenKey, location), string: newRefreshToken)
            }
        } catch {
            // Best-effort persistence: the freshly refreshed access token is
            // still returned to the caller for this request even if the
            // shared write failed; the next call will refresh again.
        }
    }
}
