import XCTest
@testable import TaskMenu

/// Saved combined views in `AppState`: a pane shows tasks merged from lists
/// of several accounts, every change goes to the task's own list and
/// account, adding goes to the view's default list (or the one picked for
/// that task), dragging stays inside one list, and views are saved as
/// settings only.
@MainActor
final class AppStateSavedViewsTests: XCTestCase {
    private typealias D = AccountTestData

    private var userDefaults: UserDefaults!
    private var suiteName: String!
    private var apiA: AccountFakeTasksAPI!
    private var apiB: AccountFakeTasksAPI!

    override func setUp() async throws {
        suiteName = "dev.crazytan.TaskMenu.tests.savedviews.state.\(UUID().uuidString)"
        userDefaults = UserDefaults(suiteName: suiteName)
        apiA = AccountFakeTasksAPI(
            lists: [D.list("a1", "Inbox"), D.list("a2", "Errands")],
            tasksByListID: [
                "a1": [D.task("a1-t1"), D.task("a1-t2"), D.task("a1-done", status: .completed)],
                "a2": [D.task("a2-t1")],
            ]
        )
        apiB = AccountFakeTasksAPI(
            lists: [D.list("b1", "Work")],
            tasksByListID: ["b1": [D.task("b1-t1"), D.task("b1-t2")]]
        )
    }

    override func tearDown() async throws {
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: Helpers

    private func makeState(
        twoAccounts: Bool = true,
        refreshInterval: Duration = .seconds(300),
        now: @escaping @Sendable () -> Date = { Date() }
    ) -> AppState {
        var sessions = [GoogleAccountSession(accountID: D.accountA, email: D.emailA, api: apiA)]
        if twoAccounts {
            sessions.append(GoogleAccountSession(accountID: D.accountB, email: D.emailB, api: apiB))
        }
        return AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService(), legacyKeychain: InMemoryKeychainService()),
            api: apiA,
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService(),
            currentDate: now,
            menuBarCountRefreshInterval: refreshInterval,
            accountProvider: FakeGoogleAccountProvider(
                accountOrder: twoAccounts ? [D.accountA, D.accountB] : [D.accountA],
                defaultAccountID: D.accountA
            ),
            accountSessions: sessions
        )
    }

    /// Inbox (a1) of account A and the whole of account B.
    private func inboxAndWork(
        sort: SavedViewSort = .byList,
        showsCompleted: Bool = true,
        defaultListID: String? = "a1"
    ) -> SavedView {
        SavedView(
            id: UUID(),
            name: "Inbox and work",
            members: [
                SavedViewAccountMember(accountID: D.accountA, includesAllLists: false, listIDs: ["a1"]),
                SavedViewAccountMember(accountID: D.accountB, includesAllLists: true, listIDs: []),
            ],
            searchText: "",
            showsCompleted: showsCompleted,
            sort: sort,
            defaultListID: defaultListID
        )
    }

    /// Signed in, lists loaded, and `view` shown in the primary pane.
    private func showing(_ view: SavedView, twoAccounts: Bool = true) async -> AppState {
        let state = makeState(twoAccounts: twoAccounts)
        await state.loadTaskLists()
        state.saveView(view)
        await state.selectView(view.id)
        return state
    }

    private func shownTask(_ id: String, in state: AppState) throws -> TaskItem {
        try XCTUnwrap(state.primaryPane.tasks.first { $0.id == id }, "\(id) is shown")
    }

    // MARK: Showing a view

    func testAViewMergesTheChosenListsOfTwoAccounts() async {
        let state = await showing(inboxAndWork())

        XCTAssertEqual(state.primaryPane.selectedViewID, state.savedViews.first?.id)
        XCTAssertNil(state.primaryPane.selectedListId, "a pane shows a list or a view, not both")
        XCTAssertEqual(
            Set(state.primaryPane.tasks.map(\.id)),
            ["a1-t1", "a1-t2", "a1-done", "b1-t1", "b1-t2"],
            "Errands (a2) is not in the view"
        )
        XCTAssertEqual(state.listID(ofTaskID: "b1-t1", in: state.primaryPane), "b1")
        XCTAssertEqual(state.listID(ofTaskID: "a1-t2", in: state.primaryPane), "a1")
        XCTAssertEqual(state.paneTitle(state.primaryPane), "Inbox and work")
    }

    func testHidingCompletedTasksLeavesThemOutOfTheView() async {
        let state = await showing(inboxAndWork(showsCompleted: false))

        XCTAssertFalse(state.primaryPane.tasks.contains { $0.id == "a1-done" })
    }

    func testANewListOfAWholeAccountJoinsTheView() async throws {
        let state = await showing(inboxAndWork())

        let created = try await XCTUnwrapAsync(
            await state.createTaskList(title: "Projects", in: state.secondaryPane, accountID: D.accountB)
        )

        let resolution = try XCTUnwrap(state.viewResolution(in: state.primaryPane))
        XCTAssertEqual(resolution.lists.map(\.id), ["a1", "b1", created.id])
    }

    func testAViewWithAGoneListAndAccountShowsWhatIsLeftWithANote() async throws {
        let view = SavedView(
            id: UUID(), name: "Leftovers",
            members: [
                SavedViewAccountMember(accountID: D.accountA, includesAllLists: false, listIDs: ["a1", "deleted"]),
                SavedViewAccountMember(accountID: D.accountC, includesAllLists: true, listIDs: []),
            ],
            searchText: "", showsCompleted: true, sort: .byList, defaultListID: nil
        )
        let state = await showing(view)

        let resolution = try XCTUnwrap(state.viewResolution(in: state.primaryPane))
        XCTAssertEqual(resolution.lists.map(\.id), ["a1"])
        XCTAssertNotNil(resolution.note)
        XCTAssertEqual(Set(state.primaryPane.tasks.map(\.id)), ["a1-t1", "a1-t2", "a1-done"])
        XCTAssertEqual(state.savedViews.first?.members.count, 2, "the view is not rewritten behind the user's back")
    }

    func testEitherPaneCanShowAView() async {
        let state = makeState()
        state.sideBySideListsEnabled = true
        await state.loadTaskLists()
        let view = inboxAndWork()
        state.saveView(view)

        await state.selectView(view.id, in: state.secondaryPane)

        XCTAssertEqual(state.secondaryPane.selectedViewID, view.id)
        XCTAssertNotNil(state.primaryPane.selectedListId, "the other pane keeps its list")
        XCTAssertTrue(state.secondaryPane.tasks.contains { $0.id == "b1-t1" })
    }

    func testChoosingAListLeavesTheView() async {
        let state = await showing(inboxAndWork())

        await state.selectList("a2")

        XCTAssertNil(state.primaryPane.selectedViewID)
        XCTAssertEqual(state.primaryPane.tasks.map(\.id), ["a2-t1"])
    }

    func testAViewWorksWithASingleAccount() async throws {
        let view = SavedView(
            id: UUID(), name: "Everything",
            members: [SavedViewAccountMember(accountID: D.accountA, includesAllLists: true, listIDs: [])],
            searchText: "", showsCompleted: true, sort: .byList, defaultListID: nil
        )
        let state = await showing(view, twoAccounts: false)

        XCTAssertEqual(Set(state.primaryPane.tasks.map(\.id)), ["a1-t1", "a1-t2", "a1-done", "a2-t1"])
        XCTAssertEqual(state.listTag(for: try shownTask("a2-t1", in: state), in: state.primaryPane), "Errands")
    }

    // MARK: Changes go to each task's own list and account

    func testCompletingATaskInAViewGoesToItsOwnAccount() async throws {
        let state = await showing(inboxAndWork())

        await state.toggleTask(try shownTask("b1-t2", in: state), in: state.primaryPane)

        let callsA = await apiA.recordedCalls()
        let callsB = await apiB.recordedCalls()
        XCTAssertTrue(callsB.contains("updateTask:b1"))
        XCTAssertFalse(callsA.contains { $0.hasPrefix("updateTask") })
        XCTAssertEqual(try shownTask("b1-t2", in: state).isCompleted, true, "the view shows the change")
    }

    func testEditingAndDeletingInAViewGoToTheTasksList() async throws {
        let state = await showing(inboxAndWork())
        var task = try shownTask("a1-t1", in: state)
        task.title = "Renamed"

        await state.updateTask(task, in: state.primaryPane)
        await state.deleteTask(try shownTask("b1-t1", in: state), in: state.primaryPane)

        let callsA = await apiA.recordedCalls()
        let callsB = await apiB.recordedCalls()
        XCTAssertTrue(callsA.contains("updateTask:a1"))
        XCTAssertTrue(callsB.contains("deleteTask:b1"))
        XCTAssertEqual(try shownTask("a1-t1", in: state).title, "Renamed")
        XCTAssertFalse(state.primaryPane.tasks.contains { $0.id == "b1-t1" })
    }

    func testAddingInAViewGoesToItsDefaultList() async throws {
        let state = await showing(inboxAndWork(defaultListID: "b1"))

        let added = try await XCTUnwrapAsync(await state.addTask(title: "Plan", in: state.primaryPane))

        let callsB = await apiB.recordedCalls()
        XCTAssertTrue(callsB.contains("createTask:b1"))
        XCTAssertEqual(state.listID(ofTaskID: added.id, in: state.primaryPane), "b1")
        XCTAssertEqual(state.viewDefaultList(in: state.primaryPane)?.id, "b1")
    }

    func testAddingInAViewCanGoToAnotherListOfTheView() async throws {
        let state = await showing(inboxAndWork(defaultListID: "b1"))

        _ = await state.addTask(title: "Milk", in: state.primaryPane, toList: "a1")

        let callsA = await apiA.recordedCalls()
        let callsB = await apiB.recordedCalls()
        XCTAssertTrue(callsA.contains("createTask:a1"))
        XCTAssertFalse(callsB.contains { $0.hasPrefix("createTask") })
    }

    func testMoveToInAViewOffersOnlyTheTasksOwnAccount() async throws {
        let state = await showing(inboxAndWork())

        XCTAssertEqual(
            state.moveDestinationLists(for: try shownTask("a1-t1", in: state), in: state.primaryPane).map(\.id),
            ["a2"]
        )
        XCTAssertEqual(
            state.moveDestinationLists(for: try shownTask("b1-t1", in: state), in: state.primaryPane).map(\.id),
            []
        )
    }

    func testMovingATaskToAnotherListFromAView() async throws {
        let state = await showing(inboxAndWork())

        await state.moveTask(try shownTask("a1-t2", in: state), toList: "a2", from: state.primaryPane)

        let callsA = await apiA.recordedCalls()
        XCTAssertTrue(callsA.contains("moveTask:a1->a2"))
        XCTAssertFalse(state.primaryPane.tasks.contains { $0.id == "a1-t2" }, "Errands is not in the view")
    }

    #if DEBUG
    func testAChangeMadeOfflineInAViewQueuesForItsOwnAccount() async throws {
        let state = await showing(inboxAndWork())
        state.forcesOffline = true

        await state.toggleTask(try shownTask("b1-t1", in: state), in: state.primaryPane)

        XCTAssertEqual(state.pendingEdits.edits.map(\.accountID), [D.accountB])
        XCTAssertEqual(try shownTask("b1-t1", in: state).isCompleted, true)
    }
    #endif

    // MARK: Dragging

    func testDraggingWorksOnlyWhenTheViewIsSortedByList() async {
        let state = await showing(inboxAndWork(sort: .dueDate))
        XCTAssertFalse(state.canReorderTasks(in: state.primaryPane))

        state.setViewSort(.byList, in: state.primaryPane)
        XCTAssertTrue(state.canReorderTasks(in: state.primaryPane))
    }

    func testDraggingInAViewReordersWithinTheTasksList() async throws {
        let state = await showing(inboxAndWork())

        await state.moveTask(try shownTask("a1-t2", in: state), toParent: nil, after: nil, in: state.primaryPane)

        let callsA = await apiA.recordedCalls()
        XCTAssertTrue(callsA.contains("moveTask:a1->a1"))
    }

    func testADropAfterATaskOfAnotherListIsIgnored() async throws {
        let state = await showing(inboxAndWork())

        await state.moveTask(try shownTask("a1-t2", in: state), toParent: nil, after: "b1-t1", in: state.primaryPane)
        await state.moveTask(try shownTask("a1-t2", in: state), toParent: "b1-t1", after: nil, in: state.primaryPane)

        let callsA = await apiA.recordedCalls()
        XCTAssertFalse(callsA.contains { $0.hasPrefix("moveTask") })
    }

    // MARK: The sort belongs to the view, a search does not

    func testChangingTheSortInAViewUpdatesTheViewAndASearchDoesNot() async throws {
        let state = await showing(inboxAndWork(sort: .byList, showsCompleted: true))

        state.setViewSort(.title, in: state.primaryPane)
        state.setViewShowsCompleted(false, in: state.primaryPane)
        state.primaryPane.searchText = "t1"
        state.setViewSortReversed(true, in: state.primaryPane)

        let saved = try XCTUnwrap(state.savedViews.first)
        XCTAssertEqual(saved.sort, .title)
        XCTAssertFalse(saved.showsCompleted)
        XCTAssertTrue(saved.isSortReversed)
        XCTAssertEqual(saved.searchText, "", "a search is not saved, so it doesn't sync")
        XCTAssertEqual(state.primaryPane.searchText, "t1", "and goes on while the view changes")
        XCTAssertFalse(state.primaryPane.tasks.contains { $0.id == "a1-done" })
        XCTAssertEqual(SavedViewStore.load(from: userDefaults).first, saved, "saved in preferences")
    }

    func testAViewOpensWithItsOwnFilter() async {
        var view = inboxAndWork()
        view.searchText = "b1"
        let state = await showing(view)

        XCTAssertEqual(state.primaryPane.searchText, "b1")
    }

    // MARK: Row tag

    func testRowsInAViewNameTheirListAndAccount() async throws {
        let state = await showing(inboxAndWork())

        XCTAssertEqual(state.listTag(for: try shownTask("a1-t1", in: state), in: state.primaryPane), "Inbox · F")
        XCTAssertEqual(state.listTag(for: try shownTask("b1-t1", in: state), in: state.primaryPane), "Work · S")

        await state.selectList("a1")
        XCTAssertNil(state.listTag(for: try shownTask("a1-t1", in: state), in: state.primaryPane), "lists show no tag")
    }

    // MARK: Header menus

    func testTheSortMenuInAViewOffersTheViewsSortsAndCompletedSwitch() {
        let header = TaskListHeaderView()
        header.render(
            listTitle: "Mine", taskLists: [], selectedListID: nil, sortOrder: .myOrder, isLoading: false,
            viewSort: .title, viewShowsCompleted: false
        )

        let items = header.sortMenu().items.filter { !$0.isSeparatorItem }
        XCTAssertEqual(items.map(\.title), [
            "Scheduled", "Title", "List", "By list", "Last modified", "Reverse order", "Show Completed Tasks",
        ])
        XCTAssertEqual(items.map(\.state), [.off, .on, .off, .off, .off, .off, .off])
    }

    /// At its end, where a list has Rename and Delete.
    func testThePickerInAViewOffersEditAndDelete() throws {
        let header = TaskListHeaderView()
        let view = SavedView(
            id: UUID(), name: "Mine", members: [], searchText: "", showsCompleted: true, sort: .byList, defaultListID: nil
        )
        let lists = [TaskList(id: "a1", title: "Inbox", selfLink: nil, updated: nil)]
        header.render(
            listTitle: "Mine", taskLists: lists, selectedListID: nil, sortOrder: .myOrder, isLoading: false,
            viewSort: .byList, savedViews: [view], selectedViewID: view.id, offersSavedViews: true
        )
        var edited = 0
        var deleted = 0
        header.onEditView = { edited += 1 }
        header.onDeleteView = { deleted += 1 }
        let popup = try XCTUnwrap(WindowTestSupport.descendants(of: NSPopUpButton.self, in: header).first)

        let menu = try XCTUnwrap(popup.menu)
        XCTAssertEqual(Array(menu.items.suffix(2).map(\.title)), ["Edit View…", "Delete View…"])
        XCTAssertFalse(menu.items.contains { $0.title == "Rename List…" })
        menu.performActionForItem(at: menu.items.count - 2)
        XCTAssertEqual(popup.selectedItem?.title, "Mine", "the picker keeps the view's name")
        menu.performActionForItem(at: menu.items.count - 1)
        XCTAssertEqual(popup.selectedItem?.title, "Mine", "the picker keeps the view's name")
        XCTAssertEqual([edited, deleted], [1, 1])
        XCTAssertFalse(header.overflowMenu().items.contains { $0.title.contains("View") }, "“…” is the same as a list's")

        header.render(
            listTitle: "Inbox", taskLists: lists, selectedListID: "a1", sortOrder: .myOrder, isLoading: false,
            savedViews: [view], offersSavedViews: true
        )
        XCTAssertFalse(try XCTUnwrap(popup.menu).items.contains { $0.title == "Edit View…" }, "lists have no view items")
    }

    // MARK: Saving

    func testViewsAndThePaneShowingOneSurviveARelaunch() async {
        let view = inboxAndWork()
        _ = await showing(view)

        let relaunched = makeState()
        await relaunched.loadTaskLists()

        XCTAssertEqual(relaunched.savedViews, [view])
        XCTAssertEqual(relaunched.primaryPane.selectedViewID, view.id)
        XCTAssertTrue(relaunched.primaryPane.tasks.contains { $0.id == "b1-t1" })
    }

    func testViewsStoreSettingsOnly() async throws {
        _ = await showing(inboxAndWork())

        let data = try XCTUnwrap(userDefaults.data(forKey: Constants.UserDefaults.savedViewsKey))
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.contains("a1-t1"), "no task data in the saved views")
    }

    func testDeletingAViewMovesItsPaneToAList() async {
        let view = inboxAndWork()
        let state = await showing(view)

        state.deleteView(view.id)

        XCTAssertEqual(state.savedViews, [])
        XCTAssertNil(state.primaryPane.selectedViewID)
        XCTAssertEqual(state.primaryPane.selectedListId, "a1")
    }

    func testAViewKeepsItsFilterAfterARelaunch() async {
        var view = inboxAndWork()
        view.searchText = "b1"
        _ = await showing(view)

        XCTAssertEqual(makeState().primaryPane.searchText, "b1")
    }

    func testAWindowPanesViewKeepsItsFilterAfterARelaunch() async throws {
        var view = inboxAndWork()
        view.searchText = "b1"
        let state = await showing(view)
        let paneID = TaskListPaneID(rawValue: "pane-test")
        await state.selectView(view.id, in: state.listPane(for: paneID))

        XCTAssertEqual(makeState().listPane(for: paneID).searchText, "b1")
    }

    /// Google had not said yet whose lists they are.
    func testAViewMadeBeforeTheAccountWasKnownKeepsWorking() async {
        let state = makeState(twoAccounts: false)
        await state.loadTaskLists()
        var view = inboxAndWork()
        view.members = [SavedViewAccountMember(accountID: nil, includesAllLists: true, listIDs: [])]
        state.saveView(view)
        await state.selectView(view.id)
        XCTAssertTrue(state.primaryPane.tasks.isEmpty)

        await state.loadTaskLists()
        XCTAssertEqual(state.savedViews.first?.members.first?.accountID, D.accountA)
        XCTAssertTrue(state.primaryPane.tasks.contains { $0.id == "a1-t1" })
    }

    // MARK: Tasks the view hides

    /// An open task's screen stays while the view hides the task.
    func testAHiddenCompletedTaskCanBeTickedAndDeleted() async throws {
        let state = await showing(inboxAndWork(showsCompleted: false))
        let done = try XCTUnwrap(state.tasks(in: "a1").first { $0.id == "a1-done" })
        XCTAssertFalse(state.primaryPane.tasks.contains { $0.id == done.id })

        await state.toggleTask(done)
        XCTAssertEqual(state.primaryPane.tasks.first { $0.id == done.id }?.isCompleted, false)

        await state.toggleTask(done)
        XCTAssertFalse(state.primaryPane.tasks.contains { $0.id == done.id })
        await state.deleteTask(done)
        XCTAssertFalse(state.tasks(in: "a1").contains { $0.id == done.id })
    }

    // MARK: Status

    func testRefreshingAViewDatesItAndEndsOffline() async {
        let state = await showing(inboxAndWork())
        XCTAssertNotNil(state.tasksUpdatedDate)

        await apiA.setOffline(true)
        await state.refreshTasks()
        XCTAssertTrue(state.isOffline)
        await apiA.setOffline(false)
        await state.refreshTasks()
        XCTAssertFalse(state.isOffline)
    }

    /// Whichever account answers last, a view that misses one is offline.
    func testAViewMissingOneAccountStaysOfflineWhenTheOtherAnswersLast() async {
        let state = await showing(inboxAndWork())
        await apiA.setOffline(true)
        await apiB.delayTasks(by: .milliseconds(100))
        await state.refreshTasks()
        XCTAssertTrue(state.isOffline)
    }

    /// "Updated" on iPhone and iPad: the timed refresh brings a view's tasks
    /// up to date, so it dates them too, but only if all its lists answered.
    func testTheTimedRefreshDatesAView() async throws {
        let clock = TestClock()
        let state = makeState(refreshInterval: .milliseconds(20), now: { clock.now })
        let view = inboxAndWork()
        state.menuBarCounterMode = .openTasks
        defer { state.menuBarCounterMode = .off }
        await state.loadTaskLists()
        state.saveView(view)
        await state.selectView(view.id)
        let shown = try XCTUnwrap(state.tasksUpdatedDate)

        await apiB.setOffline(true)
        // Fetches that began before that may still answer.
        try await Task.sleep(for: .milliseconds(60))
        clock.advance(by: 420)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(state.tasksUpdatedDate, shown, "Work could not be fetched")

        await apiB.setOffline(false)
        for _ in 0..<100 where state.tasksUpdatedDate == shown {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(state.tasksUpdatedDate, clock.now)
    }

    // MARK: What is on screen, every minute

    func testTheShownViewsListsAreFetchedQuietly() async {
        let state = await showing(inboxAndWork())
        await apiB.setTasks([D.task("b1-t1"), D.task("b1-new")], for: "b1")
        let before = await apiA.recordedCalls().count

        await state.refreshShownQuietly()

        XCTAssertTrue(state.primaryPane.tasks.contains { $0.id == "b1-new" })
        XCTAssertFalse(state.primaryPane.tasks.contains { $0.id == "b1-t2" })
        let calls = await apiA.recordedCalls().dropFirst(before)
        XCTAssertEqual(Array(calls), ["listTasks:a1"], "Errands is not on screen")
    }

    func testTheShownListIsFetchedQuietlyAndAFailureShowsNothing() async {
        let state = makeState()
        await state.loadTaskLists()
        await state.selectList("a1")
        await apiA.setTasks([D.task("a1-new")], for: "a1")
        await state.refreshShownQuietly()
        XCTAssertEqual(state.tasks.map(\.id), ["a1-new"])

        await apiA.setRejectsAsUnauthorized(true)
        await state.refreshShownQuietly()
        XCTAssertEqual(state.tasks.map(\.id), ["a1-new"])
        XCTAssertNil(state.errorMessage)
        XCTAssertTrue(state.isSignedIn)
        XCTAssertFalse(state.isLoading)
    }

    func testWhatIsShownIsRefreshedOnlyWhileOnScreen() async throws {
        let state = await showing(inboxAndWork())
        let screen = Screen()
        state.keepShownTasksFresh(every: .milliseconds(20)) { screen.isOn }
        await apiB.setTasks([D.task("b1-new")], for: "b1")
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(state.primaryPane.tasks.contains { $0.id == "b1-new" })

        screen.isOn = true
        for _ in 0..<100 where !state.primaryPane.tasks.contains(where: { $0.id == "b1-new" }) {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(state.primaryPane.tasks.contains { $0.id == "b1-new" })
        screen.isOn = false
    }

    // MARK: Open tasks

    func testOpenTaskCountFollowsTheViewsFilter() async {
        var view = inboxAndWork()
        let state = await showing(view)
        XCTAssertEqual(state.openTaskCount(of: view), 4)
        view.searchText = "a1"
        XCTAssertEqual(state.openTaskCount(of: view), 2)
        view.members = [SavedViewAccountMember(accountID: D.accountA, includesAllLists: false, listIDs: [])]
        XCTAssertEqual(state.openTaskCount(of: view), 0)
    }

    func testEditingAViewUpdatesThePaneShowingIt() async {
        var view = inboxAndWork()
        let state = await showing(view)

        view.members = [SavedViewAccountMember(accountID: D.accountB, includesAllLists: true, listIDs: [])]
        view.name = "Work only"
        state.saveView(view)

        XCTAssertEqual(Set(state.primaryPane.tasks.map(\.id)), ["b1-t1", "b1-t2"])
        XCTAssertEqual(state.paneTitle(state.primaryPane), "Work only")
    }
}

/// `XCTUnwrap` for an expression that has to be awaited first.
@MainActor
func XCTUnwrapAsync<T>(
    _ expression: @autoclosure () async throws -> T?,
    file: StaticString = #filePath,
    line: UInt = #line
) async throws -> T {
    let value = try await expression()
    return try XCTUnwrap(value, file: file, line: line)
}

/// A clock the test moves.
private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date = Date(timeIntervalSince1970: 1_798_000_000)
    var now: Date { lock.withLock { date } }
    func advance(by seconds: TimeInterval) { lock.withLock { date += seconds } }
}

@MainActor
private final class Screen {
    var isOn = false
}
