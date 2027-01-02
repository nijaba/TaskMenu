import AuthenticationServices
import XCTest
@testable import TaskMenu

/// `GoogleAuthService` for one account among several, and
/// `KeychainGoogleAccountProvider` over the account index.
@MainActor
final class GoogleAccountProviderTests: XCTestCase {
    private typealias F = AccountKeychainFixtures

    private var keychain: InMemoryKeychainService!

    override func setUp() async throws {
        MockURLProtocol.reset()
        keychain = InMemoryKeychainService()
    }

    override func tearDown() async throws {
        MockURLProtocol.reset()
    }

    private func respondOK() {
        MockURLProtocol.requestHandler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data("{}".utf8))
        }
    }

    // MARK: - GoogleAuthService for one account

    func testAccountChooserIsRequestedWhenAddingAnAccount() async throws {
        let authenticator = PromptCapturingAuthenticator()
        let auth = GoogleAuthService(keychain: keychain, session: MockURLProtocol.mockSession(), webAuthenticator: authenticator)

        _ = try? await auth.signIn(selectAccount: true)
        XCTAssertEqual(authenticator.prompt, "consent select_account")

        _ = try? await auth.signIn()
        XCTAssertEqual(authenticator.prompt, "consent")
    }

    func testAnAccountSessionReadsItsOwnItems() throws {
        try F.seedAccount(keychain, F.first)
        try F.seedAccount(keychain, F.second)
        try F.seedIndex(keychain, [F.first, F.second], defaultAccountID: F.first)
        try F.seedUnqualified(keychain, refresh: "pending-refresh", sub: nil)
        let before = keychain.snapshot()

        let auth = GoogleAuthService(keychain: keychain, startingLocation: .account(F.second))

        XCTAssertEqual(auth.accountID, F.second)
        XCTAssertEqual(auth.refreshToken, "refresh-\(F.second)")
        XCTAssertEqual(keychain.snapshot(), before, "no migration runs for an account session")
    }

    func testSigningOutOneAccountLeavesAPendingSignIn() throws {
        try F.seedAccount(keychain, F.second)
        try F.seedIndex(keychain, [F.second], defaultAccountID: F.second)
        try F.seedUnqualified(keychain, refresh: "pending-refresh", sub: nil)

        GoogleAuthService(keychain: keychain, startingLocation: .account(F.second)).signOut()

        XCTAssertEqual(try keychain.readString(key: F.refreshKey), "pending-refresh")
        XCTAssertNil(try keychain.readString(key: F.accountKey(F.refreshKey, F.second)))
    }

    func testARejectedAccountKeepsItsEntryAndEmailButLosesItsTokens() async throws {
        try F.seedAccount(keychain, F.second, expiration: Date(timeIntervalSince1970: 1))
        try F.seedIndex(keychain, [F.second], defaultAccountID: F.second)
        MockURLProtocol.requestHandler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: nil)!,
             Data(#"{"error":"invalid_grant"}"#.utf8))
        }
        let auth = GoogleAuthService(
            keychain: keychain, session: MockURLProtocol.mockSession(), startingLocation: .account(F.second)
        )

        do {
            _ = try await auth.validAccessToken()
            XCTFail("Expected unauthorized")
        } catch APIError.unauthorized {}

        XCTAssertFalse(auth.isSignedIn)
        XCTAssertNil(try keychain.readString(key: F.accountKey(F.refreshKey, F.second)))
        XCTAssertNil(try keychain.readString(key: F.accountKey(F.accessKey, F.second)))
        XCTAssertNotNil(try keychain.read(key: F.accountKey(F.profileKey, F.second)))
        XCTAssertEqual(F.readIndex(keychain)?.accountIDs, [F.second])
    }

    // MARK: - KeychainGoogleAccountProvider

    private func makeProvider() -> KeychainGoogleAccountProvider {
        KeychainGoogleAccountProvider(
            keychain: keychain, legacyKeychain: InMemoryKeychainService(), session: MockURLProtocol.mockSession()
        )
    }

    func testStoredSessionsFollowTheIndexOrder() throws {
        try F.seedAccount(keychain, F.first, email: AccountTestData.emailA)
        try F.seedAccount(keychain, F.second, email: AccountTestData.emailB)
        let third = "100000000000000000003"
        try F.seedAccount(keychain, third, email: AccountTestData.emailC)
        try keychain.delete(key: F.accountKey(F.refreshKey, third))
        try F.seedIndex(keychain, [F.second, F.first, third], defaultAccountID: F.first)

        let provider = makeProvider()
        let sessions = provider.storedSessions(excluding: F.first)

        XCTAssertEqual(provider.accountOrder, [F.second, F.first, third])
        XCTAssertEqual(provider.defaultAccountID, F.first)
        XCTAssertEqual(sessions.map(\.accountID), [F.second, third])
        XCTAssertEqual(sessions.map(\.email), [AccountTestData.emailB, AccountTestData.emailC])
        XCTAssertEqual(sessions.map(\.needsSignIn), [false, true])
    }

    func testOrderAndDefaultAreWrittenToTheIndex() throws {
        try F.seedAccount(keychain, F.first)
        try F.seedAccount(keychain, F.second)
        try F.seedIndex(keychain, [F.first, F.second], defaultAccountID: F.first)
        let provider = makeProvider()

        provider.saveOrder([F.second, F.first, "unknown"])
        provider.setDefaultAccount(F.second)

        XCTAssertEqual(F.readIndex(keychain), GoogleAccountIndex(accountIDs: [F.second, F.first], defaultAccountID: F.second))
    }

    func testRemovingAnAccountRevokesAndClearsOnlyIt() async throws {
        try F.seedAccount(keychain, F.first)
        try F.seedAccount(keychain, F.second)
        try F.seedIndex(keychain, [F.first, F.second], defaultAccountID: F.first)
        respondOK()
        let provider = makeProvider()
        let session = try XCTUnwrap(provider.storedSessions(excluding: F.first).first)

        let revoked = await provider.removeAccount(session)

        XCTAssertTrue(revoked)
        XCTAssertEqual(MockURLProtocol.requestLog.first?.url?.absoluteString, Constants.googleRevocationURL)
        XCTAssertNil(try keychain.readString(key: F.accountKey(F.refreshKey, F.second)))
        XCTAssertEqual(try keychain.readString(key: F.accountKey(F.refreshKey, F.first)), "refresh-\(F.first)")
        XCTAssertEqual(F.readIndex(keychain)?.accountIDs, [F.first])
    }

    // MARK: - Testing window

    func testTestingWindowAccountCount() {
        XCTAssertEqual(TaskMenuApp.testingAccountCount(arguments: []), 1)
        XCTAssertEqual(TaskMenuApp.testingAccountCount(arguments: ["--accounts", "2"]), 2)
        XCTAssertEqual(TaskMenuApp.testingAccountCount(arguments: ["--accounts", "5"]), 2)
        XCTAssertEqual(TaskMenuApp.testingAccountCount(arguments: ["--accounts", "x"]), 1)
        XCTAssertEqual(TaskMenuApp.testingAccountCount(arguments: ["--accounts"]), 1)
    }
}

/// Records the `prompt` of each authorization URL and then cancels.
@MainActor
private final class PromptCapturingAuthenticator: WebAuthenticating {
    private(set) var prompt: String?

    func authenticate(
        url: URL,
        callbackScheme: String,
        presentationContextProvider: any ASWebAuthenticationPresentationContextProviding
    ) async throws -> URL {
        prompt = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "prompt" })?.value
        throw GoogleAuthError.invalidCallback
    }
}
