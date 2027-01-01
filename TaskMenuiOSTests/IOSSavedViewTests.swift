import XCTest
@testable import TaskMenu

/// A saved view on the task side: "Due Dates" of the first account and the
/// whole second account.
@MainActor
final class IOSSavedViewTests: XCTestCase {
    private var state: AppState!
    private let view = TestingWindowAccountProvider.seededView

    override func setUp() async throws {
        state = AppStateFactory.testing(LaunchOptions(arguments: ["TaskMenu", "--testing-window", "--view"]))
        await state.refreshEverything()
        await state.show(.view(view.id))
    }

    func testShowsTheViewAndItsRowsNameTheirList() throws {
        XCTAssertEqual(state.selection, .view(view.id))
        XCTAssertEqual(state.viewSummary(in: state.primaryPane), "3 lists in 2 accounts")
        let rows = TaskRows(state: state).active
        let first = try XCTUnwrap(rows.first)
        XCTAssertEqual(first.listTag, "Due Dates · T")
        XCTAssertEqual(first.account?.id, TestingWindowAccountProvider.firstAccountID)
        XCTAssertNil(rows.first { $0.indentLevel == 1 }?.listTag, "a subtask is its parent's list's")
        XCTAssertEqual(state.openTaskCount(of: view), rows.filter { !$0.task.isCompleted }.count)
    }

    func testAListAndAViewReplaceEachOther() async {
        state.searchText = "typed"
        await state.show(.list("work-team"))
        XCTAssertEqual(state.selection, .list("work-team"))
        XCTAssertEqual(state.searchText, "")
        XCTAssertNil(state.viewSummary(in: state.primaryPane))
        await state.show(.view(view.id))
        XCTAssertEqual(state.selection, .view(view.id))
    }

    /// A view across accounts shows its icons on the rows instead.
    func testTheTitleHasTheIconOfItsOnlyAccount() async throws {
        let pane = state.primaryPane
        XCTAssertNil(state.titleAccount(in: pane))
        await state.show(.list("work-team"))
        XCTAssertEqual(state.titleAccount(in: pane)?.email, "work@example.com")
        var work = view
        work.members = Array(view.members.suffix(1))
        state.saveView(work)
        await state.show(.view(view.id))
        XCTAssertEqual(state.titleAccount(in: pane)?.email, "work@example.com")
        await state.show(.view(FixedView.today.id))
        XCTAssertNil(state.titleAccount(in: pane))
    }

    /// A list shared by name is the only one whose tag names its account.
    func testATagThatNamesAnAccountHasItsIcon() async throws {
        let list = try XCTUnwrap(state.taskLists.first { $0.id == "work-team" })
        XCTAssertNil(state.accountNamed(with: list))
        XCTAssertEqual(state.account(of: list)?.email, "work@example.com")
        var twin = list
        twin.title = "Due Dates"
        XCTAssertEqual(state.accountNamed(with: twin)?.email, "work@example.com")
    }

    /// Searching is for now; the view's own filter comes back.
    func testSearchingDoesNotChangeTheViewsFilter() async {
        var filtered = view
        filtered.searchText = "overdue"
        state.saveView(filtered)
        XCTAssertEqual(state.searchText, "overdue")
        state.searchText = ""
        XCTAssertEqual(state.savedViews.first?.searchText, "overdue")
        await state.show(.list("work-team"))
        await state.show(.view(view.id))
        XCTAssertEqual(state.searchText, "overdue")
        // Back to the lists on iPhone and into the same view again.
        state.searchText = "typed"
        state.resetSearch()
        XCTAssertEqual(state.searchText, "overdue")
        XCTAssertFalse(TaskRows(state: state).isEmpty)
    }

    func testATaskHiddenByTheViewStaysOpen() async throws {
        state.setViewShowsCompleted(false, in: state.primaryPane)
        let open = try XCTUnwrap(state.openTask("due-today"))
        XCTAssertEqual(open.listID, "seeded-due-dates")
        await state.toggleTask(open.task)
        XCTAssertFalse(state.tasks.contains { $0.id == "due-today" })
        XCTAssertEqual(state.openTask("due-today")?.task.isCompleted, true)
        XCTAssertEqual(state.subtasks(of: "due-parent", inList: "seeded-due-dates").count, 3)
    }

    func testNewTasksGoToTheViewsLists() async throws {
        XCTAssertEqual(state.listsForNewTask(in: state.primaryPane).map(\.id), ["seeded-due-dates", "work-projects", "work-team"])
        await state.addTask(title: "New", toList: "work-team")
        XCTAssertTrue(state.tasks(in: "work-team").contains { $0.title == "New" })
        XCTAssertTrue(state.tasks.contains { $0.title == "New" })
    }

    func testAViewWithoutListsSaysSo() {
        var empty = view
        empty.members = [SavedViewAccountMember(accountID: "gone", includesAllLists: true, listIDs: [])]
        state.saveView(empty)
        XCTAssertEqual(EmptyTaskList.reason(in: state), .noLists)
        XCTAssertTrue(state.listsForNewTask(in: state.primaryPane).isEmpty)
        XCTAssertEqual(state.viewResolution(in: state.primaryPane)?.note, "1 account in this view is not signed in here.")
    }

    func testAViewOfAnExpiredAccountAsksToSignIn() async throws {
        let api = TestingWindowTasksAPI()
        let suite = "IOSSavedViewTests"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        userDefaults.removePersistentDomain(forName: suite)
        let state = AppState(
            authService: GoogleAuthService(keychain: TestingWindowKeychainService(), legacyKeychain: nil),
            api: api,
            userDefaults: userDefaults,
            dueDateNotificationService: NoOpDueDateNotificationService(),
            widgetSnapshotPublisher: TaskWidgetSnapshotPublisher(store: TaskWidgetSnapshotStore(directoryURL: nil)),
            accountSessions: [
                GoogleAccountSession(accountID: "home", email: "home@example.com", api: api),
                GoogleAccountSession(accountID: "work", email: "work@example.com", api: api, needsSignIn: true),
            ]
        )
        await state.loadTaskLists()
        var work = view
        work.members = [SavedViewAccountMember(accountID: "work", includesAllLists: true, listIDs: [])]
        state.saveView(work)
        await state.show(.view(work.id))
        XCTAssertEqual(EmptyTaskList.reason(in: state), .signInAgain("work@example.com"))

        // It can still be renamed.
        let draft = SavedViewDraft(view: work, taskLists: state.taskLists, knownAccountIDs: ["home", "work"])
        XCTAssertTrue(draft.canSave)
        XCTAssertEqual(draft.makeView(id: work.id).members, work.members)
    }

    func testTheNextLaunchReopensOnlyWhatWasOnScreen() async {
        let stored = Selection.view(view.id).stored
        XCTAssertTrue(state.reopens(stored))
        XCTAssertFalse(state.reopens(nil), "the lists screen was showing")
        // The view is gone, and a list took its place.
        state.deleteView(view.id)
        XCTAssertFalse(state.reopens(stored))
        XCTAssertTrue(state.reopens(Selection.list("seeded-list").stored))
        XCTAssertFalse(state.reopens(Selection.list("work-team").stored))
    }

    func testNothingReopensBeforeTheListsAreThere() {
        let state = AppStateFactory.testing(LaunchOptions(arguments: ["TaskMenu", "--testing-window"]))
        XCTAssertFalse(state.reopens(Selection.list("seeded-list").stored))
        XCTAssertFalse(state.reopens(nil))
    }

    func testDeletingTheShownViewOpensAList() {
        state.deleteView(view.id)
        XCTAssertEqual(state.selection, .list("seeded-list"))
    }

    func testDemoModeDoesNotOpenTheView() async {
        state.signOut()
        state.enterDemoMode()
        await state.loadTaskLists()
        XCTAssertNil(state.shownView)
        XCTAssertNotNil(state.selectedList)
    }
}
