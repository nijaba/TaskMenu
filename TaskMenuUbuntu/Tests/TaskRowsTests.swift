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
