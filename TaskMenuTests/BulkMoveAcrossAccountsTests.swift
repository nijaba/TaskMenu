import XCTest
@testable import TaskMenu

/// Moving a multi-selection: tasks only move within their own account, so
/// "Move N to" offers that account's lists, and nothing when the selection
/// (in a view that mixes accounts) spans two accounts.
@MainActor
final class BulkMoveAcrossAccountsTests: XCTestCase {
    private typealias D = AccountTestData

    private var userDefaults: UserDefaults!
    private var suiteName: String!

    override func setUp() async throws {
        suiteName = "dev.crazytan.TaskMenu.tests.bulkmove.\(UUID().uuidString)"
        userDefaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() async throws {
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    private func makeState() async -> AppState {
        let apiA = AccountFakeTasksAPI(
            lists: [D.list("a1", "Inbox"), D.list("a2", "Errands")],
            tasksByListID: ["a1": [D.task("a1-t1"), D.task("a1-t2")], "a2": [D.task("a2-t1")]]
        )
        let apiB = AccountFakeTasksAPI(
            lists: [D.list("b1", "Work"), D.list("b2", "Team")],
            tasksByListID: ["b1": [D.task("b1-t1")]]
        )
        let state = AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService(), legacyKeychain: InMemoryKeychainService()),
            api: apiA,
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService(),
            accountProvider: FakeGoogleAccountProvider(accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA),
            accountSessions: [
                GoogleAccountSession(accountID: D.accountA, email: D.emailA, api: apiA),
                GoogleAccountSession(accountID: D.accountB, email: D.emailB, api: apiB),
            ]
        )
        await state.loadTaskLists()
        return state
    }

    private func showView(_ members: [SavedViewAccountMember], in state: AppState) async {
        let view = SavedView(
            id: UUID(), name: "Mixed", members: members, searchText: "",
            showsCompleted: true, sort: .byList, defaultListID: "a1"
        )
        state.saveView(view)
        await state.selectView(view.id)
    }

    private func tasks(_ ids: [String], in state: AppState) -> [TaskItem] {
        ids.compactMap { id in state.primaryPane.tasks.first { $0.id == id } }
    }

    func testAListOffersOnlyItsOwnAccountsOtherLists() async {
        let state = await makeState()
        await state.selectList("a1")

        let destinations = state.bulkMoveDestinations(for: tasks(["a1-t1", "a1-t2"], in: state), in: state.primaryPane)
        XCTAssertEqual(destinations.map(\.id), ["a2"])
    }

    func testAViewSelectionInOneAccountOffersThatAccount() async {
        let state = await makeState()
        await showView([
            SavedViewAccountMember(accountID: D.accountA, includesAllLists: true, listIDs: []),
            SavedViewAccountMember(accountID: D.accountB, includesAllLists: true, listIDs: []),
        ], in: state)

        let destinations = state.bulkMoveDestinations(for: tasks(["a1-t1", "a2-t1"], in: state), in: state.primaryPane)
        XCTAssertEqual(destinations.map(\.id), ["a1", "a2"], "each list still holds a task the other can move to")
    }

    func testAViewSelectionAcrossAccountsOffersNothing() async {
        let state = await makeState()
        await showView([
            SavedViewAccountMember(accountID: D.accountA, includesAllLists: true, listIDs: []),
            SavedViewAccountMember(accountID: D.accountB, includesAllLists: true, listIDs: []),
        ], in: state)

        let destinations = state.bulkMoveDestinations(for: tasks(["a1-t1", "b1-t1"], in: state), in: state.primaryPane)
        XCTAssertTrue(destinations.isEmpty)
    }
}
