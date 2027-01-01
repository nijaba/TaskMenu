import XCTest
@testable import TaskMenu

/// The rows of a list, and how they wait after a click on a circle.
final class TaskRowsTests: XCTestCase {
    private func task(_ id: String, parent: String? = nil, done: Bool = false) -> TaskItem {
        TaskItem(id: id, title: id, status: done ? .completed : .needsAction, selfLink: nil, parent: parent, updated: nil)
    }

    private func entry(_ task: TaskItem) -> TaskListTaskEntry {
        TaskListTaskEntry(task: task, indentLevel: task.parent == nil ? 0 : 1, section: .active)
    }

    private func names(_ rows: [ListRow]) -> [String] {
        rows.map {
            switch $0 {
            case .task(let entry): entry.task.id
            case let .completedSubtasks(parentID, count, isOpen): "\(parentID):\(count)\(isOpen ? " open" : "")"
            case .newSubtask(let parentID): "\(parentID)+"
            case .showOlder: "older"
            case .heading(let heading): "[\(heading.title() ?? heading.rowID)]"
            }
        }
    }

    private var entries: [TaskListTaskEntry] {
        [
            task("a"), task("a1", parent: "a"), task("a2", parent: "a", done: true), task("a3", parent: "a", done: true),
            task("b"), task("b1", parent: "b", done: true), task("c"),
        ].map(entry)
    }

    func testCompletedSubtasksAreBehindALine() {
        XCTAssertEqual(
            names(ListRow.rows(entries, folded: [], open: ["a"], isSearching: false)),
            ["a", "a1", "a:2 open", "a2", "a3", "b", "b:1", "c"]
        )
    }

    func testAFoldedTaskHidesTheLineToo() {
        XCTAssertEqual(
            names(ListRow.rows(entries, folded: ["a"], open: ["a"], isSearching: false)), ["a", "b", "b:1", "c"]
        )
    }

    func testASearchShowsCompletedSubtasksInline() {
        XCTAssertEqual(
            names(ListRow.rows(entries, folded: [], open: [], isSearching: true)), ["a", "a1", "a2", "a3", "b", "b1", "c"]
        )
    }

    func testTheFieldForSubtasksIsRightUnderItsTask() {
        XCTAssertEqual(
            names(ListRow.rows(entries, folded: ["a"], open: [], isSearching: false, addingUnder: "b")), ["a", "b", "b+", "b:1", "c"]
        )
    }

    func testAHeadingIsAboveTheFirstTaskOfItsList() {
        let rows = ListRow.rows(entries, folded: [], open: [], isSearching: false)
        XCTAssertEqual(
            names(ListRow.headed(rows) { .list($0.id == "c" ? "2" : "1") }),
            ["[heading:list-1]", "a", "a1", "a:2", "b", "b:1", "[heading:list-2]", "c"]
        )
        XCTAssertEqual(names(ListRow.headed(rows) { _ in nil }), names(rows), "Completed has none")
    }

    // MARK: - Dropping

    /// Rows: 0 a, 1 a1, 2 a:2, 3 b, 4 b:1, 5 c.
    private func destination(
        _ drop: TaskRowDrop, of id: String, hasSubtasks: Bool = false, folded: Set<String> = [],
        reversed: Bool = false, listIDs: [String: String]? = nil
    ) -> TaskMoveDestination? {
        drop.destination(
            of: entries.first { $0.task.id == id }!.task,
            in: ListRow.rows(entries, folded: folded, open: [], isSearching: false), entries: entries,
            hasSubtasks: hasSubtasks, reversed: reversed, listIDs: listIDs
        )
    }

    func testATaskDroppedOnAnotherBecomesItsLastSubtask() {
        XCTAssertEqual(destination(.onto(row: 0), of: "c"), .init(parentID: "a", previousTaskID: "a1"))
        XCTAssertEqual(destination(.onto(row: 0), of: "c", folded: ["a"]), .init(parentID: "a", previousTaskID: "a1"))
        XCTAssertEqual(destination(.onto(row: 5), of: "a1"), .init(parentID: "c", previousTaskID: nil))
    }

    func testOneLevelOfSubtasksOnly() {
        XCTAssertNil(destination(.onto(row: 1), of: "c"), "on a subtask")
        XCTAssertNil(destination(.onto(row: 2), of: "c"), "on the line over completed ones")
        XCTAssertNil(destination(.onto(row: 5), of: "a", hasSubtasks: true), "with subtasks of its own")
        XCTAssertNil(destination(.onto(row: 5), of: "c"), "on itself")
    }

    func testATaskDroppedAmongSubtasksJoinsThem() {
        XCTAssertEqual(destination(.above(row: 1), of: "c"), .init(parentID: "a", previousTaskID: nil))
        XCTAssertEqual(destination(.above(row: 2), of: "c"), .init(parentID: "a", previousTaskID: "a1"))
        // One with subtasks stays a task of its own.
        XCTAssertEqual(destination(.above(row: 1), of: "b", hasSubtasks: true), .init(parentID: nil, previousTaskID: "a"))
    }

    func testBetweenTasksItKeepsItsLevel() {
        XCTAssertEqual(destination(.above(row: 0), of: "c"), .init(parentID: nil, previousTaskID: nil))
        XCTAssertEqual(destination(.above(row: 3), of: "c"), .init(parentID: nil, previousTaskID: "a"))
        XCTAssertEqual(destination(.above(row: 3), of: "c", reversed: true), .init(parentID: nil, previousTaskID: "b"))
        XCTAssertEqual(destination(.above(row: 6), of: "a1"), .init(parentID: "c", previousTaskID: nil))
    }

    func testInAViewOnlyUnderATaskOfTheSameList() {
        let listIDs = ["a": "one", "a1": "one", "b": "two", "c": "two"]
        XCTAssertNil(destination(.onto(row: 0), of: "c", listIDs: listIDs))
        XCTAssertEqual(destination(.onto(row: 3), of: "c", listIDs: listIDs), .init(parentID: "b", previousTaskID: nil))
    }

    /// All shows an open subtask of a completed task as a row of its own.
    func testNothingGoesUnderOrAfterASubtaskShownAsARow() {
        let rows = entries + [TaskListTaskEntry(task: task("s", parent: "done"), indentLevel: 0, section: .active)]
        let listIDs = Dictionary(uniqueKeysWithValues: rows.map { ($0.task.id, "one") })
        func drop(_ drop: TaskRowDrop) -> TaskMoveDestination? {
            drop.destination(
                of: rows[0].task, in: ListRow.rows(rows, folded: [], open: [], isSearching: false), entries: rows,
                hasSubtasks: false, reversed: false, listIDs: listIDs
            )
        }
        XCTAssertNil(drop(.onto(row: 6)))
        XCTAssertEqual(drop(.above(row: 7)), .init(parentID: nil, previousTaskID: "c"))
    }

    // MARK: - Holding

    @MainActor
    private func makeState() async -> (AppState, TaskListPane) {
        let reminders = ReminderSchedule(
            defaults: UserDefaults(suiteName: "task-rows-\(UUID().uuidString)")!, show: { _ in }, withdraw: { _ in }
        )
        let state = AppStateFactory.make(LaunchOptions(arguments: ["taskmenu", "--testing-window"]), reminders: reminders)
        await state.refreshEverything()
        return (state, state.primaryPane)
    }

    /// To tell held rows from the current ones.
    @MainActor
    private func noRows(_ state: AppState) -> TaskRows {
        TaskRows(state: state, pane: TaskListPane(id: .makeWindowPaneID()))
    }

    @MainActor
    func testASecondClickUndoesTheFirstWithItsSubtasks() async throws {
        let (state, pane) = await makeState()
        let shown = TaskHold.Shown(state: state, pane: pane)
        let rows = TaskRows(state: state, pane: pane)
        let parent = try XCTUnwrap(pane.tasks.first { task in pane.tasks.contains { $0.parent == task.id && !$0.isCompleted } })
        let subtask = try XCTUnwrap(pane.tasks.first { $0.parent == parent.id && !$0.isCompleted })
        let hold = TaskHold(duration: .seconds(30))

        XCTAssertEqual(hold.click(parent, among: pane.tasks, rows: rows, for: shown).map(\.id), [parent.id])
        XCTAssertTrue(hold.task(parent).isCompleted)
        XCTAssertTrue(hold.task(subtask).isCompleted)
        XCTAssertEqual(hold.rows(TaskRows(state: state, pane: pane), for: shown).active.map(\.task.id), rows.active.map(\.task.id))

        let undone = hold.click(parent, among: pane.tasks, rows: rows, for: shown).map(\.id)
        XCTAssertEqual(undone.first, parent.id)
        XCTAssertTrue(undone.contains(subtask.id))
        XCTAssertFalse(hold.task(parent).isCompleted)
        XCTAssertFalse(hold.task(subtask).isCompleted)
    }

    @MainActor
    func testTheRowsMoveOnAfterAMoment() async throws {
        let (state, pane) = await makeState()
        let shown = TaskHold.Shown(state: state, pane: pane)
        let hold = TaskHold(duration: .milliseconds(20))
        let ended = expectation(description: "the rows can move")
        hold.onEnd = { ended.fulfill() }
        let task = try XCTUnwrap(pane.tasks.first { !$0.isCompleted })
        _ = hold.click(task, among: pane.tasks, rows: noRows(state), for: shown)
        XCTAssertTrue(hold.rows(TaskRows(state: state, pane: pane), for: shown).isEmpty)
        await fulfillment(of: [ended], timeout: 5)
        XCTAssertFalse(hold.rows(TaskRows(state: state, pane: pane), for: shown).isEmpty)
        XCTAssertFalse(hold.task(task).isCompleted)
    }

    @MainActor
    func testSeveralTasksKeepTheirCirclesUntilTheyAreSent() async throws {
        let (state, pane) = await makeState()
        let shown = TaskHold.Shown(state: state, pane: pane)
        let hold = TaskHold(duration: .milliseconds(20))
        let ended = expectation(description: "the rows can move")
        hold.onEnd = { ended.fulfill() }
        let tasks = Array(pane.tasks.filter { !$0.isCompleted && $0.parent == nil }.suffix(2))
        hold.begin(tasks, completed: true, among: pane.tasks, rows: noRows(state), for: shown)
        await fulfillment(of: [ended], timeout: 5)
        XCTAssertTrue(tasks.map(hold.task).allSatisfy(\.isCompleted))
        hold.onEnd = {}
        hold.sent()
        XCTAssertFalse(tasks.map(hold.task).contains(where: \.isCompleted))
    }

    @MainActor
    func testAnotherListIsShownAtOnce() async throws {
        let (state, pane) = await makeState()
        let hold = TaskHold(duration: .seconds(30))
        let task = try XCTUnwrap(pane.tasks.first { !$0.isCompleted })
        _ = hold.click(task, among: pane.tasks, rows: noRows(state), for: TaskHold.Shown(state: state, pane: pane))
        pane.searchText = "a"
        XCTAssertFalse(hold.rows(TaskRows(state: state, pane: pane), for: TaskHold.Shown(state: state, pane: pane)).isEmpty)
        XCTAssertFalse(hold.task(task).isCompleted)
    }
}
