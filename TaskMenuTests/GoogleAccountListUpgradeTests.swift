import AuthenticationServices
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import TaskMenu

/// Every account stays signed in, in the app and in the widget, when this
/// version first writes the `accounts` item, and at the launch after that:
/// from the fork's `account_index`, from upstream's storage with an account in
/// the original items, and after new sign-ins.
@MainActor
final class GoogleAccountListUpgradeTests: XCTestCase {
    private typealias F = AccountKeychainFixtures

    private var keychain: InMemoryKeychainService!

    override func setUp() async throws {
        MockURLProtocol.reset()
        keychain = InMemoryKeychainService()
    }

    override func tearDown() async throws {
        MockURLProtocol.reset()
    }

    // MARK: - Helpers

    @discardableResult
    private func launch(on keychain: (any KeychainServiceProtocol)? = nil) -> GoogleAuthService {
        GoogleAuthService(
            keychain: keychain ?? self.keychain,
            legacyKeychain: InMemoryKeychainService(),
            session: MockURLProtocol.mockSession()
        )
    }

    private var provider: KeychainGoogleAccountProvider {
        KeychainGoogleAccountProvider(
            keychain: keychain, legacyKeychain: InMemoryKeychainService(),
            session: MockURLProtocol.mockSession(), webAuthenticator: ApprovingAuthenticator()
        )
    }

    private var accountList: GoogleAccountList? {
        try? GoogleAccountStore(keychain: keychain).accountList()
    }

    /// Launches the app and checks it and the widget find every account, with
    /// the access token it had. `tokens` is in the accounts' order.
    private func assertAllSignedIn(
        _ tokens: KeyValuePairs<String, String>, defaultID: String, _ message: String = "", line: UInt = #line
    ) async {
        let auth = launch()
        XCTAssertEqual(auth.accountID, defaultID, message, line: line)
        XCTAssertTrue(auth.isSignedIn, message, line: line)
        let others = provider.storedSessions(excluding: defaultID)
        XCTAssertEqual(others.map(\.accountID), tokens.map(\.key).filter { $0 != defaultID }, message, line: line)
        XCTAssertFalse(others.contains(where: \.needsSignIn), message, line: line)
        await assertWidgetFinds(tokens, message, line: line)
        XCTAssertEqual(accountList?.accounts.map(\.id), tokens.map(\.key), message, line: line)
        XCTAssertEqual(accountList?.defaultAccountID, defaultID, message, line: line)
        XCTAssertNil(accountList?.firstSlotAccountID, message, line: line)
    }

    private func assertWidgetFinds(
        _ tokens: KeyValuePairs<String, String>, _ message: String = "", line: UInt = #line
    ) async {
        XCTAssertEqual(TaskWidgetAccounts.entries(keychain: keychain).map(\.id), tokens.map(\.key), message, line: line)
        for (accountID, token) in tokens {
            let found = try? await WidgetGoogleAccessTokenProvider(keychain: keychain, accountID: accountID).validAccessToken()
            XCTAssertEqual(found, token, "\(message) \(accountID)", line: line)
        }
    }

    private func seedForkAccounts() throws {
        try F.seedAccount(keychain, F.first, email: AccountTestData.emailA)
        try F.seedAccount(keychain, F.second, email: AccountTestData.emailB)
        try F.seedIndex(keychain, [F.second, F.first], defaultAccountID: F.first)
    }

    private var forkTokens: KeyValuePairs<String, String> {
        [F.second: "access-\(F.second)", F.first: "access-\(F.first)"]
    }

    /// As upstream's storage leaves it: the first account in the original
    /// items, the second under its own, both only listed in `accounts`.
    private func seedUpstreamAccounts(in keychain: InMemoryKeychainService) throws {
        try F.seedUnqualified(keychain, email: AccountTestData.emailA, sub: F.first)
        try F.seedAccount(keychain, F.second, email: AccountTestData.emailB)
        try keychain.delete(key: F.accountKey(F.profileKey, F.second))
        let list = GoogleAccountList(
            accounts: [
                GoogleAccount(id: F.first, email: AccountTestData.emailA),
                GoogleAccount(id: F.second, email: AccountTestData.emailB),
            ],
            defaultAccountID: F.first, firstSlotAccountID: F.first
        )
        try keychain.save(key: GoogleAccountStore.accountsKey, data: JSONEncoder().encode(list))
    }

    private var upstreamTokens: KeyValuePairs<String, String> {
        [F.first: "access-1", F.second: "access-\(F.second)"]
    }

    // MARK: - From the fork's last version

    func testAccountsOfTheForkStaySignedInAndNoTokenChanges() async throws {
        try seedForkAccounts()
        let before = keychain.snapshot()
        await assertWidgetFinds(forkTokens, "widget before the app")

        await assertAllSignedIn(forkTokens, defaultID: F.first, "first launch")
        let afterFirst = keychain.snapshot()
        XCTAssertEqual(afterFirst.filter { $0.key != GoogleAccountStore.accountsKey }, before, "only `accounts` is new")
        XCTAssertEqual(accountList?.accounts.map(\.email), [AccountTestData.emailB, AccountTestData.emailA])

        await assertAllSignedIn(forkTokens, defaultID: F.first, "second launch")
        XCTAssertEqual(keychain.snapshot(), afterFirst)
    }

    func testAChangeMadeByTheOlderVersionWins() async throws {
        try seedForkAccounts()
        launch()
        // Going back to the old version, which removes one account.
        try F.seedIndex(keychain, [F.second], defaultAccountID: F.second)
        for key in F.accountKeys(F.first) { try keychain.delete(key: key) }

        await assertAllSignedIn([F.second: "access-\(F.second)"], defaultID: F.second)
    }

    func testAnAccountListThatCannotBeWrittenDoesNotSignAnyoneOut() async throws {
        try seedForkAccounts()

        let auth = launch(on: CrashingKeychainService(base: keychain, mutationsBeforeCrash: 0))

        XCTAssertTrue(auth.isSignedIn)
        await assertAllSignedIn(forkTokens, defaultID: F.first, "next launch")
    }

    func testAnUnreadableAccountListIsLeftAlone() async throws {
        try seedForkAccounts()
        try keychain.save(key: GoogleAccountStore.accountsKey, string: "damaged")

        XCTAssertTrue(launch().isSignedIn)

        await assertWidgetFinds(forkTokens)
        XCTAssertEqual(try keychain.readString(key: GoogleAccountStore.accountsKey), "damaged")

        // Accounts can still be added and put in order.
        let third = "100000000000000000003"
        respond(accountID: third, email: AccountTestData.emailC)
        let added = try await provider.signInAccount()
        XCTAssertEqual(added.accountID, third)
        provider.saveOrder([third, F.first, F.second])
        XCTAssertEqual(provider.accountOrder, [third, F.first, F.second])
        XCTAssertTrue(launch().isSignedIn)
    }

    // MARK: - From upstream's storage

    func testAnAccountInTheOriginalItemsStaysSignedIn() async throws {
        try seedUpstreamAccounts(in: keychain)
        await assertWidgetFinds(upstreamTokens, "widget before the app")

        await assertAllSignedIn(upstreamTokens, defaultID: F.first, "first launch")
        XCTAssertEqual(accountList?.accounts.map(\.email), [AccountTestData.emailA, AccountTestData.emailB])
        XCTAssertNil(try keychain.readString(key: F.refreshKey))
        let afterFirst = keychain.snapshot()

        await assertAllSignedIn(upstreamTokens, defaultID: F.first, "second launch")
        XCTAssertEqual(keychain.snapshot(), afterFirst)
    }

    /// Killed after any number of writes, nobody is signed out.
    func testMovingTheFirstAccountCanBeInterruptedAnywhere() async throws {
        try seedUpstreamAccounts(in: keychain)
        let counter = CrashingKeychainService(base: keychain, mutationsBeforeCrash: nil)
        launch(on: counter)
        XCTAssertGreaterThan(counter.mutationCount, 5)

        for writes in 0..<counter.mutationCount {
            keychain = InMemoryKeychainService()
            try seedUpstreamAccounts(in: keychain)
            launch(on: CrashingKeychainService(base: keychain, mutationsBeforeCrash: writes))

            await assertWidgetFinds(upstreamTokens, "widget, killed after \(writes)")
            await assertAllSignedIn(upstreamTokens, defaultID: F.first, "killed after \(writes)")
        }
    }

    // MARK: - New sign-ins

    func testNewSignInsStaySignedInAtTheNextLaunches() async throws {
        respond(accountID: F.first, email: AccountTestData.emailA)
        let auth = GoogleAuthService(
            keychain: keychain, legacyKeychain: InMemoryKeychainService(),
            session: MockURLProtocol.mockSession(), webAuthenticator: ApprovingAuthenticator()
        )
        try await auth.signIn()
        XCTAssertEqual(auth.accountID, F.first)
        await assertAllSignedIn([F.first: "new-\(F.first)"], defaultID: F.first, "first launch")
        await assertAllSignedIn([F.first: "new-\(F.first)"], defaultID: F.first, "second launch")

        respond(accountID: F.second, email: AccountTestData.emailB)
        let added = try await provider.signInAccount()
        XCTAssertEqual(added.accountID, F.second)
        let both: KeyValuePairs = [F.first: "new-\(F.first)", F.second: "new-\(F.second)"]
        await assertAllSignedIn(both, defaultID: F.first, "first launch with two")
        await assertAllSignedIn(both, defaultID: F.first, "second launch with two")
    }

    func testRemovingTheLastAccountLeavesNoList() async throws {
        try F.seedAccount(keychain, F.first)
        try F.seedIndex(keychain, [F.first], defaultAccountID: F.first)

        launch().signOut(includingPendingSignIn: true)

        XCTAssertEqual(keychain.snapshot(), [:])
        XCTAssertFalse(launch().isSignedIn)
    }

    /// Unsigned builds have one Keychain location for everything.
    func testSigningOneAccountOutWithASingleLocationKeepsTheOthers() async throws {
        try seedForkAccounts()

        GoogleAuthService(keychain: keychain, legacyKeychain: keychain, startingLocation: .account(F.second)).signOut()

        await assertAllSignedIn([F.first: "access-\(F.first)"], defaultID: F.first)
    }

    private func respond(accountID: String, email: String) {
        MockURLProtocol.requestHandler = { request in
            let json = request.url?.absoluteString == Constants.googleTokenURL
                ? #"{"access_token":"new-\#(accountID)","refresh_token":"refresh","expires_in":3600,"token_type":"Bearer"}"#
                : #"{"email":"\#(email)","sub":"\#(accountID)"}"#
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(json.utf8))
        }
    }
}

@MainActor
private final class ApprovingAuthenticator: WebAuthenticating {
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
