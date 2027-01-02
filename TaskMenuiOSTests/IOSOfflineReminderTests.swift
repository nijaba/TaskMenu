import XCTest
@testable import TaskMenu

/// Opening on saved tasks, reminders for every list, and the refresh in the
/// background.
@MainActor
final class IOSOfflineReminderTests: XCTestCase {
    private let reminders = TestDueDateNotificationService()
    private let api = AccountFakeTasksAPI(
        lists: ["home", "work"].map { TaskList(id: $0, title: $0, selfLink: nil, updated: nil) },
        tasksByListID: ["home": [IOSOfflineReminderTests.task("milk")], "work": [IOSOfflineReminderTests.task("report")]]
    )
    private let clock = TestClock()
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private static func task(_ id: String) -> TaskItem {
        TaskItem(
            id: id, title: id, notes: nil, status: .needsAction,
            due: DateFormatting.formatGoogleTaskDueDate(Date()), selfLink: nil, parent: nil, position: nil, updated: nil
        )
    }

    /// One launch; the next one finds the same saved files.
    private func launch() throws -> AppState {
        let suite = "IOSOfflineReminderTests"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        userDefaults.removePersistentDomain(forName: suite)
        let state = AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService()),
            api: api,
            userDefaults: userDefaults,
            dueDateNotificationService: reminders,
            taskCacheStore: FileTaskCacheStore(directoryURL: directory),
            taskCacheSaveDelay: .zero,
            currentDate: { [clock] in clock.now },
            accountSessions: [GoogleAccountSession(accountID: "1", email: "you@example.com", api: api)]
        )
        AppStateFactory.loadEveryList(in: state)
        return state
    }

    private func loadedState() async throws -> AppState {
        let state = try launch()
        await state.refreshEverything()
        // The sweep in the background gets the lists off screen.
        for _ in 0..<500 where !(await remindedLists().contains("work")) || state.isMenuBarCountSweepInFlight {
            try await Task.sleep(for: .milliseconds(10))
        }
        await state.waitForNotificationWork()
        await state.waitForTaskCacheSave()
        return state
    }

    private func remindedLists(after count: Int = 0) async -> Set<String> {
        Set(await reminders.syncCalls.dropFirst(count).map(\.list.id))
    }

    // MARK: - Saved tasks

    func testOpensOnTheSavedTasksOfEveryListWhenOffline() async throws {
        _ = try await loadedState()
        await api.setOffline(true)

        let state = try launch()
        XCTAssertEqual(state.taskLists.map(\.id), ["home", "work"])
        XCTAssertEqual(state.tasks.map(\.id), ["milk"])
        await state.refreshEverything()
        XCTAssertEqual(state.statusLine()?.kind, .offline)
        await state.selectList("work")
        XCTAssertEqual(state.tasks.map(\.id), ["report"])
        XCTAssertNil(state.errorMessage)
    }

    func testSaysHowOldTheSavedTasksAreWhenOpenedOffline() async throws {
        clock.now -= 5 * 60
        _ = try await loadedState()
        await api.setOffline(true)
        clock.now += 5 * 60

        let state = try launch()
        await state.loadTaskLists()
        XCTAssertEqual(state.statusNote?.text, "Offline. Updated 5 min ago.")
    }

    func testOfflineSwitchOpensOnSavedTasks() async {
        let state = AppStateFactory.testing(LaunchOptions(isTesting: true, isOffline: true))
        XCTAssertFalse(state.taskLists.isEmpty)
        await state.refreshEverything()
        XCTAssertEqual(state.statusLine()?.text.contains("showing tasks saved"), true)
    }

    // MARK: - Reminders

    func testListsOffScreenGetReminders() async throws {
        _ = try await loadedState()
        let lists = await remindedLists()
        XCTAssertEqual(lists, ["home", "work"])
    }

    func testAListDeletedElsewhereLosesItsReminders() async throws {
        let state = try await loadedState()
        try await api.deleteTaskList(listId: "work")
        await state.refreshEverything()
        let removed = await reminders.removedAllForListIDs
        XCTAssertEqual(removed, ["work"])
    }

    func testAReminderTapFindsItsTask() {
        let requests = OpenRequests()
        requests.open(identifier: "something.else")
        XCTAssertNil(requests.target)
        requests.open(identifier: DueDateNotificationService.identifier(forTaskID: "t", listID: "l", accountID: "1"))
        XCTAssertEqual(requests.target, OpenRequests.Target(selection: .list("l"), taskID: "t"))
    }

    func testATaskCreatedOfflineGetsAReminderAtOnce() async throws {
        let state = try await loadedState()
        await api.setOffline(true)
        let created = await state.addTask(title: "Offline", notes: nil, due: Self.task("x").due)
        let temporaryID = try XCTUnwrap(created?.id)
        var reminded = false
        for _ in 0..<500 where !reminded {
            reminded = await reminders.syncCalls.last { $0.list.id == "home" }?.tasks.contains { $0.id == temporaryID } == true
            if !reminded { try await Task.sleep(for: .milliseconds(10)) }
        }
        XCTAssertTrue(reminded)

        await api.setOffline(false)
        await state.syncPendingEdits()
        await state.refreshEverything()
        let replaced = await reminders.replacedIDs[temporaryID]
        XCTAssertEqual(replaced, state.syncedTaskIDs[temporaryID])
        XCTAssertNotNil(replaced)
    }

    /// An account that must sign in again has no lists here any more.
    func testRemovingAnAccountRemovesAllItsReminders() async throws {
        let other = AccountFakeTasksAPI(lists: [])
        let state = AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService()),
            api: api,
            userDefaults: try XCTUnwrap(UserDefaults(suiteName: "IOSOfflineReminderTests")),
            dueDateNotificationService: reminders,
            accountSessions: [
                GoogleAccountSession(accountID: "1", email: "you@example.com", api: api),
                GoogleAccountSession(accountID: "2", email: "work@example.com", api: other),
            ]
        )
        await other.setRejectsAsUnauthorized(true)
        await state.refreshEverything()
        await state.removeAccount("2")
        let removed = await reminders.removedAccountIDs
        XCTAssertEqual(removed, ["2"])
    }

    // MARK: - Background refresh

    /// iOS can end a refresh at any list; the ones before have their reminders.
    func testAnInterruptedBackgroundRefreshKeepsWhatItLoaded() async throws {
        _ = try await loadedState()
        await api.stall(listID: "work")
        let before = await reminders.syncCalls.count
        let state = try launch()
        let refresh = Task { await state.refreshInBackground() }
        for _ in 0..<500 where await reminders.syncCalls.count == before { try await Task.sleep(for: .milliseconds(10)) }
        refresh.cancel()
        await refresh.value
        let lists = await remindedLists(after: before)
        XCTAssertEqual(lists, ["home"])
    }

    func testSendingWaitingEditsInTheBackgroundFetchesEachListOnce() async throws {
        let state = try await loadedState()
        // Every list was fetched longer ago than a return to the app skips.
        clock.now += 6 * 60
        await api.setOffline(true)
        await state.addTask(title: "Offline")
        await api.setOffline(false)
        let before = await api.fetchedLists.count
        await state.refreshInBackground()
        let fetched = await Array(api.fetchedLists.dropFirst(before))
        XCTAssertEqual(state.pendingEditCount, 0)
        // Before a new task is sent, its list is asked for what Google has.
        XCTAssertEqual(fetched.first, "home")
        XCTAssertEqual(fetched.dropFirst().sorted(), ["home", "work"])
    }

    func testASecondListWithoutRoomIsNotFetched() async throws {
        let state = try await loadedState()
        state.hasRoomForSecondaryPane = false
        state.sideBySideListsEnabled = true
        await state.selectList("work", in: state.secondaryPane)
        XCTAssertEqual(state.visiblePanes.map(\.id), [.primary])

        let before = await api.fetchedLists.count
        await state.refreshTasks()
        let fetched = await Array(api.fetchedLists.dropFirst(before))
        XCTAssertEqual(fetched, ["home"])

        state.hasRoomForSecondaryPane = true
        XCTAssertEqual(state.visiblePanes.map(\.id), [.primary, .secondary])
        XCTAssertEqual(state.secondaryPane.tasks.map(\.id), ["report"], "at once")
        for _ in 0..<500 where !(await api.fetchedLists.dropFirst(before).contains("work")) {
            try await Task.sleep(for: .milliseconds(10))
        }
        let all = await Array(api.fetchedLists.dropFirst(before))
        XCTAssertTrue(all.contains("work"))
    }

    /// iOS can launch the app after a restart, before the first unlock.
    func testALockedKeychainKeepsTheSavedTasks() async throws {
        _ = try await loadedState()
        let cache = FileTaskCacheStore(directoryURL: directory)
        XCTAssertNotNil(cache.load(accountID: "1"))
        func launchSignedOut(accountListError: (any Error)?) throws -> AppState {
            AppState(
                authService: GoogleAuthService(keychain: InMemoryKeychainService(), legacyKeychain: nil),
                userDefaults: try XCTUnwrap(UserDefaults(suiteName: "IOSOfflineReminderTests")),
                dueDateNotificationService: reminders,
                taskCacheStore: cache,
                accountProvider: KeychainGoogleAccountProvider(keychain: UnreadableKeychain(error: accountListError))
            )
        }

        XCTAssertFalse(try launchSignedOut(accountListError: KeychainError.readFailed(errSecInteractionNotAllowed)).isSignedIn)
        XCTAssertNotNil(cache.load(accountID: "1"))
        XCTAssertFalse(try launchSignedOut(accountListError: nil).isSignedIn)
        XCTAssertNil(cache.load(accountID: "1"), "really signed out")
    }

    /// The refresh token was revoked, and iOS ended the app since.
    func testALostSignInIsFinishedOnTheNextLaunch() async throws {
        let keychain = InMemoryKeychainService()
        try GoogleAccountKeychain(keychain: keychain).writeIndex(GoogleAccountIndex(
            accountIDs: [AccountTestData.accountA], defaultAccountID: AccountTestData.accountA
        ))
        let cache = FileTaskCacheStore(directoryURL: directory)
        let state = AppState(
            authService: GoogleAuthService(keychain: keychain, legacyKeychain: nil),
            userDefaults: try XCTUnwrap(UserDefaults(suiteName: "IOSOfflineReminderTests")),
            dueDateNotificationService: reminders,
            taskCacheStore: cache
        )
        XCTAssertFalse(state.isSignedIn)
        state.finishLostSignIn()
        XCTAssertEqual(state.errorMessage, "Session expired. Please sign in again.")
        for _ in 0..<500 where await reminders.removeAllCallCount == 0 { try await Task.sleep(for: .milliseconds(10)) }
        let removals = await reminders.removeAllCallCount
        XCTAssertEqual(removals, 1)
    }

    func testABackgroundLaunchFetchesNewTasksAndTheirReminders() async throws {
        _ = try await loadedState()
        let before = await reminders.syncCalls.count
        _ = try await api.createTask(
            listId: "work", title: "New", notes: nil, due: Self.task("x").due, parentId: nil
        )

        let state = try launch()
        await state.refreshInBackground()

        XCTAssertEqual(state.tasks(in: "work").map(\.title), ["New", "report"])
        let calls = await reminders.syncCalls.dropFirst(before)
        XCTAssertEqual(calls.last { $0.list.id == "work" }?.tasks.map(\.title), ["New", "report"])
        // Saved too, for a launch without a connection.
        XCTAssertEqual(try launch().tasks(in: "work").map(\.title), ["New", "report"])
    }

    /// Only the next refresh on screen may sign out or show an error.
    func testAFailedBackgroundRefreshChangesNothing() async throws {
        _ = try await loadedState()
        await api.setRejectsAsUnauthorized(true)
        let state = try launch()
        await state.refreshInBackground()
        XCTAssertTrue(state.isSignedIn)
        XCTAssertNil(state.errorMessage)
        XCTAssertEqual(state.tasks.map(\.id), ["milk"])
        let removals = await reminders.removeAllCallCount
        XCTAssertEqual(removals, 0)
    }

    func testBackgroundRefreshSendsWaitingEdits() async throws {
        let state = try await loadedState()
        await api.setOffline(true)
        await state.addTask(title: "Offline")
        XCTAssertEqual(state.pendingEditCount, 1)
        await api.setOffline(false)
        await state.refreshInBackground()
        XCTAssertEqual(state.pendingEditCount, 0)
    }

    /// iOS stops an app that is not done soon after its time is up.
    func testStopsWaitingWhenIOSCancels() async {
        let run = Task {
            await BackgroundRefresh.untilCancelled { try? await Task.sleep(for: .seconds(60)) }
        }
        let start = ContinuousClock.now
        try? await Task.sleep(for: .milliseconds(50))
        run.cancel()
        await run.value
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(10))
    }

    func testTheRefreshIsDeclaredInInfoPlist() {
        let declared = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String]
        XCTAssertEqual(declared, [BackgroundRefresh.identifier])
    }
}

private final class TestClock: @unchecked Sendable {
    var now = Date()
}

/// Holds nothing; reading throws `error`, if any.
private struct UnreadableKeychain: KeychainServiceProtocol {
    let error: (any Error)?

    func save(key: String, data: Data) throws {}
    func save(key: String, string: String) throws {}
    func read(key: String) throws -> Data? {
        if let error { throw error }
        return nil
    }
    func readString(key: String) throws -> String? {
        if let error { throw error }
        return nil
    }
    func delete(key: String) throws {}
    func deleteAll() throws {}
}
