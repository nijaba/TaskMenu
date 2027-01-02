import AuthenticationServices
import XCTest
@testable import TaskMenu

/// `GoogleAuthService` on per-account Keychain items: a single-account user
/// sees no change, sign-out clears only that account, and a profile saved
/// without an account ID is completed from userinfo on the next token use.
@MainActor
final class GoogleAuthServiceAccountTests: XCTestCase {
    private typealias F = AccountKeychainFixtures

    private var keychain: InMemoryKeychainService!
    private var clock: AccountTestClock!

    override func setUp() async throws {
        MockURLProtocol.reset()
        keychain = InMemoryKeychainService()
        clock = AccountTestClock()
    }

    override func tearDown() async throws {
        MockURLProtocol.reset()
    }

    private func makeAuth(webAuthenticator: (any WebAuthenticating)? = nil) -> GoogleAuthService {
        let clock = self.clock!
        return GoogleAuthService(
            keychain: keychain,
            legacyKeychain: InMemoryKeychainService(),
            session: MockURLProtocol.mockSession(),
            webAuthenticator: webAuthenticator,
            now: { clock.now }
        )
    }

    nonisolated private static func respond(_ request: URLRequest, status: Int = 200, json: String) -> (HTTPURLResponse, Data) {
        (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, Data(json.utf8))
    }

    private func userInfoRequests() -> Int {
        MockURLProtocol.requestLog.filter { $0.url?.absoluteString == Constants.googleUserInfoURL }.count
    }

    // MARK: - Single-account users see no change

    func testAnUpgradedSingleAccountStaysSignedInWithTheSameTokens() throws {
        let expiration = Date(timeIntervalSince1970: 2_000_000_000)
        try F.seedUnqualified(keychain, expiration: expiration)

        let auth = makeAuth()

        XCTAssertTrue(auth.isSignedIn)
        XCTAssertEqual(auth.accessToken, "access-1")
        XCTAssertEqual(auth.refreshToken, "refresh-1")
        XCTAssertEqual(auth.tokenExpiration, expiration)
        XCTAssertEqual(auth.accountProfile?.email, "person@example.com")
        XCTAssertEqual(auth.accountID, F.first)
    }

    func testRelaunchAfterMigrationLoadsTheDefaultAccount() throws {
        try F.seedAccount(keychain, F.first)
        try F.seedIndex(keychain, [F.first], defaultAccountID: F.first)

        let auth = makeAuth()

        XCTAssertTrue(auth.isSignedIn)
        XCTAssertEqual(auth.refreshToken, "refresh-\(F.first)")
        XCTAssertEqual(auth.accountID, F.first)
    }

    func testRefreshedTokensAreSavedUnderTheAccount() async throws {
        try F.seedAccount(keychain, F.first, expiration: Date(timeIntervalSince1970: 1))
        try F.seedIndex(keychain, [F.first], defaultAccountID: F.first)
        MockURLProtocol.requestHandler = { request in
            Self.respond(request, json: #"{"access_token":"refreshed","expires_in":3600,"token_type":"Bearer"}"#)
        }

        let token = try await makeAuth().validAccessToken()

        XCTAssertEqual(token, "refreshed")
        XCTAssertEqual(try keychain.readString(key: F.accountKey(F.accessKey, F.first)), "refreshed")
        XCTAssertNil(try keychain.readString(key: F.accessKey))
    }

    // MARK: - Sign-out

    func testSignOutClearsOnlyThatAccount() throws {
        try F.seedAccount(keychain, F.first)
        try F.seedAccount(keychain, F.second)
        try F.seedIndex(keychain, [F.first, F.second], defaultAccountID: F.first)
        let secondItems = F.accountKeys(F.second).map { keychain.snapshot()[$0] }

        let auth = makeAuth()
        auth.signOut()

        XCTAssertFalse(auth.isSignedIn)
        XCTAssertNil(auth.accountProfile)
        for key in F.accountKeys(F.first) {
            XCTAssertNil(keychain.snapshot()[key], key)
        }
        XCTAssertEqual(F.accountKeys(F.second).map { keychain.snapshot()[$0] }, secondItems)
        XCTAssertEqual(F.readIndex(keychain)?.accountIDs, [F.second])
    }

    // MARK: - Profile saved without an account ID

    func testAProfileWithoutAnAccountIDIsCompletedOnTheNextTokenUse() async throws {
        try F.seedUnqualified(keychain, sub: nil)
        MockURLProtocol.requestHandler = { request in
            Self.respond(request, json: #"{"email":"person@example.com","sub":"\#(F.first)"}"#)
        }
        let auth = makeAuth()
        XCTAssertNil(auth.accountID)

        let token = try await auth.validAccessToken()

        XCTAssertEqual(token, "access-1")
        XCTAssertEqual(userInfoRequests(), 1)
        XCTAssertEqual(auth.accountID, F.first)
        XCTAssertEqual(auth.accountProfile?.sub, F.first)
        XCTAssertEqual(try keychain.readString(key: F.accountKey(F.refreshKey, F.first)), "refresh-1")
        XCTAssertNil(try keychain.readString(key: F.refreshKey))
        XCTAssertTrue(auth.isSignedIn)
    }

    func testAFailedAccountIDLookupKeepsWorkingAndRetriesAfterFiveMinutes() async throws {
        try F.seedUnqualified(keychain, sub: nil)
        MockURLProtocol.requestHandler = { request in
            Self.respond(request, status: 500, json: "{}")
        }
        let auth = makeAuth()

        let first = try await auth.validAccessToken()
        XCTAssertEqual(first, "access-1")
        XCTAssertEqual(userInfoRequests(), 1)
        XCTAssertNil(auth.accountID)
        XCTAssertTrue(auth.isSignedIn)

        clock.now += 299
        _ = try await auth.validAccessToken()
        XCTAssertEqual(userInfoRequests(), 1, "no new lookup inside the five-minute backoff")

        MockURLProtocol.requestHandler = { request in
            Self.respond(request, json: #"{"email":"person@example.com","sub":"\#(F.first)"}"#)
        }
        clock.now += 2
        _ = try await auth.validAccessToken()
        XCTAssertEqual(userInfoRequests(), 2)
        XCTAssertEqual(auth.accountID, F.first)
    }

    func testNoLookupOnceTheAccountIsKnown() async throws {
        try F.seedAccount(keychain, F.first)
        try F.seedIndex(keychain, [F.first], defaultAccountID: F.first)

        _ = try await makeAuth().validAccessToken()

        XCTAssertTrue(MockURLProtocol.requestLog.isEmpty)
    }

    // MARK: - Sign-in

    private func signIn(profileJSON: String) async throws -> GoogleAuthService {
        let authenticator = AccountTestWebAuthenticator()
        MockURLProtocol.requestHandler = { request in
            if request.url?.absoluteString == Constants.googleTokenURL {
                return Self.respond(request, json: #"{"access_token":"new-access","refresh_token":"new-refresh","expires_in":3600,"token_type":"Bearer"}"#)
            }
            return Self.respond(request, json: profileJSON)
        }
        let auth = makeAuth(webAuthenticator: authenticator)
        try await auth.signIn()
        return auth
    }

    func testSignInStoresTheAccountUnderItsID() async throws {
        let auth = try await signIn(profileJSON: #"{"email":"person@example.com","sub":"\#(F.second)"}"#)

        XCTAssertTrue(auth.isSignedIn)
        XCTAssertEqual(auth.accountID, F.second)
        XCTAssertEqual(try keychain.readString(key: F.accountKey(F.refreshKey, F.second)), "new-refresh")
        XCTAssertNil(try keychain.readString(key: F.refreshKey))
        XCTAssertEqual(F.readIndex(keychain), GoogleAccountIndex(accountIDs: [F.second], defaultAccountID: F.second))
    }

    func testSignInReplacesADefaultThatLostItsTokens() async throws {
        try F.seedIndex(keychain, [F.first], defaultAccountID: F.first)

        let auth = try await signIn(profileJSON: #"{"email":"person@example.com","sub":"\#(F.second)"}"#)

        XCTAssertEqual(auth.accountID, F.second)
        XCTAssertEqual(F.readIndex(keychain)?.resolvedDefaultAccountID, F.second)
    }

    func testSignInWithoutAnAccountIDStaysSignedInUnderThePendingItems() async throws {
        let auth = try await signIn(profileJSON: #"{"email":"person@example.com"}"#)

        XCTAssertTrue(auth.isSignedIn)
        XCTAssertNil(auth.accountID)
        XCTAssertEqual(try keychain.readString(key: F.refreshKey), "new-refresh")
    }
}

final class AccountTestClock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1_900_000_000)
}

@MainActor
private final class AccountTestWebAuthenticator: WebAuthenticating {
    func authenticate(
        url: URL,
        callbackScheme: String,
        presentationContextProvider: any ASWebAuthenticationPresentationContextProviding
    ) async throws -> URL {
        let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "state" })?.value ?? ""
        return URL(string: "\(callbackScheme):\(Constants.googleRedirectPath)?code=auth-code&state=\(state)")!
    }
}
