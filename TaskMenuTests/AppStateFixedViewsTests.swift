import XCTest
@testable import TaskMenu

/// Today, Scheduled, All and Completed in `AppState`, across two accounts.
@MainActor
final class AppStateFixedViewsTests: XCTestCase {
    private typealias D = AccountTestData

    private var userDefaults: UserDefaults!
    private var suiteName: String!
    private var apiA: AccountFakeTasksAPI!
    private var apiB: AccountFakeTasksAPI!
    private let now = Date()

    override func setUp() async throws {
        suiteName = "dev.crazytan.TaskMenu.tests.fixedviews.\(UUID().uuidString)"
        userDefaults = UserDefaults(suiteName: suiteName)
        apiA = AccountFakeTasksAPI(
            lists: [D.list("a1", "My Tasks"), D.list("a2", "Errands")],
            tasksByListID: [
                "a1": [task("a1-today", dueIn: 0), task("a1-undated"), task("a1-done", isCompleted: true)],
                "a2": [task("a2-late", dueIn: -3), task("a2-parent"), task("a2-sub", dueIn: 0, parent: "a2-parent")],
            ]
        )
        apiB = AccountFakeTasksAPI(
            lists: [D.list("b1", "My Tasks")],
            tasksByListID: ["b1": [task("b1-today", dueIn: 0), task("b1-later", dueIn: 4)]]
        )
    }

    override func tearDown() async throws {
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    private func task(
        _ id: String, dueIn days: Int? = nil, isCompleted: Bool = false, parent: String? = nil
    ) -> TaskItem {
        let due = days.flatMap { Calendar.current.date(byAdding: .day, value: $0, to: now) }
        return TaskItem(
            id: id, title: id, notes: nil, status: isCompleted ? .completed : .needsAction,
            due: due.map { DateFormatting.formatGoogleTaskDueDate($0) },
            selfLink: nil, parent: parent, position: nil, updated: nil
        )
    }

    private func makeState() -> AppState {
        AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService(), legacyKeychain: InMemoryKeychainService()),
            api: apiA,
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService(),
            menuBarCountRefreshInterval: .seconds(300),
            accountProvider: FakeGoogleAccountProvider(
                accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA
            ),
            accountSessions: [
                GoogleAccountSession(accountID: D.accountA, email: D.emailA, api: apiA),
                GoogleAccountSession(accountID: D.accountB, email: D.emailB, api: apiB),
            ]
        )
    }

    private func showing(_ view: FixedView) async -> AppState {
        let state = makeState()
        await state.loadTaskLists()
        await state.selectView(view.id)
        return state
    }

    private func rootIDs(_ state: AppState) -> [String] { state.rootTasks.map(\.id) }

    /// The Mac with the menu-bar count and the reminders off: nothing but the
    /// open picker asks for the lists off screen.
    func testThePickerFetchesTheListsItsCountsLack() async {
        let state = makeState()
        state.menuBarCounterMode = .off
        await state.loadTaskLists()
        XCTAssertNil(state.openTaskCount(of: state.view(.all)))

        var allCounts: [Int?] = []
        await state.fetchMissingPickerCounts { allCounts.append(state.openTaskCount(of: state.view(.all))) }

        XCTAssertEqual(allCounts, [nil, nil, 7])
        let calls = await apiA.recordedCalls() + apiB.recordedCalls()
        await state.fetchMissingPickerCounts {}
        let later = await apiA.recordedCalls() + apiB.recordedCalls()
        XCTAssertEqual(later, calls)
    }

    func testTodayMergesEveryAccountOverdueFirst() async {
        let state = await showing(.today)
        XCTAssertEqual(rootIDs(state), ["a2-late", "a1-today", "a2-sub", "b1-today"])
        XCTAssertEqual(state.paneTitle(state.primaryPane), "Today")
        XCTAssertEqual(state.openTaskCount(of: FixedView.today.view), 4)
        XCTAssertEqual(state.pendingTaskCount(for: .dueToday), 4)
    }

    func testScheduledAllAndCompleted() async {
        let state = await showing(.scheduled)
        XCTAssertEqual(rootIDs(state).last, "b1-later")
        XCTAssertEqual(state.openTaskCount(of: FixedView.scheduled.view), 5)
        await state.selectView(FixedView.all.id)
        XCTAssertEqual(Set(rootIDs(state)), ["a1-today", "a1-undated", "a2-late", "a2-parent", "b1-today", "b1-later"])
        XCTAssertEqual(state.openTaskCount(of: FixedView.all.view), 7)
        await state.selectView(FixedView.completed.id)
        XCTAssertEqual(rootIDs(state), ["a1-done"])
    }

    func testRowsNameTheAccountOnlyForASharedTitle() async throws {
        let state = await showing(.today)
        let late = try XCTUnwrap(state.tasks.first { $0.id == "a2-late" })
        XCTAssertEqual(state.listTag(for: late, in: state.primaryPane), "Errands")
        let work = try XCTUnwrap(state.tasks.first { $0.id == "b1-today" })
        XCTAssertEqual(state.listTag(for: work, in: state.primaryPane), "My Tasks · \(D.emailB)")
        XCTAssertNil(state.rowAccount(for: work, in: state.primaryPane))
    }

    func testCompletingLeavesTodayAndChangesTheTasksOwnList() async throws {
        let state = await showing(.today)
        let work = try XCTUnwrap(state.tasks.first { $0.id == "b1-today" })
        await state.toggleTask(work)
        XCTAssertFalse(rootIDs(state).contains("b1-today"))
        let calls = await apiB.recordedCalls()
        XCTAssertTrue(calls.contains("updateTask:b1"))
    }

    func testNewTasksGoToTheDefaultListUnlessAnotherIsPicked() async {
        let state = await showing(.today)
        XCTAssertEqual(state.addTarget(in: state.primaryPane, selectedTaskIDs: [])?.id, "a1")
        state.setNewTaskList("b1")
        XCTAssertEqual(state.addTarget(in: state.primaryPane, selectedTaskIDs: [])?.id, "b1")
        // Kept for the next launch.
        let next = makeState()
        await next.loadTaskLists()
        XCTAssertEqual(next.newTaskList?.id, "b1")
        // A list that is gone gives way to the default one.
        next.setNewTaskList("gone")
        XCTAssertEqual(next.newTaskList?.id, "a1")
    }

    func testATaskAddedWhereDatesDecideIsForToday() async throws {
        let today = DateFormatting.formatGoogleTaskDueDate(now)
        let later = DateFormatting.formatGoogleTaskDueDate(now.addingTimeInterval(4 * 86_400))
        for (view, due) in [(FixedView.today, today), (.scheduled, today), (.all, nil)] as [(FixedView, String?)] {
            let state = await showing(view)
            let added = await state.addTask(title: "New", in: state.primaryPane)
            XCTAssertEqual(added?.due, due, view.name)
            let dated = await state.addTask(title: "Dated", due: later, in: state.primaryPane)
            XCTAssertEqual(dated?.due, later, view.name)
        }
    }

    func testAListsHeadingNamesTheAccountOnlyForASharedTitle() async {
        let state = await showing(.all)
        XCTAssertEqual(state.heading(ofListID: "a2")?.title, "Errands")
        XCTAssertNil(state.heading(ofListID: "a2")?.account)
        XCTAssertEqual(state.heading(ofListID: "b1")?.title, "My Tasks · \(D.emailB)")
        XCTAssertEqual(state.heading(ofListID: "b1")?.account?.id, D.accountB)
        XCTAssertNil(state.heading(ofListID: "gone"))
    }

    func testARowsTagHasTheIconOfTheAccountItNames() async throws {
        let state = await showing(.today)
        let late = try XCTUnwrap(state.tasks.first { $0.id == "a2-late" })
        XCTAssertNil(state.tagAccount(for: late, in: state.primaryPane))
        let work = try XCTUnwrap(state.tasks.first { $0.id == "b1-today" })
        XCTAssertEqual(state.tagAccount(for: work, in: state.primaryPane)?.id, D.accountB)
    }

    func testSiblingsAreAlsoTheTasksAViewLeavesOut() async {
        let state = await showing(.today)
        XCTAssertFalse(state.tasks.contains { $0.id == "a2-parent" })
        let siblings = state.siblingTasks(ofTaskID: "a2-sub", in: state.primaryPane)
        XCTAssertEqual(Set(siblings.map(\.id)), ["a2-late", "a2-parent", "a2-sub"])
        XCTAssertEqual(state.primaryPane.viewDay, Calendar.current.startOfDay(for: now))
    }

    func testTheAppItselfNeverChangesAFixedView() async {
        let state = await showing(.today)
        state.setViewSort(.title, in: state.primaryPane)
        XCTAssertTrue(state.savedViews.isEmpty)
        XCTAssertNil(state.currentAppSettings.views)
        XCTAssertEqual(state.savedView(in: state.primaryPane)?.sort, .dueDate)
    }

    func testAFixedViewChangedInTheSettingsList() async {
        let state = await showing(.today)
        XCTAssertEqual(state.viewWithHeadings(in: state.primaryPane), .today)
        var mine = FixedView.today.view
        mine.name = "Now"
        mine.sort = .title
        state.saveView(mine)
        // Not among the views people made.
        XCTAssertTrue(state.savedViews.isEmpty)
        XCTAssertEqual(state.currentAppSettings.views, [mine])
        XCTAssertEqual(state.paneTitle(state.primaryPane), "Now")
        XCTAssertEqual(state.fixedView(in: state.primaryPane), .today)
        XCTAssertNil(state.viewWithHeadings(in: state.primaryPane), "no longer by day")

        let next = makeState()
        await next.loadTaskLists()
        XCTAssertEqual(next.view(.today), mine)

        // Its task deleted: as TaskMenu comes with it, still on screen.
        next.deleteView(mine.id)
        XCTAssertEqual(next.fixedView(in: next.primaryPane), .today)
        XCTAssertEqual(next.paneTitle(next.primaryPane), "Today")
        XCTAssertEqual(makeState().view(.today), FixedView.today.view)
    }

    func testTheViewReopensAtTheNextLaunch() async {
        _ = await showing(.scheduled)
        let next = makeState()
        await next.loadTaskLists()
        XCTAssertEqual(next.fixedView(in: next.primaryPane), .scheduled)
        XCTAssertEqual(rootIDs(next).count, 5)
    }
}
