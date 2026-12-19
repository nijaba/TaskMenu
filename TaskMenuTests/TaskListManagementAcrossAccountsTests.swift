import XCTest
@testable import TaskMenu

/// Renaming and deleting lists with several accounts and with the offline
/// queue: each account's own default list is protected, the request goes to
/// the list's own account, and nothing is offered while edits would queue.
@MainActor
final class TaskListManagementAcrossAccountsTests: XCTestCase {
    private typealias D = AccountTestData

    private var userDefaults: UserDefaults!
    private var suiteName: String!
    private var apiA: AccountFakeTasksAPI!
    private var apiB: AccountFakeTasksAPI!

    override func setUp() async throws {
        suiteName = "dev.crazytan.TaskMenu.tests.listmanagement.\(UUID().uuidString)"
        userDefaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() async throws {
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    private func makeState() async -> AppState {
        apiA = AccountFakeTasksAPI(
            lists: [D.list("a1", "Inbox"), D.list("a2", "Errands")],
            tasksByListID: ["a1": [D.task("a1-t1")], "a2": [D.task("a2-t1")]]
        )
        apiB = AccountFakeTasksAPI(
            lists: [D.list("b1", "Work"), D.list("b2", "Team")],
            tasksByListID: ["b1": [D.task("b1-t1")], "b2": []]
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

    func testEachAccountsFirstListIsItsDefaultAndCannotBeDeleted() async {
        let state = await makeState()

        XCTAssertTrue(state.isDefaultTaskList("a1"))
        XCTAssertTrue(state.isDefaultTaskList("b1"))
        XCTAssertFalse(state.isDefaultTaskList("a2"))
        XCTAssertFalse(state.isDefaultTaskList("b2"))
        XCTAssertFalse(state.canDeleteTaskList("b1"))
        XCTAssertTrue(state.canDeleteTaskList("b2"))
        XCTAssertTrue(state.canManageTaskList("b1"), "a default list can still be renamed")
    }

    func testRenameAndDeleteGoToTheListsOwnAccount() async {
        let state = await makeState()

        let renamed = await state.renameTaskList("b2", to: "Crew")
        let deleted = await state.deleteTaskList("a2")

        XCTAssertTrue(renamed)
        XCTAssertTrue(deleted)
        XCTAssertEqual(state.taskLists.map(\.title), ["Inbox", "Work", "Crew"])
        let callsA = await apiA.recordedCalls()
        let callsB = await apiB.recordedCalls()
        XCTAssertTrue(callsA.contains("deleteTaskList a2"))
        XCTAssertFalse(callsA.contains { $0.hasPrefix("renameTaskList") })
        XCTAssertTrue(callsB.contains("renameTaskList b2"))
        XCTAssertFalse(callsB.contains { $0.hasPrefix("deleteTaskList") })
    }

    #if DEBUG
    /// The offline queue carries no list renames or deletes, so both wait
    /// for the connection and come back with it.
    func testRenameAndDeleteWaitWhileOffline() async {
        let state = await makeState()
        state.forcesOffline = true

        XCTAssertFalse(state.canManageTaskList("a2"))
        XCTAssertFalse(state.canDeleteTaskList("a2"))
        let renamed = await state.renameTaskList("a2", to: "Later")
        let deleted = await state.deleteTaskList("a2")
        XCTAssertFalse(renamed)
        XCTAssertFalse(deleted)
        XCTAssertEqual(state.taskLists.map(\.title), ["Inbox", "Errands", "Work", "Team"])

        state.forcesOffline = false
        XCTAssertTrue(state.canManageTaskList("a2"))
        XCTAssertTrue(state.canDeleteTaskList("a2"))
    }
    #endif
}
