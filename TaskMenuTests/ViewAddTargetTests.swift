import AppKit
import XCTest
@testable import TaskMenu

/// Where a task added in a saved view goes, and how TaskMenu says so:
/// a list picked for that task wins, else the first selected task's list
/// (at the top level, even for a subtask), else the view's "Add new tasks
/// to" list. Lists named alike are told apart by their account, in the
/// placeholder and in grouped menus; a one-list view hides the choice.
@MainActor
final class ViewAddTargetTests: XCTestCase {
    private typealias D = AccountTestData

    private var userDefaults: UserDefaults!
    private var suiteName: String!
    private var apiA: AccountFakeTasksAPI!
    private var apiB: AccountFakeTasksAPI!
    private var window: NSWindow?

    override func setUp() async throws {
        suiteName = "dev.crazytan.TaskMenu.tests.addtarget.\(UUID().uuidString)"
        userDefaults = UserDefaults(suiteName: suiteName)
        apiA = AccountFakeTasksAPI(
            lists: [D.list("a1", "My Tasks"), D.list("a2", "Errands")],
            tasksByListID: ["a1": [D.task("a1-t1")], "a2": [D.task("a2-t1")]]
        )
        var subtask = D.task("b1-sub")
        subtask.parent = "b1-t1"
        apiB = AccountFakeTasksAPI(
            lists: [D.list("b1", "My Tasks")],
            tasksByListID: ["b1": [D.task("b1-t1"), subtask]]
        )
    }

    override func tearDown() async throws {
        window?.close()
        window = nil
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: Fixtures

    private func makeState() -> AppState {
        AppState(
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
    }

    private func view(
        _ members: [SavedViewAccountMember] = [
            SavedViewAccountMember(accountID: D.accountA, includesAllLists: true, listIDs: []),
            SavedViewAccountMember(accountID: D.accountB, includesAllLists: true, listIDs: []),
        ],
        defaultListID: String? = "a1"
    ) -> SavedView {
        SavedView(
            id: UUID(), name: "Everything", members: members, searchText: "",
            showsCompleted: false, sort: .byList, defaultListID: defaultListID
        )
    }

    /// Both accounts named; `view` shown in the primary pane.
    private func showing(_ view: SavedView) async -> AppState {
        let state = makeState()
        await state.loadTaskLists()
        state.setAccountShortName("Home", for: D.accountA)
        state.setAccountShortName("Work", for: D.accountB)
        state.saveView(view)
        await state.selectView(view.id)
        return state
    }

    private func target(_ state: AppState, _ selected: [String], picked: String? = nil) -> String? {
        state.addTarget(in: state.primaryPane, selectedTaskIDs: selected, pickedListID: picked)?.id
    }

    // MARK: The rule

    func testWithNothingSelectedATaskGoesToTheViewsList() async {
        let state = await showing(view(defaultListID: "b1"))
        XCTAssertEqual(target(state, []), "b1")
    }

    func testASelectedTaskSendsItToItsOwnListAndAccount() async throws {
        let state = await showing(view(defaultListID: "a1"))
        XCTAssertEqual(target(state, ["b1-t1"]), "b1")

        let added = try await XCTUnwrapAsync(
            await state.addTask(title: "Call back", in: state.primaryPane, selectedTaskIDs: ["b1-t1"])
        )
        let callsB = await apiB.recordedCalls()
        XCTAssertTrue(callsB.contains("createTask:b1"))
        XCTAssertNil(added.parent, "a new task, not a subtask")
    }

    func testWithSeveralSelectedTheFirstOneWins() async {
        let state = await showing(view())
        XCTAssertEqual(target(state, ["a2-t1", "b1-t1"]), "a2")
        XCTAssertEqual(target(state, ["b1-t1", "a2-t1"]), "b1")
    }

    func testASelectedSubtaskSendsItToTheTopOfItsList() async throws {
        let state = await showing(view(defaultListID: "a1"))
        XCTAssertEqual(target(state, ["b1-sub"]), "b1")
        let added = try await XCTUnwrapAsync(
            await state.addTask(title: "Next step", in: state.primaryPane, selectedTaskIDs: ["b1-sub"])
        )
        XCTAssertNil(added.parent)
        let callsB = await apiB.recordedCalls()
        XCTAssertTrue(callsB.contains("createTask:b1"))
    }

    func testAListPickedForTheTaskWinsOverTheSelection() async {
        let state = await showing(view())
        XCTAssertEqual(target(state, ["b1-t1"], picked: "a2"), "a2")
    }

    func testASelectionOutsideTheViewFallsBackToTheViewsList() async {
        let state = await showing(view(
            [SavedViewAccountMember(accountID: D.accountA, includesAllLists: true, listIDs: [])],
            defaultListID: "a2"
        ))
        XCTAssertEqual(target(state, ["b1-t1"]), "a2")
        XCTAssertEqual(target(state, ["gone"]), "a2")
    }

    func testAPlainListIgnoresTheSelection() async {
        let state = makeState()
        await state.loadTaskLists()
        await state.selectList("a2")
        XCTAssertEqual(target(state, ["a1-t1"]), "a2")
    }

    // MARK: Labels

    func testThePlaceholderNamesTheAccountWhenTheViewSpansAccounts() async {
        let state = await showing(view(defaultListID: "a1"))
        XCTAssertEqual(state.addTargetTitle(in: state.primaryPane, selectedTaskIDs: []), "My Tasks · Home")
        XCTAssertEqual(state.addTargetTitle(in: state.primaryPane, selectedTaskIDs: ["b1-t1"]), "My Tasks · Work")
    }

    func testWithoutAShortNameTheEmailNamesTheAccount() async {
        let state = makeState()
        await state.loadTaskLists()
        let shown = view(defaultListID: "b1")
        state.saveView(shown)
        await state.selectView(shown.id)
        XCTAssertEqual(state.addTargetTitle(in: state.primaryPane, selectedTaskIDs: []), "My Tasks · \(D.emailB)")
    }

    func testAOneAccountViewNamesTheListOnly() async {
        let state = await showing(view(
            [SavedViewAccountMember(accountID: D.accountA, includesAllLists: true, listIDs: [])],
            defaultListID: "a2"
        ))
        XCTAssertEqual(state.addTargetTitle(in: state.primaryPane, selectedTaskIDs: []), "Errands")
    }

    // MARK: Quick add

    private func lists(_ state: AppState) -> [TaskList] {
        state.viewResolution(in: state.primaryPane)?.lists ?? []
    }

    func testTheQuickAddMenuGroupsListsUnderTheirAccounts() async {
        let state = await showing(view())
        let quickAdd = TaskQuickAddView()
        quickAdd.render(listTitle: "My Tasks", targetLists: lists(state), accounts: state.accounts)
        let items = quickAdd.targetMenu().items
        XCTAssertEqual(items.map(\.title), ["Home", "My Tasks", "Errands", "Work", "My Tasks"])
        XCTAssertEqual(items.map(\.isEnabled), [false, true, true, false, true])
        XCTAssertEqual(items.map(\.indentationLevel), [0, 1, 1, 0, 1])
        XCTAssertNotNil(items[0].image, "the account's icon")
    }

    func testTheQuickAddPlaceholderSaysWhereTheTaskGoes() async {
        let state = await showing(view())
        let quickAdd = TaskQuickAddView()
        quickAdd.titleForTarget = { picked in
            state.addTargetTitle(in: state.primaryPane, selectedTaskIDs: ["b1-t1"], pickedListID: picked) ?? ""
        }
        quickAdd.render(listTitle: "My Tasks", targetLists: lists(state), accounts: state.accounts)
        XCTAssertEqual(quickAdd.placeholder, "Add a task to My Tasks · Work")
    }

    func testAOneListViewHasNoListButton() async {
        let state = await showing(view(
            [SavedViewAccountMember(accountID: D.accountB, includesAllLists: true, listIDs: [])],
            defaultListID: "b1"
        ))
        let quickAdd = TaskQuickAddView()
        quickAdd.render(listTitle: "My Tasks", targetLists: lists(state), accounts: state.accounts)
        XCTAssertFalse(quickAdd.isTargetButtonShown)
    }

    func testTheWindowsPlaceholderFollowsTheSelection() async throws {
        try await checkPlaceholderFollowsTheSelection(inWindow: true)
    }

    func testThePopoversPlaceholderFollowsTheSelection() async throws {
        try await checkPlaceholderFollowsTheSelection(inWindow: false)
    }

    private func checkPlaceholderFollowsTheSelection(inWindow: Bool) async throws {
        let state = await showing(view(defaultListID: "a1"))
        let list = TaskListAppKitViewController(appState: state, pane: state.primaryPane, onOpenSettings: {}, onRequestClose: {})
        list.isInResizableWindow = inWindow
        list.showsEditorBeside = false
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 600), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = list
        self.window = window
        list.loadViewIfNeeded()
        window.layoutIfNeeded()
        await WindowTestSupport.settle()
        XCTAssertEqual(list.quickAddPlaceholder, "Add a task to My Tasks · Home")

        list.selectTasks(withIDs: ["b1-t1"])
        await WindowTestSupport.settle()
        XCTAssertEqual(list.quickAddPlaceholder, "Add a task to My Tasks · Work")
    }

    /// Views sync between devices, so a search typed here must not.
    func testTypingInTheSearchFieldLeavesTheViewAlone() async throws {
        let state = await showing(view())
        let list = TaskListAppKitViewController(appState: state, pane: state.primaryPane, onOpenSettings: {}, onRequestClose: {})
        list.loadViewIfNeeded()
        func searchField(in view: NSView) -> TaskMenuTextField? {
            if let field = view as? TaskMenuTextField, field.accessibilityLabel() == "Filter tasks" { return field }
            return view.subviews.lazy.compactMap { searchField(in: $0) }.first
        }
        let field = try XCTUnwrap(searchField(in: list.view))
        let saved = state.savedViews

        field.stringValue = "b1"
        field.onChange?("b1")

        XCTAssertEqual(state.primaryPane.searchText, "b1")
        XCTAssertEqual(state.savedViews, saved)
        XCTAssertEqual(SavedViewStore.load(from: userDefaults), saved)
    }

    // MARK: The view editor

    private func editor(_ state: AppState, _ shown: SavedView) -> SavedViewEditorViewController {
        let editor = SavedViewEditorViewController(
            view: shown, taskLists: state.taskLists, accounts: state.accounts, onSave: { _ in }, onCancel: {}
        )
        editor.loadViewIfNeeded()
        return editor
    }

    func testTheEditorGroupsAddNewTasksToUnderAccounts() async {
        let shown = view(defaultListID: "b1")
        let state = await showing(shown)
        let editor = editor(state, shown)
        XCTAssertTrue(editor.showsDefaultListSetting)
        let items = editor.defaultListMenuItems
        XCTAssertEqual(items.map(\.title), ["Home", "My Tasks", "Errands", "Work", "My Tasks"])
        XCTAssertEqual(items.map(\.isEnabled), [false, true, true, false, true])
        XCTAssertEqual(items.map(\.indentationLevel), [0, 1, 1, 0, 1])
        XCTAssertEqual(editor.defaultListDisplayTitle, "My Tasks · Work")
    }

    func testTheEditorHidesAddNewTasksToForOneList() async {
        let shown = view(defaultListID: "b1")
        let state = await showing(shown)
        let editor = editor(state, shown)
        editor.setList("a1", included: false)
        editor.setList("a2", included: false)
        XCTAssertEqual(editor.currentDraft.chosenLists.map(\.id), ["b1"])
        XCTAssertFalse(editor.showsDefaultListSetting)
        editor.setList("a2", included: true)
        XCTAssertTrue(editor.showsDefaultListSetting)
    }

    func testAOneAccountEditorKeepsThePlainList() async {
        let shown = view(
            [SavedViewAccountMember(accountID: D.accountA, includesAllLists: true, listIDs: [])],
            defaultListID: "a2"
        )
        let state = await showing(shown)
        let editor = editor(state, shown)
        XCTAssertEqual(editor.defaultListMenuItems.map(\.title), ["My Tasks", "Errands"])
        XCTAssertEqual(editor.defaultListDisplayTitle, "Errands")
    }
}
