import XCTest
@testable import TaskMenu

/// Each widget shows one account: its settings list the accounts (by email)
/// and that account's lists, and it reads, refreshes and completes with that
/// account's credentials. Accounts are made up; emails are example.com.
final class WidgetMultiAccountTests: XCTestCase {
    private typealias F = AccountKeychainFixtures

    private var tempDirectory: URL!

    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WidgetMultiAccountTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        MockURLProtocol.reset()
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
        super.tearDown()
    }

    /// Two accounts, `second` the default, both with valid tokens.
    private func twoAccounts() throws -> InMemoryKeychainService {
        let keychain = InMemoryKeychainService(accessGroup: "shared-group")
        let valid = Date().addingTimeInterval(3600)
        try F.seedAccount(keychain, F.first, expiration: valid, email: "first@example.com")
        try F.seedAccount(keychain, F.second, expiration: valid, email: "second@example.com")
        try F.seedIndex(keychain, [F.first, F.second], defaultAccountID: F.second)
        return keychain
    }

    /// Signed in, with "a1" in `first`, "b1" and "b2" in `second`.
    private func twoAccountStore() throws -> TaskWidgetSnapshotStore {
        let store = TaskWidgetSnapshotStore(directoryURL: tempDirectory)
        try store.setAuthentication(.signedIn)
        let task = TaskWidgetTaskSnapshot(id: "t1", title: "Task", position: "1")
        try store.replaceList(
            TaskWidgetListSnapshot(id: "a1", title: "Work", refreshedAt: Date(timeIntervalSince1970: 1), tasks: [task], accountID: F.first),
            requestStartedAt: Date(timeIntervalSince1970: 1)
        )
        try store.replaceList(
            TaskWidgetListSnapshot(id: "b1", title: "Home", refreshedAt: Date(timeIntervalSince1970: 1), tasks: [task], accountID: F.second),
            requestStartedAt: Date(timeIntervalSince1970: 1)
        )
        try store.replaceList(
            TaskWidgetListSnapshot(id: "b2", title: "Errands", refreshedAt: Date(timeIntervalSince1970: 1), accountID: F.second),
            requestStartedAt: Date(timeIntervalSince1970: 1)
        )
        return store
    }

    private func task(_ id: String) -> TaskItem {
        TaskItem(id: id, title: "Task \(id)", notes: nil, status: .needsAction, due: nil, selfLink: nil, parent: nil, position: "1", updated: nil)
    }

    // MARK: - Account choices

    func testTheAccountChoicesAreTheIndexInOrderWithEmails() throws {
        let keychain = try twoAccounts()

        let entries = TaskWidgetAccounts.entries(keychain: keychain)

        XCTAssertEqual(entries, [
            TaskWidgetAccountEntry(id: F.first, email: "first@example.com"),
            TaskWidgetAccountEntry(id: F.second, email: "second@example.com"),
        ])
        XCTAssertEqual(TaskWidgetAccounts.defaultEntry(keychain: keychain)?.id, F.second)
    }

    /// A view's row from a list saved before accounts were recorded goes to
    /// the default account, here not the first one.
    func testAnOlderListsRowInAViewCompletesInTheDefaultAccount() throws {
        let keychain = try twoAccounts()
        let viewID = "6F1C2A3B-0000-4000-8000-000000000002"
        var snapshot = TaskWidgetSnapshot(
            generatedAt: Date(), authentication: .signedIn, defaultListID: "old",
            lists: [TaskWidgetListSnapshot(
                id: "old", title: "Old", refreshedAt: Date(),
                tasks: [TaskWidgetTaskSnapshot(id: "t1", title: "Task", position: "1")]
            )]
        )
        snapshot.views = [TaskWidgetViewSnapshot(
            id: viewID, name: "Focus",
            members: [TaskWidgetViewMember(accountID: F.second, includesAllLists: true, listIDs: [])],
            searchText: "", sort: SavedViewSort.title.rawValue, isSortReversed: false
        )]

        let content = TaskWidgetTimelineLoader.viewContent(
            viewID: viewID, viewTitle: nil, snapshot: snapshot,
            accountOrder: TaskWidgetAccounts.entries(keychain: keychain).map(\.id),
            defaultAccountID: TaskWidgetAccounts.defaultEntry(keychain: keychain)?.id,
            rowBudget: 5
        )

        let row = try XCTUnwrap(content.projection?.rows.first)
        XCTAssertEqual(content.completionTarget(for: row)?.listID, "old")
        XCTAssertEqual(content.completionTarget(for: row)?.accountID, F.second)
    }

    func testNoIndexMeansNoAccountChoices() {
        let keychain = InMemoryKeychainService(accessGroup: "shared-group")

        XCTAssertEqual(TaskWidgetAccounts.entries(keychain: keychain), [])
        XCTAssertNil(TaskWidgetAccounts.defaultEntry(keychain: keychain))
    }

    // MARK: - Lists of the chosen account

    func testTheListChoicesAreTheChosenAccountsLists() throws {
        let snapshot = try twoAccountStore().read()

        let first = TaskWidgetListCatalog.suggestedEntries(in: snapshot, accountID: F.first, defaultAccountID: F.second)
        let second = TaskWidgetListCatalog.suggestedEntries(in: snapshot, accountID: F.second, defaultAccountID: F.second)

        XCTAssertEqual(first.map(\.id), ["a1"])
        XCTAssertEqual(second.map(\.id), ["b1", "b2"])
    }

    func testListsSavedWithoutAnAccountBelongToTheDefaultAccount() throws {
        let store = TaskWidgetSnapshotStore(directoryURL: tempDirectory)
        try store.replaceList(TaskWidgetListSnapshot(id: "old", title: "Old"), requestStartedAt: Date(timeIntervalSince1970: 1))
        let snapshot = store.read()

        XCTAssertEqual(
            TaskWidgetListCatalog.suggestedEntries(in: snapshot, accountID: F.second, defaultAccountID: F.second).map(\.id),
            ["old"]
        )
        XCTAssertEqual(
            TaskWidgetListCatalog.suggestedEntries(in: snapshot, accountID: F.first, defaultAccountID: F.second).map(\.id),
            []
        )
    }

    func testNoAccountChosenListsEveryAccountsLists() throws {
        let snapshot = try twoAccountStore().read()

        let entries = TaskWidgetListCatalog.suggestedEntries(in: snapshot, accountID: nil, defaultAccountID: F.second)

        XCTAssertEqual(entries.map(\.id), ["a1", "b1", "b2"])
    }

    func testTheDefaultListIsTheChosenAccountsOwn() throws {
        let store = try twoAccountStore()
        try store.setDefaultListID("b1")
        let snapshot = store.read()

        XCTAssertEqual(TaskWidgetListCatalog.defaultEntry(in: snapshot, accountID: F.second, defaultAccountID: F.second)?.id, "b1")
        // The app's selected list is another account's: the first of this one.
        XCTAssertEqual(TaskWidgetListCatalog.defaultEntry(in: snapshot, accountID: F.first, defaultAccountID: F.second)?.id, "a1")
    }

    // MARK: - Which account a widget uses

    func testAChosenAccountIsUsed() throws {
        let keychain = try twoAccounts()
        let snapshot = try twoAccountStore().read()

        let resolution = TaskWidgetAccounts.resolve(configuredAccountID: F.first, listID: "a1", snapshot: snapshot, keychain: keychain)

        XCTAssertEqual(resolution, .account(F.first))
    }

    func testARemovedAccountIsReported() throws {
        let keychain = try twoAccounts()
        let snapshot = try twoAccountStore().read()

        let resolution = TaskWidgetAccounts.resolve(
            configuredAccountID: "100000000000000000009", listID: "a1", snapshot: snapshot, keychain: keychain
        )

        XCTAssertEqual(resolution, .removed)
    }

    /// Widgets added before accounts could be chosen have none: they follow
    /// their list's account, so a list of another account still loads.
    func testAWidgetWithoutAnAccountUsesItsListsAccount() throws {
        let keychain = try twoAccounts()
        let snapshot = try twoAccountStore().read()

        XCTAssertEqual(
            TaskWidgetAccounts.resolve(configuredAccountID: nil, listID: "a1", snapshot: snapshot, keychain: keychain),
            .account(F.first)
        )
        XCTAssertEqual(
            TaskWidgetAccounts.resolve(configuredAccountID: nil, listID: "unknown", snapshot: snapshot, keychain: keychain),
            .account(F.second)
        )
    }

    /// The refusal takes the account's lists out of the snapshot: the widget
    /// must not take them for the default account's, nor lose its choice.
    func testAListOfARefusedAccountKeepsAskingToSignIn() throws {
        let keychain = try twoAccounts()
        let store = try twoAccountStore()
        XCTAssertTrue(TaskWidgetAccounts.handleRejection(accountID: F.first, keychain: keychain, store: store))
        let snapshot = store.read()
        func resolve(_ listID: String) -> TaskWidgetAccountResolution {
            TaskWidgetAccounts.resolve(configuredAccountID: nil, listID: listID, snapshot: snapshot, keychain: keychain)
        }
        let mayNeedSignIn = { TaskWidgetAccounts.mayNeedSignIn(forList: $0, in: snapshot, keychain: keychain) }

        XCTAssertEqual(resolve("a1"), .needsSignIn)
        XCTAssertEqual(resolve("b1"), .account(F.second), "the other account goes on")
        let kept = TaskWidgetSourceCatalog.entries(
            for: ["list:a1", "list:b1"], in: snapshot, defaultAccountID: F.second, mayNeedSignIn: mayNeedSignIn
        )
        XCTAssertEqual(kept.map(\.id), ["list:a1", "list:b1"])
        XCTAssertEqual(kept.first?.title, TaskWidgetAccounts.signedOutListTitle)
        XCTAssertEqual(
            TaskWidgetListCatalog.entries(for: ["a1"], in: snapshot, mayNeedSignIn: mayNeedSignIn).map(\.id), ["a1"]
        )
        XCTAssertFalse(
            TaskWidgetSourceCatalog.entries(in: snapshot, accountOrder: [F.first, F.second], defaultAccountID: F.second)
                .contains { $0.id == "list:a1" },
            "but it can't be picked anew"
        )
    }

    func testAWidgetWithoutAnAccountOnAPendingSignInUsesIt() throws {
        let keychain = InMemoryKeychainService(accessGroup: "shared-group")
        try F.seedUnqualified(keychain)

        let resolution = TaskWidgetAccounts.resolve(
            configuredAccountID: nil, listID: "a1", snapshot: .empty(), keychain: keychain
        )

        XCTAssertEqual(resolution, .pending)
    }

    // MARK: - Tokens of the chosen account

    func testTheTokenProviderReadsTheChosenAccount() async throws {
        let keychain = try twoAccounts()
        let provider = WidgetGoogleAccessTokenProvider(
            keychain: keychain,
            refresher: GoogleTokenRefresher(session: MockURLProtocol.mockSession()),
            accountID: F.first
        )

        let token = try await provider.validAccessToken()

        XCTAssertEqual(token, "access-\(F.first)")
        XCTAssertTrue(MockURLProtocol.requestLog.isEmpty)
    }

    func testARejectedRefreshExpiresOnlyThatAccountsTokens() async throws {
        let keychain = try twoAccounts()
        try keychain.save(key: F.accountKey(F.expirationKey, F.first), string: F.expirationString(Date(timeIntervalSince1970: 1)))
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"error":"invalid_grant"}"#.utf8))
        }
        let provider = WidgetGoogleAccessTokenProvider(
            keychain: keychain,
            refresher: GoogleTokenRefresher(session: MockURLProtocol.mockSession()),
            accountID: F.first
        )

        do {
            _ = try await provider.validAccessToken()
            XCTFail("Expected APIError.unauthorized")
        } catch APIError.unauthorized {}

        // Like the app: the account stays listed, ready to sign in again.
        XCTAssertNil(try keychain.readString(key: F.accountKey(F.refreshKey, F.first)))
        XCTAssertNil(try keychain.readString(key: F.accountKey(F.accessKey, F.first)))
        XCTAssertNotNil(try keychain.read(key: F.accountKey(F.profileKey, F.first)))
        XCTAssertEqual(F.readIndex(keychain)?.accountIDs, [F.first, F.second])
        XCTAssertEqual(try keychain.readString(key: F.accountKey(F.refreshKey, F.second)), "refresh-\(F.second)")
    }

    // MARK: - Timeline

    func testALiveLoadKeepsTheListsAccount() async throws {
        let keychain = try twoAccounts()
        let store = try twoAccountStore()
        let api = FakeTasksAPI()
        api.listTasksResult = .success([task("fresh")])

        let content = await TaskWidgetTimelineLoader.loadLive(
            listID: "a1", listTitle: "Work", sortOrder: .myOrder, rowBudget: 6,
            store: store, keychain: keychain, api: api, accountID: F.first
        )

        XCTAssertEqual(content.status, .live)
        XCTAssertEqual(content.accountID, F.first)
        let stored = try XCTUnwrap(store.read().lists.first { $0.id == "a1" })
        XCTAssertEqual(stored.accountID, F.first)
        XCTAssertEqual(stored.tasks.map(\.id), ["fresh"])
    }

    func testARejectionDropsOnlyThatAccountsListsAndTokens() async throws {
        let keychain = try twoAccounts()
        let store = try twoAccountStore()
        let api = FakeTasksAPI()
        api.listTasksResult = .failure(APIError.unauthorized)

        let content = await TaskWidgetTimelineLoader.loadLive(
            listID: "a1", listTitle: "Work", sortOrder: .myOrder, rowBudget: 6,
            store: store, keychain: keychain, api: api, accountID: F.first
        )

        XCTAssertEqual(content.status, .signedOut)
        let snapshot = store.read()
        XCTAssertEqual(snapshot.authentication, .signedIn)
        XCTAssertEqual(snapshot.lists.map(\.id), ["b1", "b2"])
        XCTAssertNil(try keychain.readString(key: F.accountKey(F.refreshKey, F.first)))
        XCTAssertEqual(try keychain.readString(key: F.accountKey(F.refreshKey, F.second)), "refresh-\(F.second)")
        XCTAssertEqual(F.readIndex(keychain)?.accountIDs, [F.first, F.second])
    }

    func testARejectionOfTheLastSignedInAccountClearsTheWidget() async throws {
        let keychain = try twoAccounts()
        try GoogleAccountKeychain(keychain: keychain).expireTokens(of: F.second)
        let store = try twoAccountStore()
        let api = FakeTasksAPI()
        api.listTasksResult = .failure(APIError.unauthorized)

        _ = await TaskWidgetTimelineLoader.loadLive(
            listID: "a1", listTitle: "Work", sortOrder: .myOrder, rowBudget: 6,
            store: store, keychain: keychain, api: api, accountID: F.first
        )

        XCTAssertEqual(store.read(), .empty(generatedAt: store.read().generatedAt))
    }

    // MARK: - Completing a task

    func testARejectedCompletionDropsOnlyThatAccount() async throws {
        let keychain = try twoAccounts()
        let store = try twoAccountStore()
        let api = FakeTasksAPI()
        api.setTaskCompletedResults["t1"] = .failure(APIError.unauthorized)

        let outcome = await TaskWidgetCompletionCoordinator.complete(
            listID: "a1", taskID: "t1", store: store, keychain: keychain, api: api, accountID: F.first
        )

        XCTAssertEqual(outcome.result, .authFailure)
        XCTAssertEqual(store.read().lists.map(\.id), ["b1", "b2"])
        XCTAssertNil(try keychain.readString(key: F.accountKey(F.refreshKey, F.first)))
        XCTAssertEqual(try keychain.readString(key: F.accountKey(F.refreshKey, F.second)), "refresh-\(F.second)")
    }

    func testACompletionKeepsTheListsAccount() async throws {
        let keychain = try twoAccounts()
        let store = try twoAccountStore()
        let api = FakeTasksAPI()
        api.listTasksResult = .success([])

        let outcome = await TaskWidgetCompletionCoordinator.complete(
            listID: "a1", taskID: "t1", store: store, keychain: keychain, api: api, accountID: F.first
        )

        XCTAssertEqual(outcome.result, .success)
        XCTAssertEqual(store.read().lists.first { $0.id == "a1" }?.accountID, F.first)
    }

    // MARK: - What the app publishes

    func testTheAppPublishesEachListsAccount() throws {
        let store = TaskWidgetSnapshotStore(directoryURL: tempDirectory)
        let publisher = TaskWidgetSnapshotPublisher(store: store)
        var work = TaskList(id: "a1", title: "Work", selfLink: nil, updated: nil)
        work.accountID = F.first
        var home = TaskList(id: "b1", title: "Home", selfLink: nil, updated: nil)
        home.accountID = F.second

        publisher.publishCatalog(authentication: .signedIn, lists: [work, home], defaultListID: "b1")
        publisher.publishList(id: "a1", title: "Work", tasks: [task("t1")], requestStartedAt: Date())

        let lists = store.read().lists
        XCTAssertEqual(lists.first { $0.id == "a1" }?.accountID, F.first)
        XCTAssertEqual(lists.first { $0.id == "b1" }?.accountID, F.second)
    }

    /// A snapshot written before accounts gets them on the next catalog.
    func testTheCatalogFillsInTheAccountOfAnExistingList() throws {
        let store = TaskWidgetSnapshotStore(directoryURL: tempDirectory)
        try store.replaceList(TaskWidgetListSnapshot(id: "a1", title: "Work"), requestStartedAt: Date(timeIntervalSince1970: 1))
        var work = TaskList(id: "a1", title: "Work", selfLink: nil, updated: nil)
        work.accountID = F.first

        TaskWidgetSnapshotPublisher(store: store).publishCatalog(authentication: .signedIn, lists: [work], defaultListID: nil)

        XCTAssertEqual(store.read().lists.first?.accountID, F.first)
    }

    func testOldSnapshotsWithoutAccountsStillDecode() throws {
        let json = #"""
        {"schemaVersion":1,"generatedAt":0,"authentication":"signedIn","defaultListID":"a1",
         "lists":[{"id":"a1","title":"Work","tasks":[]}]}
        """#
        let fileURL = tempDirectory.appendingPathComponent(TaskWidgetConstants.snapshotFileName)
        try Data(json.utf8).write(to: fileURL)

        let snapshot = TaskWidgetSnapshotStore(directoryURL: tempDirectory).read()

        XCTAssertEqual(snapshot.lists.map(\.id), ["a1"])
        XCTAssertNil(snapshot.lists.first?.accountID)
    }
}
