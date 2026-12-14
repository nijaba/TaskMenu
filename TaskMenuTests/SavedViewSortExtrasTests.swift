import XCTest
@testable import TaskMenu

/// Saved views get the list sorts' newer options: "Last modified" (newest
/// first, tasks without a time last) and Reverse order, saved with the
/// view. Drag reordering stays only in "By list" unreversed.
@MainActor
final class SavedViewSortExtrasTests: XCTestCase {
    private typealias D = AccountTestData

    private func task(_ id: String, title: String? = nil, updatedHoursAgo: Double? = nil, due: String? = nil, position: Int) -> TaskItem {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        return TaskItem(
            id: id,
            title: title ?? id,
            notes: nil,
            status: .needsAction,
            due: due,
            selfLink: nil,
            parent: nil,
            position: String(format: "%020d", position),
            updated: updatedHoursAgo.map { DateFormatting.formatRFC3339Timestamp(now.addingTimeInterval(-$0 * 3600)) }
        )
    }

    private let lists = [D.list("a1", "Inbox"), D.list("b1", "Work")]

    func testLastModifiedIsOfferedAndNamed() {
        XCTAssertTrue(SavedViewSort.allCases.contains(.lastModified))
        XCTAssertEqual(SavedViewSort.lastModified.displayName, "Last modified")
    }

    func testLastModifiedPutsTheNewestFirstAndUntimedLast() {
        let tasks = [
            task("old", updatedHoursAgo: 48, position: 0),
            task("none", position: 1),
            task("new", updatedHoursAgo: 1, position: 2),
        ]
        let sorted = SavedViewSorting.sorted(
            tasks, by: .lastModified, listIDByTaskID: ["old": "a1", "none": "a1", "new": "b1"], lists: lists
        )
        XCTAssertEqual(sorted.map(\.id), ["new", "old", "none"])
    }

    func testReversingFlipsTheOrderButKeepsUndatedLast() {
        let tasks = [
            task("old", updatedHoursAgo: 48, position: 0),
            task("none", position: 1),
            task("new", updatedHoursAgo: 1, position: 2),
        ]
        let ids = ["old": "a1", "none": "a1", "new": "b1"]
        XCTAssertEqual(
            SavedViewSorting.sorted(tasks, by: .lastModified, reversed: true, listIDByTaskID: ids, lists: lists).map(\.id),
            ["old", "new", "none"]
        )
        let titled = [task("b", title: "Banana", position: 0), task("a", title: "Apple", position: 1)]
        XCTAssertEqual(
            SavedViewSorting.sorted(titled, by: .title, reversed: true, listIDByTaskID: ["a": "a1", "b": "a1"], lists: lists).map(\.id),
            ["b", "a"]
        )
    }

    func testOlderSavedViewsLoadUnreversed() throws {
        let json = #"[{"id":"6F1C2D8E-0000-4000-8000-000000000001","name":"Old","members":[],"searchText":"","showsCompleted":true,"sort":"title"}]"#
        let views = try JSONDecoder().decode([SavedView].self, from: Data(json.utf8))
        XCTAssertEqual(views.first?.isSortReversed, false)
    }

    func testTheReverseSwitchIsSavedWithTheViewAndStopsDragging() async throws {
        let suite = "dev.crazytan.TaskMenu.tests.viewsortextras.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let api = AccountFakeTasksAPI(lists: [D.list("a1", "Inbox")], tasksByListID: ["a1": [D.task("t1"), D.task("t2")]])
        let state = AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService(), legacyKeychain: InMemoryKeychainService()),
            api: api,
            userDefaults: defaults,
            dueDateNotificationService: TestDueDateNotificationService(),
            accountProvider: FakeGoogleAccountProvider(accountOrder: [D.accountA], defaultAccountID: D.accountA),
            accountSessions: [GoogleAccountSession(accountID: D.accountA, email: D.emailA, api: api)]
        )
        await state.loadTaskLists()
        let view = SavedView(
            id: UUID(), name: "V",
            members: [SavedViewAccountMember(accountID: D.accountA, includesAllLists: true, listIDs: [])],
            searchText: "", showsCompleted: true, sort: .byList, defaultListID: "a1"
        )
        state.saveView(view)
        await state.selectView(view.id)
        XCTAssertTrue(state.canReorderTasks(in: state.primaryPane))

        state.setViewSortReversed(true, in: state.primaryPane)

        XCTAssertEqual(state.savedViews.first?.isSortReversed, true)
        XCTAssertEqual(SavedViewStore.load(from: defaults).first?.isSortReversed, true)
        XCTAssertFalse(state.canReorderTasks(in: state.primaryPane), "a reversed view cannot be dragged")
    }

    func testTheViewSortMenuOffersReverseOrder() {
        let header = TaskListHeaderView()
        header.render(
            listTitle: "V", taskLists: [], selectedListID: nil, sortOrder: .myOrder, isLoading: false,
            viewSort: .lastModified, viewSortReversed: true
        )
        let menu = header.sortMenu()
        XCTAssertEqual(menu.items.first { $0.title == "Last modified" }?.state, .on)
        XCTAssertEqual(menu.items.first { $0.title == "Reverse order" }?.state, .on)
    }
}
