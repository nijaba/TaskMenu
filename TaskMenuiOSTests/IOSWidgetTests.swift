import XCTest
@testable import TaskMenu

/// What the app does for its widget: opening what was tapped, taking over
/// tasks ticked without a connection, and the sample tasks of testing mode.
@MainActor
final class IOSWidgetTests: XCTestCase {
    private var directory: URL!
    private var store: TaskWidgetSnapshotStore!
    private let viewID = UUID()

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("IOSWidgetTests-\(UUID().uuidString)")
        store = TaskWidgetSnapshotStore(directoryURL: directory)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func task(_ id: String, parent: String? = nil, updated: String? = nil) -> TaskItem {
        TaskItem(
            id: id, title: id, notes: nil, status: .needsAction, due: nil, selfLink: nil, parent: parent, position: nil,
            updated: updated
        )
    }

    // MARK: - Links

    func testATapOpensTheListTheViewOrTheTask() throws {
        let requests = OpenRequests()
        let view = viewID.uuidString
        let cases: [(URL?, OpenRequests.Target)] = [
            (TaskWidgetDeepLink.url(forListID: "l"), .init(selection: .list("l"))),
            (TaskWidgetDeepLink.url(forViewID: view), .init(selection: .view(viewID))),
            (TaskWidgetDeepLink.url(forTaskID: "t", in: .list("l")), .init(selection: .list("l"), taskID: "t")),
            (TaskWidgetDeepLink.url(forTaskID: "t", in: .view(view)), .init(selection: .view(viewID), taskID: "t")),
        ]
        for (url, target) in cases {
            requests.target = nil
            requests.open(try XCTUnwrap(url))
            XCTAssertEqual(requests.target, target)
        }
    }

    func testOtherLinksOpenNothing() throws {
        let requests = OpenRequests()
        for link in ["https://example.com", "taskmenu://widget/view?id=not-a-view", "taskmenu://settings"] {
            requests.open(try XCTUnwrap(URL(string: link)))
            XCTAssertNil(requests.target, link)
        }
    }

    func testATapWaitsForAnOpenSheet() throws {
        let requests = OpenRequests()
        requests.open(try XCTUnwrap(TaskWidgetDeepLink.url(forListID: "l")))
        XCTAssertNil(requests.take(isHeld: true))
        XCTAssertEqual(requests.take(isHeld: false), .init(selection: .list("l")))
        XCTAssertNil(requests.take(isHeld: false), "only once")
    }

    // MARK: - Opening from the saved tasks

    private func makeState(api: any TasksAPIProtocol) throws -> AppState {
        let suite = "IOSWidgetTests"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        userDefaults.removePersistentDomain(forName: suite)
        let state = AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService()),
            api: api,
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService(),
            widgetSnapshotPublisher: TaskWidgetSnapshotPublisher(store: store),
            widgetPendingCompletions: store.pendingCompletions,
            accountSessions: [GoogleAccountSession(accountID: "1", email: "me@example.com", api: api)]
        )
        AppStateFactory.loadEveryList(in: state)
        return state
    }

    private func makeAPI() -> AccountFakeTasksAPI {
        AccountFakeTasksAPI(
            lists: ["home", "work"].map { TaskList(id: $0, title: $0, selfLink: nil, updated: nil) },
            tasksByListID: ["home": [task("milk")], "work": [task("report"), task("chart", parent: "report")]]
        )
    }

    func testAViewShowsItsSavedTasksAtOnce() async throws {
        let state = try makeState(api: makeAPI())
        await state.loadTaskLists()
        await state.refreshInBackground()
        let view = SavedView(
            id: viewID, name: "All",
            members: [SavedViewAccountMember(accountID: "1", includesAllLists: true, listIDs: [])],
            searchText: "", showsCompleted: false, sort: .byList, defaultListID: nil
        )
        state.saveView(view)

        state.showSaved(.view(viewID))

        XCTAssertEqual(state.selection, .view(viewID))
        XCTAssertEqual(state.openTask("report")?.listID, "work")
        state.showSaved(.list("home"))
        XCTAssertEqual(state.selection, .list("home"))
        XCTAssertEqual(state.tasks.map(\.id), ["milk"])
    }

    // MARK: - The snapshot

    func testTheWidgetCountsLikeTheListsScreen() async throws {
        let state = try makeState(api: makeAPI())
        await state.loadTaskLists()
        await state.refreshInBackground()

        for (listID, count) in ["home": 1, "work": 2] {
            let content = TaskWidgetTimelineLoader.cachedContent(
                listID: listID, listTitle: nil, sortOrder: .myOrder, rowBudget: 1, snapshot: store.read()
            )
            XCTAssertEqual(content.openTaskCount, count)
            XCTAssertEqual(state.openTaskCount(ofListID: listID), count)
        }
    }

    // MARK: - Ticked without a connection

    func testTheBackgroundRefreshSendsATaskTickedOffline() async throws {
        let api = makeAPI()
        let state = try makeState(api: api)
        await state.loadTaskLists()
        await state.refreshInBackground()
        let milk = try XCTUnwrap(store.read().lists.first { $0.id == "home" }?.tasks.first)
        try store.pendingCompletions.append([TaskWidgetPendingCompletion(listID: "home", task: milk, accountID: "1")])

        await BackgroundRefresh.run(state)

        let home = try await api.listTasks(listId: "home", showCompleted: true, showHidden: true)
        XCTAssertEqual(home.map(\.isCompleted), [true])
        XCTAssertTrue(store.pendingCompletions.read().isEmpty)
    }

    func testAChangeInTheWidgetIsSignalled() async {
        let signal = TaskWidgetChangeSignal(notificationName: "IOSWidgetTests.\(UUID().uuidString)")
        let changes = signal.changes()
        signal.post()
        var iterator = changes.makeAsyncIterator()
        let change: Void? = await iterator.next()
        XCTAssertNotNil(change)
    }

    // MARK: - Testing mode

    #if DEBUG
    private func seedSnapshot() throws {
        var snapshot = TaskWidgetSnapshot(
            generatedAt: Date(), authentication: .signedIn, defaultListID: "work",
            lists: [TaskWidgetListSnapshot(
                id: "work", title: "Work",
                tasks: [TaskWidgetTaskSnapshot(id: "report", title: "Report"), TaskWidgetTaskSnapshot(id: "chart", title: "Chart", parent: "report")],
                accountID: "1"
            )]
        )
        snapshot.lists.append(TaskWidgetListSnapshot(id: "home", title: "Home", accountID: "2"))
        try store.write(snapshot)
    }

    func testUnitTestsLeaveTheRealWidgetAlone() {
        XCTAssertNil(AppStateFactory.widgetStore(for: LaunchOptions()).directoryURL)
    }

    /// Each circle of a view asks for the task's own account.
    func testAViewsTickUsesTheAccountOfItsList() throws {
        try seedSnapshot()
        var snapshot = store.read()
        snapshot.lists[1].tasks = [TaskWidgetTaskSnapshot(id: "milk", title: "Milk")]
        let row = TaskWidgetProjectedRow(
            task: snapshot.lists[1].tasks[0], isSubtask: false, dueTreatment: .undated, listID: "home", accountID: "2"
        )
        let content = TaskWidgetEntryContent(
            status: .live, listID: nil, listTitle: "All", sortOrder: .myOrder,
            projection: TaskWidgetProjectedList(rows: [row], remainderCount: 0), viewID: viewID.uuidString
        )
        let target = try XCTUnwrap(content.completionTarget(for: row))
        XCTAssertEqual(
            TaskWidgetAccounts.resolve(
                configuredAccountID: target.accountID, listID: target.listID, snapshot: snapshot,
                keychain: WidgetTestingKeychain(store: store)
            ),
            .account("2")
        )
    }

    func testTickingASampleTaskTakesItAndItsSubtasksOffTheWidget() async throws {
        try seedSnapshot()
        let keychain = WidgetTestingKeychain(store: store)
        XCTAssertEqual(TaskWidgetAccounts.entries(keychain: keychain).map(\.id), ["1", "2"])

        let outcome = await TaskWidgetCompletionCoordinator.complete(
            listID: "work", taskID: "report", store: store, keychain: keychain,
            api: WidgetTestingAPI(store: store, isOffline: false), accountID: "1"
        )

        XCTAssertEqual(outcome.result, .success)
        XCTAssertEqual(store.read().lists.first?.tasks, [])
    }

    func testAWidgetTooEarlyForTheSamplesLeavesThemToTheApp() async throws {
        try store.write(TaskWidgetSnapshot(
            generatedAt: Date(), authentication: .signedIn, defaultListID: "work",
            lists: [TaskWidgetListSnapshot(id: "work", title: "Work", tasks: [])]
        ))
        _ = await TaskWidgetTimelineLoader.loadLive(
            listID: "work", listTitle: nil, sortOrder: .myOrder, rowBudget: 3, store: store,
            keychain: WidgetTestingKeychain(store: store), api: WidgetTestingAPI(store: store, isOffline: false)
        )
        XCTAssertNil(store.read().lists.first?.refreshedAt, "still for the app to fill")
    }

    func testWithoutAConnectionASampleTickWaitsForTheApp() async throws {
        try seedSnapshot()
        let outcome = await TaskWidgetCompletionCoordinator.complete(
            listID: "work", taskID: "report", store: store, keychain: WidgetTestingKeychain(store: store),
            api: WidgetTestingAPI(store: store, isOffline: true), accountID: "1"
        )

        XCTAssertEqual(outcome.result, .queued)
        XCTAssertEqual(store.pendingCompletions.pendingTaskIDs(inList: "work"), ["report", "chart"])
    }
    #endif
}
