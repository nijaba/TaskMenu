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
            accountSessions: [GoogleAccountSession(accountID: "1", email: "you@example.com", api: api)]
        )
        AppStateFactory.loadEveryList(in: state)
        return state
    }

    private func loadedState() async throws -> AppState {
        let state = try launch()
        await state.refreshEverything()
        for _ in 0..<500 where state.isMenuBarCountSweepInFlight { try await Task.sleep(for: .milliseconds(10)) }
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
        let taps = ReminderTaps()
        taps.open(identifier: "something.else")
        XCTAssertNil(taps.target)
        taps.open(identifier: DueDateNotificationService.identifier(forTaskID: "t", listID: "l", accountID: "1"))
        XCTAssertEqual(taps.target, ReminderTaps.Target(listID: "l", taskID: "t"))
    }

    // MARK: - Background refresh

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
