import XCTest
@testable import TaskMenu

/// The demo's two sample accounts, its saved view and its pretend lost
/// connection: they behave as real ones do, and nothing of them outlives it.
@MainActor
final class DemoAccountsTests: XCTestCase {
    private func makeState(
        defaults: UserDefaults,
        pendingEditStore: any PendingEditStoring = NoOpPendingEditStore()
    ) -> AppState {
        AppState(
            authService: GoogleAuthService(keychain: TestingWindowKeychainService(), legacyKeychain: nil),
            userDefaults: defaults,
            dueDateNotificationService: NoOpDueDateNotificationService(),
            updateChecker: DisabledUpdateChecker(),
            widgetSnapshotPublisher: TaskWidgetSnapshotPublisher(store: TaskWidgetSnapshotStore(directoryURL: nil)),
            pendingEditStore: pendingEditStore
        )
    }

    private func makeDefaults() throws -> UserDefaults {
        let name = "DemoAccountsTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        return defaults
    }

    private func wait(
        for what: String, file: StaticString = #filePath, line: UInt = #line, until condition: () -> Bool
    ) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition(), "no \(what)", file: file, line: line)
    }

    private func enterDemo(_ state: AppState) async {
        state.enterDemoMode()
        await wait(for: "tasks") { !state.tasks.isEmpty && !state.isLoading }
    }

    func testTheTourComesFirstAndEveryAccountHasItsLook() async throws {
        let state = makeState(defaults: try makeDefaults())
        await enterDemo(state)

        XCTAssertEqual(state.selectedListId, "demo-tour")
        XCTAssertEqual(state.accounts.map(\.shortName), ["Home", "Work"])
        XCTAssertEqual(state.accounts.filter(\.isDefault).map(\.id), [DemoAccounts.homeID])
        XCTAssertTrue(state.accounts.allSatisfy { GoogleAccountKeychain.isValidAccountID($0.id) })
        XCTAssertTrue(state.accounts.allSatisfy { $0.email?.hasSuffix("@example.com") == true })
        XCTAssertEqual(
            state.taskLists.map(\.accountID),
            Array(repeating: DemoAccounts.homeID, count: 3) + Array(repeating: DemoAccounts.workID, count: 2)
        )
    }

    func testTheViewShowsTasksOfBothAccounts() async throws {
        let state = makeState(defaults: try makeDefaults())
        await enterDemo(state)

        await state.selectView(DemoAccounts.view.id)

        let ids = Set(state.tasks.map(\.id))
        XCTAssertTrue(ids.contains("today-standup"))
        XCTAssertTrue(ids.contains("work-launch"))
        XCTAssertTrue(ids.contains("team-guide"))
        XCTAssertFalse(ids.contains(DemoTasksAPI.clashingTaskID), "the tour is not part of the view")
    }

    /// The person's own looks and views come back, on screen and on disk.
    func testNothingOfTheDemoIsSaved() async throws {
        let defaults = try makeDefaults()
        let own = SavedView(
            id: UUID(), name: "Mine", members: [], searchText: "", showsCompleted: false, sort: .dueDate, defaultListID: nil
        )
        makeState(defaults: defaults).saveView(own)
        let state = makeState(defaults: defaults)

        await enterDemo(state)
        XCTAssertEqual(state.savedViews.map(\.name), ["This Week"])
        await state.selectList("demo-today")
        XCTAssertNil(defaults.string(forKey: Constants.UserDefaults.primarySelectedListIdKey))
        await state.selectView(DemoAccounts.view.id)
        XCTAssertNil(defaults.string(forKey: Constants.UserDefaults.primarySelectedListIdKey))
        state.setAccountShortName("Changed", for: DemoAccounts.workID)
        state.deleteView(DemoAccounts.view.id)
        state.setDefaultAccount(DemoAccounts.workID)
        state.exitDemoMode()

        XCTAssertEqual(state.savedViews.map(\.name), ["Mine"])
        XCTAssertTrue(state.accounts.isEmpty)
        let relaunched = makeState(defaults: defaults)
        XCTAssertEqual(relaunched.savedViews.map(\.name), ["Mine"])
        XCTAssertNil(AccountAppearanceStore.load(from: defaults)[DemoAccounts.workID])
    }

    func testEditsMadeOfflineWaitThenSync() async throws {
        let state = makeState(defaults: try makeDefaults())
        await enterDemo(state)
        await state.setDemoOffline(true)

        XCTAssertTrue(state.isOffline)
        _ = await state.addTask(title: "Written offline")
        XCTAssertEqual(state.pendingEditCount, 1)
        XCTAssertNil(state.errorMessage)

        await state.setDemoOffline(false)
        await wait(for: "sync") { state.pendingEditCount == 0 && !state.isOffline && !state.isLoading }

        XCTAssertTrue(state.tasks.contains { $0.title == "Written offline" })
        XCTAssertEqual(state.unsyncedChangeCount, 0)
    }

    func testGoingOfflineAloneLeavesTheTourAsItIs() async throws {
        let state = makeState(defaults: try makeDefaults())
        await enterDemo(state)
        let titles = state.tasks.map(\.title)

        await state.setDemoOffline(true)
        await state.setDemoOffline(false)
        await state.refreshTasks()

        XCTAssertEqual(state.tasks.map(\.title), titles)
    }

    /// The tour's task, renamed offline, was renamed elsewhere too.
    func testRenamingTheTourTaskOfflineEndsInReview() async throws {
        let state = makeState(defaults: try makeDefaults())
        await enterDemo(state)
        await state.setDemoOffline(true)
        var task = try XCTUnwrap(state.tasks.first { $0.id == DemoTasksAPI.clashingTaskID })
        task.title = "Renamed here"
        await state.updateTask(task)

        await state.setDemoOffline(false)
        await wait(for: "conflict") { !state.pendingEditConflicts.isEmpty }

        XCTAssertEqual(state.pendingEditConflicts.count, 1)
        XCTAssertEqual(state.pendingEditCount, 0)
    }

    func testLeavingTheDemoOfflineForgetsItsEditsAndItsConnection() async throws {
        let store = FilePendingEditStore(
            directoryURL: FileManager.default.temporaryDirectory.appendingPathComponent("DemoAccountsTests-\(UUID().uuidString)")
        )
        let state = makeState(defaults: try makeDefaults(), pendingEditStore: store)
        await enterDemo(state)
        await state.setDemoOffline(true)
        _ = await state.addTask(title: "Written offline")

        XCTAssertFalse(state.requiresSignOutConfirmation)
        XCTAssertNil(store.load())
        state.exitDemoMode()

        XCTAssertFalse(state.isDemoOffline)
        XCTAssertFalse(state.isOffline)
        XCTAssertEqual(state.pendingEditCount, 0)
        await enterDemo(state)
        XCTAssertFalse(state.tasks.contains { $0.title == "Written offline" })
    }

    func testTheDemoNeverOffersToSyncSettings() async throws {
        let state = makeState(defaults: try makeDefaults())
        await enterDemo(state)

        XCTAssertTrue(state.settingsSyncAccounts.isEmpty)
        XCTAssertFalse(state.settingsSync.isOn)
        XCTAssertTrue(state.taskLists.allSatisfy { $0.title != "TaskMenu settings" })
    }

    func testOnlyRealClientIDsCountAsGoogleSignIn() async {
        for value in [nil, "", "$(GOOGLE_CLIENT_ID)", "your-client-id.apps.googleusercontent.com"] {
            XCTAssertFalse(SharedConstants.isGoogleClientID(value), value ?? "none")
        }
        XCTAssertTrue(SharedConstants.isGoogleClientID("1-abc.apps.googleusercontent.com"))
    }
}
