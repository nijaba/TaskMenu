import XCTest
@testable import TaskMenu

/// The widget reads and refreshes the default account's Keychain items, and
/// a definitive rejection expires only that account's tokens.
final class WidgetAccountKeychainTests: XCTestCase {
    private typealias F = AccountKeychainFixtures

    private var tempDirectory: URL!

    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WidgetAccountKeychainTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        MockURLProtocol.reset()
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
        super.tearDown()
    }

    private func makeProvider(_ keychain: InMemoryKeychainService) -> WidgetGoogleAccessTokenProvider {
        WidgetGoogleAccessTokenProvider(
            keychain: keychain,
            refresher: GoogleTokenRefresher(session: MockURLProtocol.mockSession())
        )
    }

    private func twoAccounts(defaultExpired: Bool = false) throws -> InMemoryKeychainService {
        let keychain = InMemoryKeychainService(accessGroup: "shared-group")
        try F.seedAccount(keychain, F.first)
        try F.seedAccount(
            keychain, F.second,
            expiration: defaultExpired ? Date(timeIntervalSince1970: 1) : Date().addingTimeInterval(3600)
        )
        try F.seedIndex(keychain, [F.first, F.second], defaultAccountID: F.second)
        return keychain
    }

    func testTheWidgetReadsTheDefaultAccount() async throws {
        let keychain = try twoAccounts()

        let token = try await makeProvider(keychain).validAccessToken()

        XCTAssertEqual(token, "access-\(F.second)")
        XCTAssertTrue(MockURLProtocol.requestLog.isEmpty)
    }

    func testTheWidgetRefreshesUnderTheDefaultAccount() async throws {
        let keychain = try twoAccounts(defaultExpired: true)
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"access_token":"refreshed","expires_in":3600,"token_type":"Bearer"}"#.utf8))
        }

        let token = try await makeProvider(keychain).validAccessToken()

        XCTAssertEqual(token, "refreshed")
        let body = try XCTUnwrap(MockURLProtocol.requestLog.first)
        XCTAssertEqual(body.url?.absoluteString, Constants.googleTokenURL)
        XCTAssertEqual(try keychain.readString(key: F.accountKey(F.accessKey, F.second)), "refreshed")
        XCTAssertEqual(try keychain.readString(key: F.accountKey(F.accessKey, F.first)), "access-\(F.first)")
        XCTAssertNil(try keychain.readString(key: F.accessKey))
    }

    /// The account stays listed, as in the app, so TaskMenu can show it as
    /// needing to sign in again instead of losing it.
    func testADefinitiveRejectionExpiresOnlyTheDefaultAccount() async throws {
        let keychain = try twoAccounts(defaultExpired: true)
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"error":"invalid_grant"}"#.utf8))
        }

        do {
            _ = try await makeProvider(keychain).validAccessToken()
            XCTFail("Expected APIError.unauthorized")
        } catch APIError.unauthorized {}

        XCTAssertNil(try keychain.readString(key: F.accountKey(F.refreshKey, F.second)))
        XCTAssertEqual(try keychain.readString(key: F.accountKey(F.refreshKey, F.first)), "refresh-\(F.first)")
        XCTAssertEqual(F.readIndex(keychain)?.accountIDs, [F.first, F.second])
        XCTAssertNotNil(try keychain.read(key: F.accountKey(F.profileKey, F.second)))
    }

    func testTimelineAuthRejectionRemovesOnlyTheDefaultAccount() async throws {
        let keychain = try twoAccounts()
        let store = TaskWidgetSnapshotStore(directoryURL: tempDirectory)
        try store.setAuthentication(.signedIn)
        let api = FakeTasksAPI()
        api.listTasksResult = .failure(APIError.unauthorized)

        let content = await TaskWidgetTimelineLoader.loadLive(
            listID: "list-1", listTitle: "Errands", sortOrder: .myOrder, rowBudget: 6,
            store: store, keychain: keychain, api: api
        )

        XCTAssertEqual(content.status, .signedOut)
        XCTAssertNil(try keychain.readString(key: F.accountKey(F.refreshKey, F.second)))
        XCTAssertEqual(try keychain.readString(key: F.accountKey(F.refreshKey, F.first)), "refresh-\(F.first)")
    }
}
