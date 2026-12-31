import XCTest
@testable import TaskMenu

/// Bulk actions on a multi-selection loop through the single-task methods,
/// so the optimistic updates, reminders and ordering rules still apply.
/// Runs against `DemoTasksAPI` ("demo-today", "demo-work",
/// "demo-personal") behind a wrapper that can fail chosen tasks.
@MainActor
final class AppStateBulkActionTests: XCTestCase {
    private var isolated: IsolatedDefaults!
    private var api: FailingTasksAPI!
    private var state: AppState!

    override func setUp() async throws {
        isolated = IsolatedDefaults()
        api = FailingTasksAPI()
        state = AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService()),
            api: api,
            userDefaults: isolated.defaults,
            dueDateNotificationService: TestDueDateNotificationService(),
            globalHotKeys: FakeGlobalHotKeyService(),
            systemShortcuts: FakeSystemShortcuts()
        )
        state.isSignedIn = true
        await state.loadTaskLists()
    }

    override func tearDown() async throws {
        isolated.tearDown()
        isolated = nil
        api = nil
        state = nil
    }

    private func tasks(_ ids: [String], in pane: TaskListPane? = nil) -> [TaskItem] {
        let pane = pane ?? state.primaryPane
        return ids.compactMap { id in pane.tasks.first { $0.id == id } }
    }

    private func task(_ id: String) -> TaskItem? {
        state.primaryPane.tasks.first { $0.id == id }
    }

    func testMarkDoneCompletesEveryTask() async {
        let result = await state.setTasksCompleted(true, tasks(["today-standup", "today-walk"]))
        XCTAssertEqual(result, BulkTaskActionResult(succeeded: 2))
        XCTAssertEqual(task("today-standup")?.isCompleted, true)
        XCTAssertEqual(task("today-walk")?.isCompleted, true)
        XCTAssertEqual(task("today-invoice")?.isCompleted, false)
        XCTAssertNil(state.errorMessage)
    }

    func testMarkNotDoneReopensOnlyCompletedTasks() async {
        let result = await state.setTasksCompleted(false, tasks(["today-inbox", "today-walk"]))
        XCTAssertEqual(result, BulkTaskActionResult(succeeded: 1, skipped: 1))
        XCTAssertEqual(task("today-inbox")?.isCompleted, false)
        XCTAssertEqual(task("today-walk")?.isCompleted, false)
    }

    /// Completing a parent completes its subtasks; a subtask that is also
    /// selected must not be toggled back open.
    func testMarkDoneWithAParentAndItsSubtaskLeavesBothDone() async {
        let result = await state.setTasksCompleted(true, tasks(["today-review", "today-review-api"]))
        XCTAssertEqual(result.failed, 0)
        XCTAssertEqual(task("today-review")?.isCompleted, true)
        XCTAssertEqual(task("today-review-api")?.isCompleted, true)
        XCTAssertEqual(task("today-review-tests")?.isCompleted, true)
    }

    func testDeleteRemovesEveryTaskAndASelectedSubtaskOfADeletedParent() async {
        let result = await state.deleteTasks(tasks(["today-review", "today-review-api", "today-walk"]))
        XCTAssertEqual(result.failed, 0)
        for id in ["today-review", "today-review-api", "today-review-tests", "today-walk"] {
            XCTAssertNil(task(id), id)
        }
        XCTAssertNotNil(task("today-standup"))
    }

    /// The tasks land on top of the destination in the order they had.
    func testMoveKeepsTheTasksInTheirOrder() async {
        state.sideBySideListsEnabled = true
        await state.selectList("demo-work", in: state.secondaryPane)
        await state.refreshTasks(in: state.secondaryPane)
        let result = await state.moveTasks(
            tasks(["today-standup", "today-invoice", "today-walk"]),
            toList: "demo-work"
        )
        XCTAssertEqual(result, BulkTaskActionResult(succeeded: 3))
        let destinationRoots = state.rootTasks(in: state.secondaryPane).map(\.id)
        XCTAssertEqual(Array(destinationRoots.prefix(4)), ["today-standup", "today-invoice", "today-walk", "work-launch"])
        XCTAssertEqual(state.rootTasks(in: state.primaryPane).map(\.id).filter { !$0.hasPrefix("today-inbox") }, ["today-review"])
    }

    /// A subtask cannot leave its parent on its own: it moves with a
    /// selected parent and is skipped otherwise.
    func testMoveTakesSubtasksWithTheirParentAndSkipsLoneSubtasks() async {
        let withParent = await state.moveTasks(tasks(["today-review", "today-review-api"]), toList: "demo-work")
        XCTAssertEqual(withParent, BulkTaskActionResult(succeeded: 2))
        XCTAssertNil(task("today-review-api"))

        state.sideBySideListsEnabled = true
        await state.selectList("demo-work", in: state.secondaryPane)
        await state.refreshTasks(in: state.secondaryPane)
        let lone = await state.moveTasks(tasks(["work-launch-copy", "work-roadmap"], in: state.secondaryPane), toList: "demo-personal", from: state.secondaryPane)
        XCTAssertEqual(lone, BulkTaskActionResult(succeeded: 1, skipped: 1))
        XCTAssertNotNil(state.secondaryPane.tasks.first { $0.id == "work-launch-copy" })
    }

    func testAPartialFailureIsReportedWithACount() async {
        await api.fail(taskIDs: ["today-walk"])
        let result = await state.deleteTasks(tasks(["today-standup", "today-walk", "today-invoice"]))
        XCTAssertEqual(result, BulkTaskActionResult(succeeded: 2, failed: 1))
        XCTAssertNotNil(task("today-walk"))
        XCTAssertNil(task("today-standup"))
        let message = try? XCTUnwrap(state.errorMessage)
        XCTAssertTrue(message?.contains("1 of 3 tasks") == true, message ?? "nil")
    }

    func testAFailedMarkDoneIsRevertedAndCounted() async {
        await api.fail(taskIDs: ["today-walk"])
        let result = await state.setTasksCompleted(true, tasks(["today-standup", "today-walk"]))
        XCTAssertEqual(result, BulkTaskActionResult(succeeded: 1, failed: 1))
        XCTAssertEqual(task("today-walk")?.isCompleted, false)
        XCTAssertTrue(state.errorMessage?.contains("1 of 2 tasks") == true, state.errorMessage ?? "nil")
    }

    func testAFailedMoveIsRolledBackAndCounted() async {
        await api.fail(taskIDs: ["today-invoice"])
        let result = await state.moveTasks(tasks(["today-standup", "today-invoice"]), toList: "demo-work")
        XCTAssertEqual(result, BulkTaskActionResult(succeeded: 1, failed: 1))
        XCTAssertNotNil(task("today-invoice"))
        XCTAssertNil(task("today-standup"))
    }

    func testOneTaskFailingAloneKeepsTheUsualMessage() async {
        await api.fail(taskIDs: ["today-walk"])
        let result = await state.deleteTasks(tasks(["today-walk"]))
        XCTAssertEqual(result, BulkTaskActionResult(failed: 1))
        XCTAssertFalse(state.errorMessage?.contains("of 1") ?? true)
    }
}

/// `DemoTasksAPI` that fails updates, deletes and moves of chosen tasks.
private actor FailingTasksAPI: TasksAPIProtocol {
    private let wrapped = DemoTasksAPI()
    private var failingTaskIDs: Set<String> = []

    func fail(taskIDs: Set<String>) {
        failingTaskIDs = taskIDs
    }

    private func check(_ taskID: String) throws {
        if failingTaskIDs.contains(taskID) {
            throw APIError.serverError(500, "Backend Error")
        }
    }

    func listTaskLists() async throws -> [TaskList] {
        try await wrapped.listTaskLists()
    }

    func renameTaskList(listId: String, title: String) async throws -> TaskList {
        try await wrapped.renameTaskList(listId: listId, title: title)
    }

    func deleteTaskList(listId: String) async throws {
        try await wrapped.deleteTaskList(listId: listId)
    }

    func createTaskList(title: String) async throws -> TaskList {
        try await wrapped.createTaskList(title: title)
    }

    func listTasks(listId: String, showCompleted: Bool, showHidden: Bool) async throws -> [TaskItem] {
        try await wrapped.listTasks(listId: listId, showCompleted: showCompleted, showHidden: showHidden)
    }

    func createTask(listId: String, title: String, notes: String?, due: String?, parentId: String?) async throws -> TaskItem {
        try await wrapped.createTask(listId: listId, title: title, notes: notes, due: due, parentId: parentId)
    }

    func updateTask(listId: String, taskId: String, task: TaskItem) async throws -> TaskItem {
        try check(taskId)
        return try await wrapped.updateTask(listId: listId, taskId: taskId, task: task)
    }

    func deleteTask(listId: String, taskId: String) async throws {
        try check(taskId)
        try await wrapped.deleteTask(listId: listId, taskId: taskId)
    }

    func moveTask(
        listId: String,
        taskId: String,
        parentId: String?,
        previousTaskId: String?,
        destinationListId: String?
    ) async throws -> TaskItem {
        try check(taskId)
        return try await wrapped.moveTask(
            listId: listId,
            taskId: taskId,
            parentId: parentId,
            previousTaskId: previousTaskId,
            destinationListId: destinationListId
        )
    }
}
