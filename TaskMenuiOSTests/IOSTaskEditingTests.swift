import XCTest
@testable import TaskMenu

/// A fake Google whose connection can be cut and whose writes can be refused.
actor SwitchableGoogle: TasksAPIProtocol {
    enum Mode { case online, offline, refusing }
    private let google = TestingWindowTasksAPI()
    private var mode = Mode.online
    private(set) var updateCount = 0

    private var holdsWrites = false
    private var heldWrites: [CheckedContinuation<Void, Never>] = []

    func setMode(_ mode: Mode) { self.mode = mode }

    /// Creates and updates wait, as on a slow connection, until released.
    func holdWrites() { holdsWrites = true }

    func waitForHeldWrite() async {
        while heldWrites.isEmpty { await Task.yield() }
    }

    func releaseWrites() {
        holdsWrites = false
        heldWrites.forEach { $0.resume() }
        heldWrites = []
    }

    private func passWrite() async {
        if holdsWrites { await withCheckedContinuation { heldWrites.append($0) } }
    }

    private func check(isWrite: Bool = true) throws {
        if mode == .offline { throw APIError.networkError(URLError(.notConnectedToInternet)) }
        if mode == .refusing, isWrite { throw APIError.serverError(400, "Refused") }
    }

    func listTaskLists() async throws -> [TaskList] {
        try check(isWrite: false)
        return try await google.listTaskLists()
    }
    func createTaskList(title: String) async throws -> TaskList {
        try check()
        return try await google.createTaskList(title: title)
    }
    func renameTaskList(listId: String, title: String) async throws -> TaskList {
        try check()
        return try await google.renameTaskList(listId: listId, title: title)
    }
    func deleteTaskList(listId: String) async throws {
        try check()
        try await google.deleteTaskList(listId: listId)
    }
    func listTasks(listId: String, showCompleted: Bool, showHidden: Bool) async throws -> [TaskItem] {
        try check(isWrite: false)
        return try await google.listTasks(listId: listId, showCompleted: showCompleted, showHidden: showHidden)
    }
    func createTask(listId: String, title: String, notes: String?, due: String?, parentId: String?) async throws -> TaskItem {
        try check()
        await passWrite()
        return try await google.createTask(listId: listId, title: title, notes: notes, due: due, parentId: parentId)
    }
    func updateTask(listId: String, taskId: String, task: TaskItem) async throws -> TaskItem {
        try await updateTask(listId: listId, taskId: taskId, task: task, changesDeadline: false)
    }

    func updateTask(listId: String, taskId: String, task: TaskItem, changesDeadline: Bool) async throws -> TaskItem {
        try check()
        updateCount += 1
        await passWrite()
        return try await google.updateTask(listId: listId, taskId: taskId, task: task, changesDeadline: changesDeadline)
    }
    func deleteTask(listId: String, taskId: String) async throws {
        try check()
        try await google.deleteTask(listId: listId, taskId: taskId)
    }
    func moveTask(
        listId: String, taskId: String, parentId: String?, previousTaskId: String?, destinationListId: String?
    ) async throws -> TaskItem {
        try check()
        return try await google.moveTask(
            listId: listId, taskId: taskId, parentId: parentId,
            previousTaskId: previousTaskId, destinationListId: destinationListId
        )
    }
}

@MainActor
final class TaskEditorTests: XCTestCase {
    private let listID = "seeded-list"
    private var api: SwitchableGoogle!
    private var state: AppState!
    private var queueFile: InMemoryPendingEditStore!

    override func setUp() async throws {
        api = SwitchableGoogle()
        queueFile = InMemoryPendingEditStore()
        let suite = "TaskEditorTests"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        userDefaults.removePersistentDomain(forName: suite)
        state = AppState(
            authService: GoogleAuthService(keychain: TestingWindowKeychainService(), legacyKeychain: nil),
            api: api,
            userDefaults: userDefaults,
            dueDateNotificationService: NoOpDueDateNotificationService(),
            widgetSnapshotPublisher: TaskWidgetSnapshotPublisher(store: TaskWidgetSnapshotStore(directoryURL: nil)),
            pendingEditStore: queueFile,
            accountSessions: [GoogleAccountSession(accountID: nil, email: "you@example.com", api: api)]
        )
        state.isSignedIn = true
        await state.loadTaskLists()
        await state.selectList(listID)
    }

    private func task(_ id: String, in list: String? = nil) throws -> TaskItem {
        try XCTUnwrap(state.currentTask(id, inList: list ?? listID))
    }

    func testSavesTitleNotesAndDueDate() async throws {
        let editor = TaskEditor(task: try task("active-standalone"), listID: listID)
        let today = Calendar.current.startOfDay(for: Date())
        editor.title = "  Renamed "
        editor.notes = "Bring the forms"
        editor.dueDate = today
        editor.save(in: state)
        XCTAssertEqual(try task("active-standalone").title, "Renamed", "shown at once")

        await state.waitForPendingEditSync()
        let task = try task("active-standalone")
        XCTAssertEqual(task.title, "Renamed")
        XCTAssertEqual(task.notes, "Bring the forms")
        XCTAssertEqual(task.dueDate, today)
    }

    func testSetsAndClearsTheDeadline() async throws {
        await state.selectList("seeded-due-dates")
        let day = Calendar.current.startOfDay(for: Date())
        let editor = TaskEditor(task: try task("due-none", in: "seeded-due-dates"), listID: "seeded-due-dates")
        XCTAssertNil(editor.deadline)
        editor.deadline = day
        editor.save(in: state)
        await state.waitForPendingEditSync()
        XCTAssertEqual(try task("due-none", in: "seeded-due-dates").deadlineDate, day)
        XCTAssertNil(try task("due-none", in: "seeded-due-dates").dueDate)

        editor.deadline = nil
        editor.save(in: state)
        await state.waitForPendingEditSync()
        XCTAssertNil(try task("due-none", in: "seeded-due-dates").deadline)
    }

    func testARefreshBringsADeadlineUnlessItIsBeingEdited() async throws {
        await state.selectList("seeded-due-dates")
        var changed = try task("due-none", in: "seeded-due-dates")
        let editor = TaskEditor(task: changed, listID: "seeded-due-dates")
        let today = Calendar.current.startOfDay(for: Date())
        changed.deadlineDate = today
        editor.follow(changed)
        XCTAssertEqual(editor.deadline, today)
        XCTAssertNil(editor.changed(changed))

        editor.deadline = nil
        changed.deadlineDate = Calendar.current.date(byAdding: .day, value: 3, to: today)
        editor.follow(changed)
        XCTAssertNil(editor.deadline, "what the user picked stays")
    }

    /// Google refuses a deadline on a repeating task: it waits in Review.
    func testARefusedDeadlineIsReviewed() async throws {
        await state.selectList("seeded-due-dates")
        let editor = TaskEditor(task: try task("deadline-refused", in: "seeded-due-dates"), listID: "seeded-due-dates")
        editor.deadline = Calendar.current.startOfDay(for: Date())
        editor.save(in: state)
        await state.waitForPendingEditSync()
        XCTAssertEqual(state.pendingEditConflicts.count, 1)
    }

    func testAnEditKeepsTheDeadline() async throws {
        await state.selectList("seeded-due-dates")
        let deadline = try XCTUnwrap(try task("deadline-only", in: "seeded-due-dates").deadline)
        let editor = TaskEditor(task: try task("deadline-only", in: "seeded-due-dates"), listID: "seeded-due-dates")
        editor.title = "Renamed"
        editor.save(in: state)
        await state.waitForPendingEditSync()
        let task = try task("deadline-only", in: "seeded-due-dates")
        XCTAssertEqual(task.title, "Renamed")
        XCTAssertEqual(task.deadline, deadline)
    }

    func testClearsNotesAndDueDate() async throws {
        await state.selectList("seeded-due-dates")
        let editor = TaskEditor(task: try task("due-today", in: "seeded-due-dates"), listID: "seeded-due-dates")
        editor.notes = ""
        editor.dueDate = nil
        editor.save(in: state)
        await state.waitForPendingEditSync()
        let task = try task("due-today", in: "seeded-due-dates")
        XCTAssertNil(task.notes)
        XCTAssertNil(task.due)
    }

    func testNothingIsSentWithoutAChange() async throws {
        let editor = TaskEditor(task: try task("active-parent"), listID: listID)
        editor.title = "   "
        editor.save(in: state)
        editor.title = "Changed once"
        editor.save(in: state)
        editor.save(in: state)
        await state.waitForPendingEditSync()
        let updates = await api.updateCount
        XCTAssertEqual(updates, 1)
    }

    /// A task ticked while its title is being edited stays ticked.
    func testKeepsWhatChangedMeanwhile() async throws {
        let editor = TaskEditor(task: try task("active-standalone"), listID: listID)
        editor.title = "Renamed"
        await state.toggleTask(try task("active-standalone"))
        editor.save(in: state)
        await state.waitForPendingEditSync()
        let task = try task("active-standalone")
        XCTAssertEqual(task.title, "Renamed")
        XCTAssertTrue(task.isCompleted)
    }

    func testARefreshOnlyReplacesUntouchedFields() throws {
        let task = try task("active-standalone")
        let editor = TaskEditor(task: task, listID: listID)
        editor.title = "Mine"
        var refreshed = task
        refreshed.title = "Theirs"
        refreshed.notes = "New notes"
        editor.follow(refreshed)
        XCTAssertEqual(editor.title, "Mine")
        XCTAssertEqual(editor.notes, "New notes")
    }

    /// Leaving a task by opening another list saves it to its own list.
    func testSavesToItsOwnListAfterAnotherOneOpened() async throws {
        let editor = TaskEditor(task: try task("active-standalone"), listID: listID)
        editor.title = "Renamed"
        await state.selectList("seeded-due-dates")
        editor.save(in: state)
        await state.waitForPendingEditSync()
        await state.selectList(listID)
        await state.refreshTasks()
        XCTAssertNil(state.errorMessage)
        XCTAssertEqual(try task("active-standalone").title, "Renamed")
        XCTAssertFalse(state.tasks(in: "seeded-due-dates").contains { $0.title == "Renamed" })
    }

    /// The screen may be gone by the time Google refuses.
    func testARefusedSaveWaitsInReview() async throws {
        let editor = TaskEditor(task: try task("active-standalone"), listID: listID)
        editor.title = "Renamed"
        await api.setMode(.refusing)
        editor.save(in: state)
        await state.waitForPendingEditSync()
        let conflict = try XCTUnwrap(state.pendingEditConflicts.first)
        XCTAssertEqual(conflict.title, "Renamed")

        await api.setMode(.online)
        await state.resolveConflict(conflict.id, keepingMine: true)
        XCTAssertEqual(try task("active-standalone").title, "Renamed")
        XCTAssertEqual(state.unsyncedChangeCount, 0)
    }

    func testATaskDeletedElsewhereWhileOpenWaitsInReview() async throws {
        let editor = TaskEditor(task: try task("active-standalone"), listID: listID)
        editor.notes = "Typed"
        try await api.deleteTask(listId: listID, taskId: "active-standalone")
        await state.refreshTasks()
        editor.save(in: state)
        await state.waitForPendingEditSync()
        XCTAssertEqual(state.pendingEditConflicts.first?.reason, .deletedElsewhere)
    }

    /// The app can be closed before Google answers.
    func testAnEditIsOnDiskAsSoonAsItIsSaved() throws {
        let editor = TaskEditor(task: try task("active-standalone"), listID: listID)
        editor.title = "Renamed"
        editor.save(in: state)
        editor.addSubtask(" Pack ", in: state)
        XCTAssertEqual(queueFile.load(accountID: nil)?.queue.edits.count, 2)
        XCTAssertEqual(state.requiresSignOutConfirmation, true)
    }

    func testAnEditMadeWhileTheFirstIsBeingSentIsSentToo() async throws {
        let editor = TaskEditor(task: try task("active-standalone"), listID: listID)
        editor.title = "First"
        await api.holdWrites()
        editor.save(in: state)
        await api.waitForHeldWrite()
        editor.title = "Second"
        editor.save(in: state)
        await api.releaseWrites()
        await state.waitForPendingEditSync()
        XCTAssertEqual(try task("active-standalone").title, "Second")
        XCTAssertEqual(state.unsyncedChangeCount, 0)
    }

    func testAnEditMadeWhileTheTaskIsBeingCreatedIsSentToo() async throws {
        await api.setMode(.offline)
        let added = await state.addTask(title: "New")
        let id = try XCTUnwrap(added?.id)
        await api.setMode(.online)
        await api.holdWrites()
        let sync = Task { [state] in await state?.syncPendingEdits() }
        await api.waitForHeldWrite()
        let editor = TaskEditor(task: try task(id), listID: listID)
        editor.notes = "Typed meanwhile"
        editor.save(in: state)
        await api.releaseWrites()
        await sync.value
        await state.waitForPendingEditSync()
        XCTAssertEqual(try task(id).notes, "Typed meanwhile")
        XCTAssertEqual(state.unsyncedChangeCount, 0)
    }

    func testATaskDeletedWhileBeingCreatedStaysDeleted() async throws {
        await api.setMode(.offline)
        let added = await state.addTask(title: "Unwanted")
        await api.setMode(.online)
        await api.holdWrites()
        let sync = Task { [state] in await state?.syncPendingEdits() }
        await api.waitForHeldWrite()
        await state.deleteTask(try XCTUnwrap(added))
        await api.releaseWrites()
        await sync.value
        await state.waitForPendingEditSync()
        let onGoogle = try await api.listTasks(listId: listID, showCompleted: true, showHidden: true)
        XCTAssertFalse(onGoogle.contains { $0.title == "Unwanted" })
        XCTAssertEqual(state.unsyncedChangeCount, 0)
    }

    /// The open task's list and the task itself both get their real IDs.
    func testSavesInAListCreatedOffline() async throws {
        await api.setMode(.offline)
        let createdList = await state.createTaskList(title: "Trip")
        let list = try XCTUnwrap(createdList)
        let added = await state.addTask(title: "Pack", toList: list.id)
        let editor = TaskEditor(task: try XCTUnwrap(added), listID: list.id)
        editor.notes = "Typed offline"
        await api.setMode(.online)
        await state.syncPendingEdits()
        editor.save(in: state)
        await state.waitForPendingEditSync()
        let realID = try XCTUnwrap(state.syncedListIDs[list.id])
        let onGoogle = try await api.listTasks(listId: realID, showCompleted: true, showHidden: true)
        XCTAssertEqual(onGoogle.map(\.notes), ["Typed offline"])
        XCTAssertEqual(state.unsyncedChangeCount, 0)
    }

    func testAViewFollowsAListCreatedOffline() async throws {
        await api.setMode(.offline)
        let created = await state.createTaskList(title: "Trip")
        let list = try XCTUnwrap(created)
        var draft = SavedViewDraft(view: nil, taskLists: state.taskLists)
        draft.setAccount(nil, included: false)
        draft.setList(list.id, included: true)
        let view = draft.makeView(id: UUID())
        state.saveView(view)
        await api.setMode(.online)
        await state.syncPendingEdits()

        let realID = try XCTUnwrap(state.syncedListIDs[list.id])
        XCTAssertEqual(state.savedViews.first?.members.first?.listIDs, [realID])
        // Saved again by an editor opened before the sync.
        state.saveView(view)
        XCTAssertEqual(state.savedViews.first?.defaultListID, realID)
    }

    /// Its list was created offline and just got its real ID.
    func testTickingInAViewWhileTheTaskIsBeingCreated() async throws {
        await api.setMode(.offline)
        let created = await state.createTaskList(title: "Trip")
        let list = try XCTUnwrap(created)
        let added = await state.addTask(title: "Pack", toList: list.id)
        let taskID = try XCTUnwrap(added?.id)
        var draft = SavedViewDraft(view: nil, taskLists: state.taskLists)
        draft.name = "All"
        let view = draft.makeView(id: UUID())
        state.saveView(view)
        await state.selectView(view.id)

        await api.setMode(.online)
        await api.holdWrites()
        let sync = Task { [state] in await state?.syncPendingEdits() }
        await api.waitForHeldWrite()
        await state.toggleTask(try XCTUnwrap(state.tasks.first { $0.id == taskID }))
        await api.releaseWrites()
        await sync.value
        await state.waitForPendingEditSync()

        XCTAssertEqual(state.openTask(taskID)?.task.isCompleted, true)
        XCTAssertEqual(state.unsyncedChangeCount, 0)
        XCTAssertTrue(state.pendingEditConflicts.isEmpty)
    }

    func testSavesATaskThatMovedToAnotherList() async throws {
        let editor = TaskEditor(task: try task("active-standalone"), listID: listID)
        editor.notes = "Typed"
        await state.moveTask(try task("active-standalone"), toList: "seeded-due-dates")
        editor.save(in: state)
        await state.waitForPendingEditSync()
        let onGoogle = try await api.listTasks(listId: "seeded-due-dates", showCompleted: true, showHidden: true)
        XCTAssertEqual(onGoogle.first { $0.id == "active-standalone" }?.notes, "Typed")
        XCTAssertEqual(state.unsyncedChangeCount, 0)
    }

    func testAddsASubtask() async throws {
        let editor = TaskEditor(task: try task("active-standalone"), listID: listID)
        editor.addSubtask("  ", in: state)
        editor.addSubtask(" Pack ", in: state)
        await state.waitForPendingEditSync()
        XCTAssertEqual(state.subtasks(of: "active-standalone").map(\.title), ["Pack"])
        XCTAssertEqual(state.unsyncedChangeCount, 0)
    }

    /// Waits for `condition`, for 5 seconds at most.
    private func wait(_ what: String, until condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("still waiting: \(what)")
    }

    func testTheCircleOfAnOpenTaskSavesWhatIsTypedFirst() async throws {
        let id = "active-standalone"
        let draft = TaskDraft(task: try task(id), listID: listID)
        draft.editor.title = "Typed"
        draft.editor.notes = "Notes"
        draft.newSubtask = "Half a sub"
        draft.toggleDone(try task(id), listID: listID, in: state, pane: state.primaryPane)
        try await wait("the tick") { state.currentTask(id, inList: listID)?.isCompleted == true }
        XCTAssertEqual(try task(id).title, "Typed")
        XCTAssertEqual(draft.newSubtask, "Half a sub", "still being typed")
        await state.waitForPendingEditSync()

        let saved = try await api.listTasks(listId: listID, showCompleted: true, showHidden: true)
        let onGoogle = try XCTUnwrap(saved.first { $0.id == id })
        XCTAssertTrue(onGoogle.isCompleted)
        XCTAssertEqual(onGoogle.title, "Typed")
        XCTAssertEqual(onGoogle.notes, "Notes")
        XCTAssertEqual(state.unsyncedChangeCount, 0)
    }

    func testASecondTapInAnOpenTaskOpensTheSubtasksItTicked() async throws {
        let draft = TaskDraft(task: try task("active-parent"), listID: listID)
        let before = state.subtasks(of: "active-parent", inList: listID)
        XCTAssertEqual(Set(before.map(\.isCompleted)), [true, false], "one of each")
        draft.toggleDone(try task("active-parent"), listID: listID, in: state, pane: state.primaryPane)
        try await wait("the ticks") {
            state.currentTask("active-parent", inList: listID)?.isCompleted == true
                && state.subtasks(of: "active-parent", inList: listID).allSatisfy(\.isCompleted)
        }

        draft.toggleDone(try task("active-parent"), listID: listID, in: state, pane: state.primaryPane)
        try await wait("open again") {
            state.currentTask("active-parent", inList: listID)?.isCompleted == false
                && state.subtasks(of: "active-parent", inList: listID).map(\.isCompleted) == before.map(\.isCompleted)
        }
        try await Task.sleep(for: .milliseconds(200))
        await state.waitForPendingEditSync()
        let onGoogle = try await api.listTasks(listId: listID, showCompleted: true, showHidden: true)
        for task in before {
            XCTAssertEqual(onGoogle.first { $0.id == task.id }?.isCompleted, task.isCompleted, task.id)
        }
        XCTAssertEqual(onGoogle.first { $0.id == "active-parent" }?.isCompleted, false)
    }

    func testTheCircleOfAnOpenTaskWorksOffline() async throws {
        await api.setMode(.offline)
        await state.refreshEverything()
        let id = "active-standalone"
        let draft = TaskDraft(task: try task(id), listID: listID)
        draft.editor.title = "Typed offline"
        draft.toggleDone(try task(id), listID: listID, in: state, pane: state.primaryPane)
        try await wait("the tick") { state.currentTask(id, inList: listID)?.isCompleted == true }

        await api.setMode(.online)
        await state.refreshEverything()
        await state.waitForPendingEditSync()
        let saved = try await api.listTasks(listId: listID, showCompleted: true, showHidden: true)
        let onGoogle = try XCTUnwrap(saved.first { $0.id == id })
        XCTAssertTrue(onGoogle.isCompleted)
        XCTAssertEqual(onGoogle.title, "Typed offline")
    }

    func testTheCircleKeepsWhatIsTypedInTheDemo() async throws {
        let demo = AppStateFactory.testing(LaunchOptions(isTesting: true, isDemo: true))
        await demo.loadTaskLists()
        let listID = try XCTUnwrap(demo.taskLists.first).id
        await demo.selectList(listID)
        let task = try XCTUnwrap(demo.tasks.first { !$0.isCompleted })
        let draft = TaskDraft(task: task, listID: listID)
        draft.editor.title = "Typed"
        draft.toggleDone(task, listID: listID, in: demo, pane: demo.primaryPane)
        try await wait("the tick") { demo.currentTask(task.id, inList: listID)?.isCompleted == true }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(demo.currentTask(task.id, inList: listID)?.title, "Typed")
        XCTAssertEqual(demo.currentTask(task.id, inList: listID)?.isCompleted, true)
    }

    func testASpaceAfterTheTitleIsNoChange() throws {
        let task = try task("active-standalone")
        let editor = TaskEditor(task: task, listID: listID)
        editor.title = task.title + " "
        editor.follow(task)
        XCTAssertEqual(editor.title, task.title + " ")
        var renamed = task
        renamed.title = "Theirs"
        editor.follow(renamed)
        XCTAssertEqual(editor.title, "Theirs")
    }

    func testOfflineEditsReachGoogleOnTheNextRefresh() async throws {
        await api.setMode(.offline)
        let due = DateFormatting.formatGoogleTaskDueDate(Date())
        let added = await state.addTask(title: "Offline", notes: "Notes", due: due)
        let temporaryID = try XCTUnwrap(added?.id)
        let editor = TaskEditor(task: try task(temporaryID), listID: listID)
        editor.title = "Offline, renamed"
        editor.save(in: state)
        XCTAssertTrue(state.isPending(taskID: temporaryID))
        XCTAssertEqual(state.firstID(ofTask: temporaryID), temporaryID)

        await api.setMode(.online)
        await state.refreshEverything()
        await state.waitForPendingEditSync()
        XCTAssertEqual(state.pendingEditCount, 0)
        let onGoogle = try await api.listTasks(listId: listID, showCompleted: true, showHidden: true)
        let created = try XCTUnwrap(onGoogle.first { $0.title == "Offline, renamed" })
        XCTAssertEqual(created.notes, "Notes")
        XCTAssertEqual(created.due, due)

        // An editor still open on the temporary ID follows the real task.
        XCTAssertEqual(state.currentTask(temporaryID, inList: listID)?.id, created.id)
        editor.notes = "Edited later"
        editor.save(in: state)
        await state.waitForPendingEditSync()
        XCTAssertEqual(try task(created.id).notes, "Edited later")
        XCTAssertEqual(state.firstID(ofTask: created.id), temporaryID)
    }

    func testAddsATaskWithNotesAndDueDateToAnotherList() async throws {
        let due = DateFormatting.formatGoogleTaskDueDate(Date())
        await state.addTask(title: "New", notes: "Notes", due: due, toList: "seeded-empty")
        await state.selectList("seeded-empty")
        let task = try XCTUnwrap(state.tasks.first)
        XCTAssertEqual([task.title, task.notes, task.due], ["New", "Notes", due])
    }
}

@MainActor
final class TaskDropTests: XCTestCase {
    /// A, A1, A2, (A3 done), B, C, C1
    private let rows: [TaskListTaskEntry] = [
        entry("A"), entry("A1", under: "A"), entry("A2", under: "A"), entry("A3", under: "A", done: true),
        entry("B"), entry("C"), entry("C1", under: "C"),
    ]

    private static func entry(_ id: String, under parent: String? = nil, done: Bool = false) -> TaskListTaskEntry {
        TaskListTaskEntry(
            task: TaskItem(
                id: id, title: id, notes: nil, status: done ? .completed : .needsAction, due: nil,
                selfLink: nil, parent: parent, position: nil, updated: nil
            ),
            indentLevel: parent == nil ? 0 : 1,
            section: .active
        )
    }

    private func drop(_ source: Int, _ offset: Int, reversed: Bool = false) -> TaskMoveDestination? {
        taskDropDestination(in: rows, from: source, to: offset, reversed: reversed)
    }

    func testAParentLandsBetweenParents() {
        XCTAssertEqual(drop(5, 0), TaskMoveDestination(parentID: nil, previousTaskID: nil))
        XCTAssertEqual(drop(5, 4), TaskMoveDestination(parentID: nil, previousTaskID: "A"))
        // Between A's subtasks means after A.
        XCTAssertEqual(drop(5, 2), TaskMoveDestination(parentID: nil, previousTaskID: "A"))
        XCTAssertEqual(drop(0, 7), TaskMoveDestination(parentID: nil, previousTaskID: "C"))
    }

    func testAParentInAReversedList() {
        // Shown bottom to top, the row below is the one before it at Google.
        XCTAssertEqual(drop(5, 0, reversed: true), TaskMoveDestination(parentID: nil, previousTaskID: "A"))
        XCTAssertEqual(drop(0, 7, reversed: true), TaskMoveDestination(parentID: nil, previousTaskID: nil))
    }

    func testASubtaskStaysUnderAParent() {
        XCTAssertEqual(drop(2, 1), TaskMoveDestination(parentID: "A", previousTaskID: nil))
        XCTAssertEqual(drop(1, 3), TaskMoveDestination(parentID: "A", previousTaskID: "A2"))
        // Past the completed one, which has no place among the open ones.
        XCTAssertEqual(drop(1, 4), TaskMoveDestination(parentID: "A", previousTaskID: "A2"))
        XCTAssertEqual(drop(1, 5), TaskMoveDestination(parentID: "B", previousTaskID: nil))
        XCTAssertEqual(drop(1, 7), TaskMoveDestination(parentID: "C", previousTaskID: "C1"))
    }

    /// In a view, A and B are of one list, C of another.
    func testInAViewATaskStaysInItsList() {
        let listIDs = ["A": "x", "A1": "x", "A2": "x", "A3": "x", "B": "x", "C": "y", "C1": "y"]
        func drop(_ source: Int, _ offset: Int) -> TaskMoveDestination? {
            taskDropDestination(in: rows, from: source, to: offset, reversed: false, listIDs: listIDs)
        }
        XCTAssertEqual(drop(4, 0), TaskMoveDestination(parentID: nil, previousTaskID: nil))
        XCTAssertEqual(drop(0, 5), TaskMoveDestination(parentID: nil, previousTaskID: "B"))
        XCTAssertNil(drop(0, 7), "below another list's task")
        XCTAssertNil(drop(5, 0), "above another list's task")
        XCTAssertEqual(drop(1, 5), TaskMoveDestination(parentID: "B", previousTaskID: nil))
        XCTAssertNil(drop(1, 6), "under another list's task")
    }

    func testASubtaskShownWithoutItsCompletedParent() {
        // S's parent is completed, so All shows S at the left edge. C is in another list.
        let orphan = TaskListTaskEntry(task: Self.entry("S", under: "done").task, indentLevel: 0, section: .active)
        let rows = [Self.entry("A"), Self.entry("B"), Self.entry("B1", under: "B"), orphan, Self.entry("C")]
        let lists = ["A": "1", "S": "1", "B": "1", "B1": "1", "C": "2"]
        func drop(_ source: Int, _ offset: Int, in rows: [TaskListTaskEntry]) -> TaskMoveDestination? {
            taskDropDestination(in: rows, from: source, to: offset, reversed: false, listIDs: lists)
        }
        XCTAssertEqual(drop(0, 4, in: rows), TaskMoveDestination(parentID: nil, previousTaskID: "B"), "below S")
        XCTAssertNil(drop(2, 4, in: rows), "a subtask can't go under another one")
        let first = [orphan, rows[0], rows[4]]
        XCTAssertEqual(drop(1, 0, in: first), TaskMoveDestination(parentID: nil, previousTaskID: nil))
        XCTAssertNil(drop(1, 3, in: first), "another list")
    }

    func testDropsThatMakeNoSense() {
        XCTAssertNil(drop(1, 0), "a subtask above every parent")
        XCTAssertNil(drop(3, 1), "a completed subtask")
        XCTAssertNil(drop(9, 0))
    }
}

@MainActor
final class EditingHelperTests: XCTestCase {
    func testDueDateChoices() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let evening = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23)))
        let dates = DueDateChoice.allCases.map {
            calendar.dateComponents([.year, .month, .day, .hour], from: $0.date(from: evening, calendar: calendar))
        }
        XCTAssertEqual(dates, [
            DateComponents(year: 2026, month: 12, day: 31, hour: 0),
            DateComponents(year: 2027, month: 1, day: 1, hour: 0),
            DateComponents(year: 2027, month: 1, day: 7, hour: 0),
        ])
    }

    func testHidingCompletedTasksAlsoHidesCompletedSubtasks() async {
        let state = AppStateFactory.testing(LaunchOptions(isTesting: true))
        await state.refreshEverything()
        await state.selectList("seeded-list")
        let all = TaskRows(state: state)
        XCTAssertTrue(all.active.contains { $0.task.isCompleted })
        XCTAssertFalse(all.completed.isEmpty)

        let open = TaskRows(state: state, showsCompleted: false)
        XCTAssertFalse((open.active + open.completed).contains { $0.task.isCompleted })
        XCTAssertFalse(open.active.isEmpty)
    }
}
