import XCTest
@testable import TaskMenu

/// Several Google accounts in `AppState`: lists from every account shown
/// together, each mutation routed to its list's account, Move to limited to
/// one account, per-account removal and expiry, adding, ordering, the stored
/// pane selections, the menu-bar sum and reminders.
@MainActor
final class AppStateAccountsTests: XCTestCase {
    private typealias D = AccountTestData

    private var userDefaults: UserDefaults!
    private var suiteName: String!
    private var notifications: TestDueDateNotificationService!
    private var apiA: AccountFakeTasksAPI!
    private var apiB: AccountFakeTasksAPI!

    override func setUp() async throws {
        suiteName = "dev.crazytan.TaskMenu.tests.accounts.\(UUID().uuidString)"
        userDefaults = UserDefaults(suiteName: suiteName)
        notifications = TestDueDateNotificationService()
        apiA = AccountFakeTasksAPI(
            lists: [D.list("a1", "Work"), D.list("a2", "Errands")],
            tasksByListID: [
                "a1": [D.task("a1-t1"), D.task("a1-t2"), D.task("a1-done", status: .completed)],
                "a2": [D.task("a2-t1")],
            ]
        )
        apiB = AccountFakeTasksAPI(
            lists: [D.list("b1", "Home")],
            tasksByListID: ["b1": [D.task("b1-t1"), D.task("b1-t2"), D.task("b1-t3")]]
        )
    }

    override func tearDown() async throws {
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    private func sessionA(needsSignIn: Bool = false) -> GoogleAccountSession {
        GoogleAccountSession(accountID: D.accountA, email: D.emailA, api: apiA, needsSignIn: needsSignIn)
    }

    private func sessionB(needsSignIn: Bool = false) -> GoogleAccountSession {
        GoogleAccountSession(accountID: D.accountB, email: D.emailB, api: apiB, needsSignIn: needsSignIn)
    }

    private func makeState(
        sessions: [GoogleAccountSession]? = nil,
        provider: FakeGoogleAccountProvider? = nil
    ) -> AppState {
        AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService(), legacyKeychain: InMemoryKeychainService()),
            api: apiA,
            userDefaults: userDefaults,
            dueDateNotificationService: notifications,
            accountProvider: provider ?? FakeGoogleAccountProvider(
                accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA
            ),
            accountSessions: sessions ?? [sessionA(), sessionB()]
        )
    }

    private func waitUntil(_ condition: @MainActor @escaping () -> Bool) async {
        for _ in 0..<100 {
            if condition() { return }
            await Task.yield()
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    private func waitUntilAsync(_ condition: @escaping () async -> Bool) async {
        for _ in 0..<100 {
            if await condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    // MARK: - Lists from every account

    func testListsFromEveryAccountLoadTogetherTaggedWithTheirAccount() async {
        let state = makeState()
        XCTAssertTrue(state.isSignedIn)

        await state.loadTaskLists()

        XCTAssertEqual(state.taskLists.map(\.id), ["a1", "a2", "b1"])
        XCTAssertEqual(state.taskLists.map(\.accountID), [D.accountA, D.accountA, D.accountB])
        XCTAssertEqual(state.accountEmail(forListID: "b1"), D.emailB)
    }

    func testAccountsAreListedInOrderWithTheDefaultMarked() {
        let provider = FakeGoogleAccountProvider(accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountB)
        let state = makeState(provider: provider)

        XCTAssertEqual(state.accounts, [
            // Each account carries its default color and icon.
            AccountSummary(id: D.accountA, email: D.emailA, isDefault: false, needsSignIn: false,
                          colorHex: AccountPalette.colors[0], iconName: AccountIcon.defaultName),
            AccountSummary(id: D.accountB, email: D.emailB, isDefault: true, needsSignIn: false,
                          colorHex: AccountPalette.colors[1], iconName: AccountIcon.defaultName),
        ])
        XCTAssertTrue(state.hasMultipleAccounts)
    }

    func testOneAccountIsNotMultiple() {
        let state = makeState(sessions: [sessionA()])
        XCTAssertEqual(state.accounts.count, 1)
        XCTAssertFalse(state.hasMultipleAccounts)
    }

    // MARK: - Routing

    func testMutationsGoToTheListsAccount() async throws {
        let state = makeState()
        await state.loadTaskLists()
        await state.selectList("b1")

        _ = await state.addTask(title: "New")
        let task = try XCTUnwrap(state.tasks.first(where: { $0.id == "b1-t1" }))
        await state.toggleTask(task)
        await state.deleteTask(try XCTUnwrap(state.tasks.first(where: { $0.id == "b1-t2" })))

        let callsB = await apiB.recordedCalls()
        let callsA = await apiA.recordedCalls()
        XCTAssertTrue(callsB.contains("createTask:b1"))
        XCTAssertTrue(callsB.contains("updateTask:b1"))
        XCTAssertTrue(callsB.contains("deleteTask:b1"))
        XCTAssertFalse(callsA.contains { $0.hasSuffix(":b1") }, "\(callsA)")
    }

    func testCreateTaskListGoesToTheChosenAccount() async {
        let state = makeState()
        await state.loadTaskLists()

        let list = await state.createTaskList(title: "Garden", accountID: D.accountB)

        XCTAssertEqual(list?.accountID, D.accountB)
        let callsB = await apiB.recordedCalls()
        let callsA = await apiA.recordedCalls()
        XCTAssertTrue(callsB.contains("createTaskList"))
        XCTAssertFalse(callsA.contains("createTaskList"))
    }

    // MARK: - Move to

    func testMoveDestinationsOnlyOfferTheSameAccount() async {
        let state = makeState()
        await state.loadTaskLists()
        await state.selectList("a1")

        XCTAssertEqual(state.moveDestinationLists(in: state.primaryPane).map(\.id), ["a2"])

        await state.selectList("b1")
        XCTAssertEqual(state.moveDestinationLists(in: state.primaryPane).map(\.id), [])
    }

    func testMovingAcrossAccountsIsRefusedWithoutCallingGoogle() async throws {
        let state = makeState()
        await state.loadTaskLists()
        await state.selectList("a1")
        let task = try XCTUnwrap(state.tasks.first(where: { $0.id == "a1-t1" }))

        await state.moveTask(task, toList: "b1")

        XCTAssertNotNil(state.errorMessage)
        XCTAssertTrue(state.tasks.contains { $0.id == "a1-t1" })
        let callsA = await apiA.recordedCalls()
        let callsB = await apiB.recordedCalls()
        XCTAssertFalse((callsA + callsB).contains { $0.hasPrefix("moveTask") })
    }

    // MARK: - Stored selection

    func testPersistedSelectionRoundTrips() {
        let value = AppState.persistedListSelection(listID: "b1", accountID: D.accountB)
        XCTAssertEqual(value, "\(D.accountB):b1")
        XCTAssertEqual(AppState.parsePersistedListSelection(value).listID, "b1")
        XCTAssertEqual(AppState.parsePersistedListSelection(value).accountID, D.accountB)
        XCTAssertEqual(AppState.persistedListSelection(listID: "b1", accountID: nil), "b1")
        XCTAssertEqual(AppState.parsePersistedListSelection("b1").listID, "b1")
        XCTAssertNil(AppState.parsePersistedListSelection("b1").accountID)
    }

    func testAPlainStoredSelectionIsKeptAndRewrittenWithItsAccount() async {
        userDefaults.set("b1", forKey: Constants.UserDefaults.primarySelectedListIdKey)
        let state = makeState()

        await state.loadTaskLists()

        XCTAssertEqual(state.selectedListId, "b1")
        XCTAssertEqual(
            userDefaults.string(forKey: Constants.UserDefaults.primarySelectedListIdKey),
            "\(D.accountB):b1"
        )
    }

    func testAnAccountStoredSelectionIsRestored() async {
        userDefaults.set("\(D.accountB):b1", forKey: Constants.UserDefaults.primarySelectedListIdKey)
        let state = makeState()

        await state.loadTaskLists()

        XCTAssertEqual(state.selectedListId, "b1")
        XCTAssertEqual(state.tasks.map(\.id), ["b1-t1", "b1-t2", "b1-t3"])
    }

    // MARK: - Menu bar count

    func testMenuBarCountSumsEveryAccount() async {
        let state = makeState()
        state.menuBarCounterMode = .openTasks
        defer { state.menuBarCounterMode = .off }

        await state.loadTaskLists()

        // a1: 2 open, a2: 1, b1: 3.
        await waitUntil { state.menuBarPendingCount == 6 }
        XCTAssertEqual(state.menuBarPendingCount, 6)
    }

    // MARK: - Reminders

    func testRemindersNameTheAccountWhenThereAreTwo() async {
        let state = makeState()
        await state.loadTaskLists()
        await state.selectList("b1")

        await waitUntilAsync { [notifications] in
            await notifications!.latestSyncCall()?.list.id == "b1"
        }
        let call = await notifications.latestSyncCall()
        XCTAssertEqual(call?.list.accountID, D.accountB)
        XCTAssertEqual(call?.accountName, D.emailB)
    }

    func testRemindersDoNotNameTheAccountWithOne() async {
        let state = makeState(sessions: [sessionA()])
        await state.loadTaskLists()

        await waitUntilAsync { [notifications] in
            await notifications!.latestSyncCall() != nil
        }
        let call = await notifications.latestSyncCall()
        XCTAssertEqual(call?.list.id, "a1")
        XCTAssertNil(call?.accountName)
    }

    // MARK: - Removing one account

    func testRemovingOneAccountKeepsTheOther() async {
        let provider = FakeGoogleAccountProvider(accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA)
        let state = makeState(provider: provider)
        await state.loadTaskLists()
        await state.selectList("b1")

        await state.removeAccount(D.accountB)

        XCTAssertEqual(provider.removedAccountIDs, [D.accountB])
        XCTAssertEqual(state.accounts.map(\.id), [D.accountA])
        XCTAssertEqual(state.taskLists.map(\.id), ["a1", "a2"])
        XCTAssertTrue(state.isSignedIn)
        XCTAssertEqual(state.selectedListId, "a1")
        XCTAssertNil(state.cachedTasks(forListID: "b1"))
    }

    // MARK: - Expired sign-in on one account

    func testAnExpiredAccountNeedsSignInWhileTheOthersKeepWorking() async {
        await apiB.setRejectsAsUnauthorized(true)
        let state = makeState()

        await state.loadTaskLists()

        XCTAssertTrue(state.isSignedIn)
        XCTAssertEqual(state.taskLists.map(\.id), ["a1", "a2"])
        XCTAssertEqual(state.accounts.first(where: { $0.id == D.accountB })?.needsSignIn, true)
        XCTAssertEqual(state.accounts.first(where: { $0.id == D.accountA })?.needsSignIn, false)
        XCTAssertTrue(state.errorMessage?.contains(D.emailB) == true, state.errorMessage ?? "nil")
    }

    func testAnAccountExpiringMidSessionKeepsTheOthers() async throws {
        let state = makeState()
        await state.loadTaskLists()
        await state.selectList("b1")
        await apiB.setRejectsAsUnauthorized(true)

        _ = await state.addTask(title: "New")

        XCTAssertTrue(state.isSignedIn)
        XCTAssertEqual(state.accounts.first(where: { $0.id == D.accountB })?.needsSignIn, true)
        XCTAssertEqual(state.taskLists.map(\.id), ["a1", "a2"])
        XCTAssertEqual(state.selectedListId, "a1")
    }

    // MARK: - Adding

    func testAddAccountLoadsItsLists() async {
        let provider = FakeGoogleAccountProvider(accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA)
        let apiC = AccountFakeTasksAPI(lists: [D.list("c1", "Club")])
        provider.nextSignIn = GoogleAccountSession(accountID: D.accountC, email: D.emailC, api: apiC)
        let state = makeState(provider: provider)
        await state.loadTaskLists()

        await state.addAccount()

        XCTAssertEqual(state.accounts.map(\.id), [D.accountA, D.accountB, D.accountC])
        XCTAssertTrue(state.taskLists.contains { $0.id == "c1" && $0.accountID == D.accountC })
        XCTAssertFalse(state.isAddingAccount)
    }

    /// The first reminder sync lasts until the system's notification question
    /// is answered; Add Account must be ready for the next account before that.
    func testAddingAnAccountDoesNotWaitForTheNotificationQuestion() async {
        let provider = FakeGoogleAccountProvider(accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA)
        provider.nextSignIn = GoogleAccountSession(
            accountID: D.accountC, email: D.emailC, api: AccountFakeTasksAPI(lists: [D.list("c1", "Club")])
        )
        let service = notifications!
        await service.askQuestion()
        let state = makeState(provider: provider)
        let loading = Task { await state.loadTaskLists() }
        await waitUntilAsync { await service.isWaitingForAnswer }

        let adding = Task { await state.addAccount() }
        await waitUntil { !state.isAddingAccount && state.accounts.count == 3 }

        let isStillAsking = await service.isWaitingForAnswer
        XCTAssertTrue(isStillAsking)
        XCTAssertFalse(state.isAddingAccount)
        XCTAssertFalse(state.isLoading)
        XCTAssertEqual(state.accounts.map(\.id), [D.accountA, D.accountB, D.accountC])
        XCTAssertTrue(state.taskLists.contains { $0.id == "c1" })

        // The reminders follow once it is answered.
        await service.answerQuestion()
        await loading.value
        await adding.value
        await state.waitForNotificationWork()
        let syncCalls = await service.syncCalls
        XCTAssertFalse(syncCalls.isEmpty)
    }

    func testAddingAnAccountAlreadyPresentRefreshesIt() async {
        let provider = FakeGoogleAccountProvider(accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA)
        provider.nextSignIn = sessionB()
        let state = makeState(sessions: [sessionA(), sessionB(needsSignIn: true)], provider: provider)
        await state.loadTaskLists()
        XCTAssertEqual(state.taskLists.map(\.id), ["a1", "a2"])

        await state.addAccount()

        XCTAssertEqual(state.accounts.map(\.id), [D.accountA, D.accountB])
        XCTAssertEqual(state.accounts.last?.needsSignIn, false)
        XCTAssertEqual(state.taskLists.map(\.id), ["a1", "a2", "b1"])
    }

    func testAFailedAddLeavesTheAccountsAlone() async {
        let provider = FakeGoogleAccountProvider(accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA)
        let state = makeState(provider: provider)
        await state.loadTaskLists()

        await state.addAccount()

        XCTAssertEqual(provider.signInCount, 1)
        XCTAssertEqual(state.accounts.map(\.id), [D.accountA, D.accountB])
        XCTAssertNotNil(state.errorMessage)
        XCTAssertTrue(state.isSignedIn)
    }

    // MARK: - Order and default

    func testReorderingAndTheDefaultAreSaved() {
        let provider = FakeGoogleAccountProvider(accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA)
        let state = makeState(provider: provider)

        state.moveAccount(D.accountB, to: 0)
        XCTAssertEqual(state.accounts.map(\.id), [D.accountB, D.accountA])
        XCTAssertEqual(provider.accountOrder, [D.accountB, D.accountA])

        state.applyAccountOrder([D.accountC, D.accountA])
        XCTAssertEqual(state.accountOrder, [D.accountA, D.accountB])
        XCTAssertEqual(provider.accountOrder, [D.accountA, D.accountB])

        state.setDefaultAccount(D.accountB)
        XCTAssertEqual(provider.defaultAccountID, D.accountB)
        XCTAssertEqual(state.accounts.first(where: \.isDefault)?.id, D.accountB)
    }

    /// An editor left open saves to the list it was opened from, whose account
    /// may have been removed meanwhile.
    func testASaveToAnAccountThatLeftGoesToNoOther() async throws {
        let state = makeState()
        await state.loadTaskLists()
        await state.selectList("b1")
        let opened = try XCTUnwrap(state.tasks.first)
        await state.removeAccount(D.accountB)
        var edited = opened
        edited.title = "Changed"

        let outcome = await state.updateTask(edited, openedAs: opened, openedInListID: "b1")

        XCTAssertEqual(outcome, .failed)
        XCTAssertEqual(state.errorMessage, "Changes to “Changed” weren’t saved: its list is no longer here.")
        let calls = await apiA.recordedCalls()
        XCTAssertFalse(calls.contains { $0.hasPrefix("updateTask") })
    }
}
