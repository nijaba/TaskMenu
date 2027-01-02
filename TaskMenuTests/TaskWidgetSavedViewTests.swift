import XCTest
@testable import TaskMenu

/// Saved views in the desktop widget: what the app shares (definitions only,
/// never emails or short names), the widget's single "Show" menu (views
/// first, then each account's lists in account order), merging and sorting
/// a view's tasks exactly as the app does, live-or-saved loading per list,
/// deleted views and missing lists, and the read-only view link.
@MainActor
final class TaskWidgetSavedViewTests: XCTestCase {
    private typealias D = AccountTestData

    private var userDefaults: UserDefaults!
    private var suiteName: String!
    private var directory: URL!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    override func setUp() async throws {
        suiteName = "dev.crazytan.TaskMenu.tests.widgetviews.\(UUID().uuidString)"
        userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("widgetviews-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        userDefaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Fixtures

    private let viewID = "6F1C2A3B-0000-4000-8000-000000000001"

    private func task(
        _ id: String,
        _ title: String,
        due: String? = nil,
        parent: String? = nil,
        position: String,
        updated: String? = nil
    ) -> TaskWidgetTaskSnapshot {
        TaskWidgetTaskSnapshot(id: id, title: title, due: due, parent: parent, position: position, updated: updated)
    }

    /// A: Work (a1), Errands (a2); B: Home (b1). Stored out of account
    /// order on purpose: B's list first.
    private func makeSnapshot(views: [TaskWidgetViewSnapshot]? = nil) -> TaskWidgetSnapshot {
        var snapshot = TaskWidgetSnapshot(
            generatedAt: now,
            authentication: .signedIn,
            defaultListID: "a2",
            lists: [
                TaskWidgetListSnapshot(
                    id: "b1", title: "Home", refreshedAt: now.addingTimeInterval(-600),
                    tasks: [
                        task("b-plants", "Water plants", due: "2027-01-16T00:00:00.000Z", position: "001",
                             updated: "2027-01-14T09:00:00.000Z"),
                        task("b-bills", "Pay bills", position: "002", updated: "2027-01-10T09:00:00.000Z"),
                    ],
                    accountID: D.accountB
                ),
                TaskWidgetListSnapshot(
                    id: "a1", title: "Work", refreshedAt: now.addingTimeInterval(-300),
                    tasks: [
                        task("a-review", "Review deck", due: "2027-01-15T00:00:00.000Z", position: "001",
                             updated: "2027-01-12T09:00:00.000Z"),
                        task("a-review-notes", "Collect notes", parent: "a-review", position: "001"),
                        task("a-agenda", "Agenda for Monday", position: "002", updated: "2027-01-13T09:00:00.000Z"),
                    ],
                    accountID: D.accountA
                ),
                TaskWidgetListSnapshot(
                    id: "a2", title: "Errands", refreshedAt: now.addingTimeInterval(-300),
                    tasks: [task("a-milk", "Buy milk", position: "001")],
                    accountID: D.accountA
                ),
            ]
        )
        snapshot.views = views
        return snapshot
    }

    private func makeView(
        name: String = "Focus",
        members: [TaskWidgetViewMember]? = nil,
        searchText: String = "",
        sort: SavedViewSort = .title,
        reversed: Bool = false
    ) -> TaskWidgetViewSnapshot {
        TaskWidgetViewSnapshot(
            id: viewID,
            name: name,
            members: members ?? [
                TaskWidgetViewMember(accountID: D.accountA, includesAllLists: false, listIDs: ["a1"]),
                TaskWidgetViewMember(accountID: D.accountB, includesAllLists: true, listIDs: []),
            ],
            searchText: searchText,
            sort: sort.rawValue,
            isSortReversed: reversed
        )
    }

    private func looks() -> [TaskWidgetAccountLook] {
        [
            TaskWidgetAccountLook(accountID: D.accountA, colorHex: "#0A84FF", iconName: "briefcase"),
            TaskWidgetAccountLook(accountID: D.accountB, colorHex: "#30D158", iconName: "house"),
        ]
    }

    private func content(
        _ snapshot: TaskWidgetSnapshot,
        live: [String: [TaskWidgetTaskSnapshot]] = [:],
        rowBudget: Int = 10
    ) -> TaskWidgetEntryContent {
        TaskWidgetTimelineLoader.viewContent(
            viewID: viewID, viewTitle: "Focus", snapshot: snapshot, liveTasksByListID: live,
            accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA,
            rowBudget: rowBudget, now: now, calendar: calendar
        )
    }

    private func titles(_ content: TaskWidgetEntryContent) -> [String] {
        content.projection?.rows.map(\.task.title) ?? []
    }

    // MARK: Shared data

    func testAViewIsSharedAsItsDefinitionOnly() throws {
        let id = try XCTUnwrap(UUID(uuidString: viewID))
        let saved = SavedView(
            id: id, name: "Focus",
            members: [SavedViewAccountMember(accountID: D.accountA, includesAllLists: false, listIDs: ["a1"])],
            searchText: "deck", showsCompleted: true, sort: .dueDate, defaultListID: "a1", isSortReversed: true
        )
        let shared = TaskWidgetViewSnapshot(saved)
        XCTAssertEqual(shared.id, viewID)
        XCTAssertEqual(shared.name, "Focus")
        XCTAssertEqual(shared.members, [TaskWidgetViewMember(accountID: D.accountA, includesAllLists: false, listIDs: ["a1"])])
        XCTAssertEqual(shared.searchText, "deck")
        XCTAssertEqual(shared.sort, "dueDate")
        XCTAssertTrue(shared.isSortReversed)

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(shared)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["id", "name", "members", "searchText", "sort", "isSortReversed"])
    }

    func testTheStoreKeepsViewsAndOlderSnapshotsReadWithout() throws {
        let store = TaskWidgetSnapshotStore(directoryURL: directory)
        try store.write(.empty())
        XCTAssertNil(store.read().views)
        try store.setViews([makeView()])
        XCTAssertEqual(store.read().views, [makeView()])
        try store.setViews([])
        XCTAssertNil(store.read().views)
    }

    private final class ViewRecorder: TaskWidgetSnapshotPublishing, @unchecked Sendable {
        var views: [[TaskWidgetViewSnapshot]] = []
        func publishCatalog(authentication: TaskWidgetAuthenticationState, lists: [TaskList], defaultListID: String?) {}
        func publishList(id: String, title: String, tasks: [TaskItem], requestStartedAt: Date) {}
        func setDefaultListID(_ id: String?) {}
        func clear() {}
        func publishSavedViews(_ views: [TaskWidgetViewSnapshot]) { self.views.append(views) }
    }

    private func makeState(publisher: any TaskWidgetSnapshotPublishing) -> AppState {
        var a1 = D.list("a1", "Work")
        a1.accountID = D.accountA
        var b1 = D.list("b1", "Home")
        b1.accountID = D.accountB
        let apiA = AccountFakeTasksAPI(lists: [a1], tasksByListID: ["a1": [D.task("t1")]])
        let apiB = AccountFakeTasksAPI(lists: [b1], tasksByListID: ["b1": [D.task("t2")]])
        let sessions = [
            GoogleAccountSession(accountID: D.accountA, email: D.emailA, api: apiA),
            GoogleAccountSession(accountID: D.accountB, email: D.emailB, api: apiB),
        ]
        return AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService(), legacyKeychain: InMemoryKeychainService()),
            api: apiA,
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService(),
            widgetSnapshotPublisher: publisher,
            accountProvider: FakeGoogleAccountProvider(accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA),
            accountSessions: sessions
        )
    }

    private func savedView(_ name: String) -> SavedView {
        SavedView(
            id: UUID(), name: name,
            members: [
                SavedViewAccountMember(accountID: D.accountA, includesAllLists: true, listIDs: []),
                SavedViewAccountMember(accountID: D.accountB, includesAllLists: true, listIDs: []),
            ],
            searchText: "", showsCompleted: false, sort: .byList, defaultListID: nil
        )
    }

    func testTheAppPublishesViewsAsTheyChange() async {
        let publisher = ViewRecorder()
        let state = makeState(publisher: publisher)
        await state.loadTaskLists()
        XCTAssertEqual(publisher.views.last, [], "no views yet")

        let first = savedView("Everything")
        state.saveView(first)
        XCTAssertEqual(publisher.views.last?.map(\.name), ["Everything"])
        XCTAssertEqual(publisher.views.last?.first?.id, first.id.uuidString)

        var renamed = first
        renamed.name = "All tasks"
        state.saveView(renamed)
        XCTAssertEqual(publisher.views.last?.map(\.name), ["All tasks"])

        state.deleteView(first.id)
        XCTAssertEqual(publisher.views.last, [])
    }

    /// The widget's shared file never holds an account's email or short
    /// name, nor a token, with views published.
    func testTheSharedFileHoldsNoEmailShortNameOrToken() async throws {
        let store = TaskWidgetSnapshotStore(directoryURL: directory)
        let state = makeState(publisher: TaskWidgetSnapshotPublisher(store: store))
        await state.loadTaskLists()
        state.setAccountShortName("Zephyr", for: D.accountA)
        state.setAccountShortName("Quokka", for: D.accountB)
        state.saveView(savedView("Everything"))

        XCTAssertEqual(store.read().views?.map(\.name), ["Everything"])
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let text = String(decoding: try Data(contentsOf: file), as: UTF8.self)
            for secret in [D.emailA, D.emailB, "Zephyr", "Quokka", "access_token", "refresh_token", "accessToken", "refreshToken"] {
                XCTAssertFalse(text.contains(secret), "\(file.lastPathComponent) contains \(secret)")
            }
        }
    }

    // MARK: The Show menu

    func testSourceIdentifiersRoundTrip() {
        XCTAssertEqual(TaskWidgetSource.list("a1").identifier, "list:a1")
        XCTAssertEqual(TaskWidgetSource.view(viewID).identifier, "view:\(viewID)")
        XCTAssertEqual(TaskWidgetSource(identifier: "list:a1"), .list("a1"))
        XCTAssertEqual(TaskWidgetSource(identifier: "view:\(viewID)"), .view(viewID))
        XCTAssertNil(TaskWidgetSource(identifier: "a1"))
        XCTAssertNil(TaskWidgetSource(identifier: "list:"))
        XCTAssertNil(TaskWidgetSource(identifier: "folder:x"))
    }

    func testTheMenuListsViewsFirstThenEachAccountsListsInAccountOrder() {
        let snapshot = makeSnapshot(views: [makeView(name: "Focus")])
        let entries = TaskWidgetSourceCatalog.entries(in: snapshot, accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA)
        XCTAssertEqual(entries.map(\.id), ["view:\(viewID)", "list:a1", "list:a2", "list:b1"])
        XCTAssertEqual(entries.map(\.title), ["Focus", "Work", "Errands", "Home"])
        XCTAssertEqual(entries.map(\.section), [.views, .account(D.accountA), .account(D.accountA), .account(D.accountB)])
    }

    func testAListWithoutAnAccountBelongsToTheDefaultAccount() {
        var snapshot = makeSnapshot()
        snapshot.lists[2].accountID = nil
        let entries = TaskWidgetSourceCatalog.entries(in: snapshot, accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA)
        XCTAssertEqual(entries.map(\.id), ["list:a1", "list:a2", "list:b1"])
        XCTAssertEqual(entries[1].section, .account(D.accountA))
    }

    func testChosenEntriesKeepTheirOrderAndDropWhatIsGone() {
        let snapshot = makeSnapshot(views: [makeView()])
        let entries = TaskWidgetSourceCatalog.entries(
            for: ["list:b1", "view:gone", "view:\(viewID)", "list:gone", "junk"], in: snapshot, defaultAccountID: D.accountA
        )
        XCTAssertEqual(entries.map(\.id), ["list:b1", "view:\(viewID)"])
    }

    func testAnOlderWidgetsListBecomesItsShowChoice() {
        let snapshot = makeSnapshot(views: [makeView()])
        let order = [D.accountA, D.accountB]
        XCTAssertEqual(
            TaskWidgetSourceCatalog.defaultEntry(in: snapshot, legacyListID: "b1", accountOrder: order, defaultAccountID: D.accountA)?.id,
            "list:b1"
        )
        XCTAssertEqual(
            TaskWidgetSourceCatalog.defaultEntry(in: snapshot, legacyListID: nil, accountOrder: order, defaultAccountID: D.accountA)?.id,
            "list:a2", "the app's selected list"
        )
        XCTAssertEqual(
            TaskWidgetSourceCatalog.defaultEntry(in: snapshot, legacyListID: "gone", accountOrder: order, defaultAccountID: D.accountA)?.id,
            "list:a2"
        )
        XCTAssertNil(TaskWidgetSourceCatalog.defaultEntry(
            in: .empty(), legacyListID: nil, accountOrder: order, defaultAccountID: D.accountA
        ))
    }

    // MARK: A view's tasks

    func testAViewMergesItsListsSortedAsTheAppSortsThem() {
        let shown = content(makeSnapshot(views: [makeView(sort: .title)]))
        XCTAssertEqual(shown.viewID, viewID)
        XCTAssertEqual(shown.listTitle, "Focus")
        XCTAssertNil(shown.listID)
        XCTAssertEqual(titles(shown), ["Agenda for Monday", "Pay bills", "Review deck", "Collect notes", "Water plants"])
        XCTAssertEqual(shown.projection?.rows.map(\.isSubtask), [false, false, false, true, false])
        XCTAssertEqual(shown.taskCount, 5)
    }

    func testReverseOrderAndOtherSorts() {
        XCTAssertEqual(
            titles(content(makeSnapshot(views: [makeView(sort: .title, reversed: true)]))),
            ["Water plants", "Review deck", "Collect notes", "Pay bills", "Agenda for Monday"]
        )
        XCTAssertEqual(
            titles(content(makeSnapshot(views: [makeView(sort: .dueDate)]))),
            ["Review deck", "Collect notes", "Water plants", "Agenda for Monday", "Pay bills"]
        )
        XCTAssertEqual(
            titles(content(makeSnapshot(views: [makeView(sort: .lastModified)]))),
            ["Water plants", "Agenda for Monday", "Review deck", "Collect notes", "Pay bills"]
        )
        XCTAssertEqual(
            titles(content(makeSnapshot(views: [makeView(sort: .byList)]))),
            ["Review deck", "Collect notes", "Agenda for Monday", "Water plants", "Pay bills"],
            "Work before Home: account order"
        )
    }

    func testTheViewsFilterTextKeepsMatchesAndTheirParents() {
        let shown = content(makeSnapshot(views: [makeView(searchText: "NOTES")]))
        XCTAssertEqual(titles(shown), ["Review deck", "Collect notes"])
        XCTAssertEqual(shown.taskCount, 2)
    }

    func testRowsCarryTheAccountIconOnlyWhenTheViewSpansAccounts() {
        var snapshot = makeSnapshot(views: [makeView(sort: .byList)])
        snapshot.accountLooks = looks()
        let spanning = content(snapshot)
        XCTAssertEqual(spanning.projection?.rows.first?.accountLook?.iconName, "briefcase")
        XCTAssertEqual(spanning.projection?.rows.last?.accountLook?.iconName, "house")

        snapshot.views = [makeView(members: [TaskWidgetViewMember(accountID: D.accountA, includesAllLists: true, listIDs: [])])]
        let single = content(snapshot)
        XCTAssertEqual(titles(single).count, 4)
        XCTAssertTrue(single.projection?.rows.allSatisfy { $0.accountLook == nil } == true)
    }

    func testEachRowCompletesInItsOwnListAndAccount() {
        var snapshot = makeSnapshot(views: [makeView(sort: .byList)])
        let shown = content(snapshot)
        let targets = (shown.projection?.rows ?? []).map { shown.completionTarget(for: $0) }
        XCTAssertEqual(targets.map { $0?.listID }, ["a1", "a1", "a1", "b1", "b1"], "a subtask too")
        XCTAssertEqual(
            targets.map { $0?.accountID }, [D.accountA, D.accountA, D.accountA, D.accountB, D.accountB]
        )

        for index in snapshot.lists.indices where snapshot.lists[index].id == "a1" { snapshot.lists[index].accountID = nil }
        let older = content(snapshot)
        XCTAssertEqual(
            older.projection?.rows.first.flatMap { older.completionTarget(for: $0)?.accountID }, D.accountA,
            "a list saved before accounts is the default account's"
        )
    }

    func testAListWidgetsRowsCompleteInItsList() {
        let shown = TaskWidgetTimelineLoader.cachedContent(
            listID: "b1", listTitle: "Home", sortOrder: .myOrder, rowBudget: 5, snapshot: makeSnapshot()
        )
        let target = shown.projection?.rows.first.flatMap { shown.completionTarget(for: $0) }
        XCTAssertEqual(target?.listID, "b1")
        XCTAssertEqual(target?.accountID, D.accountB)
    }

    /// A circle tapped offline in the view: the task leaves the view, and
    /// waits under its own account.
    func testCompletingAViewsTaskOfflineQueuesItForItsAccount() async throws {
        let store = TaskWidgetSnapshotStore(directoryURL: directory)
        try store.write(makeSnapshot(views: [makeView(sort: .title)]))
        let before = content(store.read())
        let row = try XCTUnwrap(before.projection?.rows.first { $0.task.id == "b-bills" })
        let target = try XCTUnwrap(before.completionTarget(for: row))
        let api = FakeTasksAPI()
        api.setTaskCompletedResults["b-bills"] = .failure(URLError(.notConnectedToInternet))

        let outcome = await TaskWidgetCompletionCoordinator.complete(
            listID: target.listID, taskID: row.task.id, store: store, keychain: InMemoryKeychainService(),
            api: api, accountID: target.accountID
        )

        XCTAssertEqual(outcome, TaskWidgetCompletionOutcome(result: .queued, sharedStateChanged: true))
        XCTAssertEqual(titles(content(store.read())), ["Agenda for Monday", "Review deck", "Collect notes", "Water plants"])
        let waiting = try XCTUnwrap(store.pendingCompletions.read().first)
        XCTAssertEqual(waiting.listID, "b1")
        XCTAssertEqual(waiting.accountID, D.accountB)
    }

    func testTheRowBudgetLeavesTheRestAsMore() {
        let shown = content(makeSnapshot(views: [makeView(sort: .title)]), rowBudget: 3)
        XCTAssertEqual(titles(shown).count, 3)
        XCTAssertEqual(shown.projection?.remainderCount, 2)
        XCTAssertEqual(shown.taskCount, 5)
    }

    func testLiveTasksWinAndAllLiveListsMakeItLive() {
        let snapshot = makeSnapshot(views: [makeView(sort: .title)])
        let partly = content(snapshot, live: ["a1": [task("a-new", "Brand new", position: "001")]])
        XCTAssertEqual(titles(partly), ["Brand new", "Pay bills", "Water plants"])
        XCTAssertEqual(partly.status, .stale(lastUpdated: now.addingTimeInterval(-600)))

        let fully = content(snapshot, live: ["a1": [], "b1": [task("b-x", "Only one", position: "001")]])
        XCTAssertEqual(titles(fully), ["Only one"])
        XCTAssertEqual(fully.status, .live)
    }

    func testADeletedViewSaysSo() {
        let shown = content(makeSnapshot(views: []))
        XCTAssertEqual(shown.status, .viewDeleted)
        XCTAssertEqual(shown.viewID, viewID)
        XCTAssertEqual(shown.listTitle, "Focus")
        XCTAssertNil(shown.projection)
    }

    func testAMissingListOrAccountShowsWhatIsLeft() {
        let view = makeView(members: [
            TaskWidgetViewMember(accountID: D.accountA, includesAllLists: false, listIDs: ["a1", "gone"]),
            TaskWidgetViewMember(accountID: D.accountC, includesAllLists: true, listIDs: []),
        ])
        let shown = content(makeSnapshot(views: [view]))
        XCTAssertEqual(titles(shown), ["Agenda for Monday", "Review deck", "Collect notes"])
    }

    func testSignedOutShowsNoTasks() {
        var snapshot = makeSnapshot(views: [makeView()])
        snapshot.authentication = .signedOut
        let shown = content(snapshot)
        XCTAssertEqual(shown.status, .signedOut)
        XCTAssertNil(shown.projection)
    }

    // MARK: Loading

    private actor ListAPI: TasksAPIProtocol {
        let tasksByListID: [String: [TaskItem]]
        let fails: Bool
        let rejects: Bool
        private(set) var fetched: [String] = []
        init(_ tasksByListID: [String: [TaskItem]], fails: Bool = false, rejects: Bool = false) {
            self.tasksByListID = tasksByListID
            self.fails = fails
            self.rejects = rejects
        }
        func listTaskLists() async throws -> [TaskList] { [] }
        func renameTaskList(listId: String, title: String) async throws -> TaskList { throw URLError(.badServerResponse) }
        func deleteTaskList(listId: String) async throws { throw URLError(.badServerResponse) }
        func createTaskList(title: String) async throws -> TaskList { throw URLError(.badServerResponse) }
        func listTasks(listId: String, showCompleted: Bool, showHidden: Bool) async throws -> [TaskItem] {
            fetched.append(listId)
            if rejects { throw APIError.unauthorized }
            if fails { throw URLError(.notConnectedToInternet) }
            return tasksByListID[listId] ?? []
        }
        func createTask(listId: String, title: String, notes: String?, due: String?, parentId: String?) async throws -> TaskItem {
            throw URLError(.badServerResponse)
        }
        func updateTask(listId: String, taskId: String, task: TaskItem) async throws -> TaskItem { throw URLError(.badServerResponse) }
        func deleteTask(listId: String, taskId: String) async throws {}
        func moveTask(
            listId: String, taskId: String, parentId: String?, previousTaskId: String?, destinationListId: String?
        ) async throws -> TaskItem {
            throw URLError(.badServerResponse)
        }
        func setTaskCompleted(listId: String, taskId: String) async throws -> TaskItem { throw URLError(.badServerResponse) }
    }

    func testKnownOfflineShowsTheSavedViewWithoutAskingGoogle() async throws {
        let store = TaskWidgetSnapshotStore(directoryURL: directory)
        try store.write(makeSnapshot(views: [makeView(sort: .title)]))
        let api = ListAPI([:])

        let shown = await TaskWidgetTimelineLoader.loadLiveView(
            viewID: viewID, viewTitle: nil, store: store, keychain: InMemoryKeychainService(),
            accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA, makeAPI: { _ in api },
            rowBudget: 10, isOffline: true, now: now, calendar: calendar
        )

        XCTAssertEqual(titles(shown), ["Agenda for Monday", "Pay bills", "Review deck", "Collect notes", "Water plants"])
        let fetched = await api.fetched
        XCTAssertTrue(fetched.isEmpty)
    }

    func testLoadingFetchesEachListWithItsOwnAccountAndFallsBackWhenOffline() async throws {
        let store = TaskWidgetSnapshotStore(directoryURL: directory)
        try store.write(makeSnapshot(views: [makeView(sort: .title)]))
        let fresh = TaskItem(
            id: "a-fresh", title: "Fresh from Google", notes: "private", status: .needsAction, due: nil,
            selfLink: nil, parent: nil, position: "001", updated: nil
        )
        let apiA = ListAPI(["a1": [fresh]])
        let apiB = ListAPI([:], fails: true)
        let shown = await TaskWidgetTimelineLoader.loadLiveView(
            viewID: viewID, viewTitle: "Focus", store: store, keychain: InMemoryKeychainService(),
            accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA,
            makeAPI: { accountID in accountID == D.accountB ? apiB : apiA },
            rowBudget: 10, now: now, calendar: calendar
        )
        XCTAssertEqual(titles(shown), ["Fresh from Google", "Pay bills", "Water plants"])
        XCTAssertEqual(shown.status, .stale(lastUpdated: now.addingTimeInterval(-600)))
        let fetchedA = await apiA.fetched
        let fetchedB = await apiB.fetched
        XCTAssertEqual(fetchedA, ["a1"])
        XCTAssertEqual(fetchedB, ["b1"])
        XCTAssertEqual(store.read().lists.first { $0.id == "a1" }?.tasks.map(\.id), ["a-fresh"], "saved for next time")
        let saved = String(decoding: try JSONEncoder().encode(store.read()), as: UTF8.self)
        XCTAssertFalse(saved.contains("private"), "notes never reach the shared file")
    }

    /// A task completed in the widget while offline stays out of the view
    /// until TaskMenu has sent it.
    func testAViewLeavesOutTasksWaitingToBeCompleted() async throws {
        let store = TaskWidgetSnapshotStore(directoryURL: directory)
        try store.write(makeSnapshot(views: [makeView(sort: .title)]))
        try store.pendingCompletions.append([
            TaskWidgetPendingCompletion(
                listID: "a1", task: TaskWidgetTaskSnapshot(id: "a-done", title: "Done offline"), accountID: D.accountA
            ),
        ])
        let fetched = ["a-done": "Done offline", "a-fresh": "Fresh from Google"].map { id, title in
            TaskItem(
                id: id, title: title, notes: nil, status: .needsAction, due: nil,
                selfLink: nil, parent: nil, position: "001", updated: nil
            )
        }
        let apiA = ListAPI(["a1": fetched])
        let apiB = ListAPI([:], fails: true)
        let shown = await TaskWidgetTimelineLoader.loadLiveView(
            viewID: viewID, viewTitle: "Focus", store: store, keychain: InMemoryKeychainService(),
            accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA,
            makeAPI: { accountID in accountID == D.accountB ? apiB : apiA },
            rowBudget: 10, now: now, calendar: calendar
        )
        XCTAssertEqual(titles(shown), ["Fresh from Google", "Pay bills", "Water plants"])
    }

    /// An account Google turns away is signed out of the widget, as a list
    /// widget does, and the view shows the other account's lists.
    func testARejectedAccountLeavesTheViewWithTheOthers() async throws {
        let store = TaskWidgetSnapshotStore(directoryURL: directory)
        try store.write(makeSnapshot(views: [makeView(sort: .title)]))
        let keychain = InMemoryKeychainService(accessGroup: "shared-group")
        try AccountKeychainFixtures.seedAccount(keychain, D.accountA, email: D.emailA)
        try AccountKeychainFixtures.seedAccount(keychain, D.accountB, email: D.emailB)
        try AccountKeychainFixtures.seedIndex(keychain, [D.accountA, D.accountB], defaultAccountID: D.accountA)
        let fresh = TaskItem(
            id: "a-fresh", title: "Fresh from Google", notes: nil, status: .needsAction, due: nil,
            selfLink: nil, parent: nil, position: "001", updated: nil
        )
        let apiA = ListAPI(["a1": [fresh]])
        let apiB = ListAPI([:], rejects: true)
        let shown = await TaskWidgetTimelineLoader.loadLiveView(
            viewID: viewID, viewTitle: "Focus", store: store, keychain: keychain,
            accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA,
            makeAPI: { accountID in accountID == D.accountB ? apiB : apiA },
            rowBudget: 10, now: now, calendar: calendar
        )
        XCTAssertEqual(titles(shown), ["Fresh from Google"])
        XCTAssertEqual(shown.status, .live)
        XCTAssertFalse(store.read().lists.contains { $0.accountID == D.accountB }, "the rejected account's tasks are dropped")
        XCTAssertNil(try keychain.readString(key: AccountKeychainFixtures.accountKey(AccountKeychainFixtures.refreshKey, D.accountB)))
        XCTAssertNotNil(try keychain.readString(key: AccountKeychainFixtures.accountKey(AccountKeychainFixtures.refreshKey, D.accountA)))
    }

    // MARK: The view link

    func testTheViewLinkRoundTrips() throws {
        let url = try XCTUnwrap(TaskWidgetDeepLink.url(forViewID: viewID))
        XCTAssertEqual(url.absoluteString, "taskmenu://widget/view?id=\(viewID)")
        XCTAssertEqual(TaskWidgetDeepLink.parse(url), .view(id: viewID))
        XCTAssertNil(TaskWidgetDeepLink.url(forViewID: ""))
        XCTAssertNil(TaskWidgetDeepLink.parse(try XCTUnwrap(URL(string: "taskmenu://widget/view"))))
    }

    private final class ViewRoutingState: DeepLinkAppStateRouting, DeepLinkViewRouting {
        var isSignedIn = true
        var taskLists: [TaskList] = [D.list("a1", "Work")]
        let primaryPane = TaskListPane(id: .primary)
        var savedViews: [SavedView] = []
        func view(withID id: UUID) -> SavedView? { FixedView(id: id)?.view ?? savedViews.first { $0.id == id } }
        private(set) var selectedViews: [UUID] = []
        private(set) var selectedLists: [String] = []
        func bootstrapSignedInState() async {}
        func selectList(_ listId: String, in pane: TaskListPane?) async { selectedLists.append(listId) }
        func selectView(_ id: UUID, in pane: TaskListPane?) async { selectedViews.append(id) }
    }

    private final class Popover: DeepLinkPopoverPresenting {
        private(set) var shown = 0
        func showPopover() { shown += 1 }
    }

    func testTheViewLinkOpensTheViewInTaskMenu() async throws {
        let id = try XCTUnwrap(UUID(uuidString: viewID))
        let state = ViewRoutingState()
        state.savedViews = [SavedView(id: id, name: "Focus", members: [], searchText: "", showsCompleted: false, sort: .byList, defaultListID: nil)]
        let popover = Popover()
        var activated = 0
        await TaskWidgetDeepLinkRouter.route(
            url: try XCTUnwrap(TaskWidgetDeepLink.url(forViewID: viewID)),
            activate: { activated += 1 }, appState: state, popover: popover
        )
        XCTAssertEqual(activated, 1)
        XCTAssertEqual(state.selectedViews, [id])
        XCTAssertEqual(popover.shown, 1)

        // A deleted view still opens TaskMenu, on whatever it shows.
        state.savedViews = []
        await TaskWidgetDeepLinkRouter.route(
            url: try XCTUnwrap(TaskWidgetDeepLink.url(forViewID: viewID)),
            activate: { activated += 1 }, appState: state, popover: popover
        )
        XCTAssertEqual(state.selectedViews, [id])
        XCTAssertEqual(popover.shown, 2)

        // A widget of Today opens Today.
        await TaskWidgetDeepLinkRouter.route(
            url: try XCTUnwrap(TaskWidgetDeepLink.url(forViewID: FixedView.today.id.uuidString)),
            activate: {}, appState: state, popover: popover
        )
        XCTAssertEqual(state.selectedViews, [id, FixedView.today.id])
    }
}
