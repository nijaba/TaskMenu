import XCTest
@testable import TaskMenu

/// Today, Scheduled, All and Completed on the task side, and the search in
/// every list.
@MainActor
final class IOSFixedViewTests: XCTestCase {
    private var state: AppState!
    private var pane: TaskListPane { state.primaryPane }

    private func start(_ arguments: String..., showing view: FixedView? = nil) async {
        state = AppStateFactory.testing(LaunchOptions(arguments: ["TaskMenu", "--testing-window"] + arguments))
        await state.refreshEverything()
        if let view { await state.show(.view(view.id), in: pane) }
    }

    private var rows: TaskRows { TaskRows(state: state, pane: pane) }

    private func sections(_ view: FixedView) -> [TaskSection] {
        TaskSection.make(rows.active, in: view, listID: { self.state.listID(ofTaskID: $0, in: self.pane) })
    }

    private func rowIDs(_ sections: [TaskSection]) -> [[String]] { sections.map { $0.rows.map(\.id) } }

    // MARK: - What is on screen

    func testAListAndAViewReplaceEachOther() async {
        await start(showing: .today)
        XCTAssertEqual(state.selection(in: pane), .view(FixedView.today.id))
        pane.searchText = "typed"
        await state.show(.list("seeded-due-dates"), in: pane)
        XCTAssertEqual(state.selection(in: pane), .list("seeded-due-dates"))
        XCTAssertEqual(pane.searchText, "")
        state.showSaved(.view(FixedView.all.id), in: pane)
        XCTAssertEqual(state.selection(in: pane), .view(FixedView.all.id))
        XCTAssertFalse(rows.isEmpty, "at once, from the tasks as last loaded")
    }

    /// The next launch opens the view again: both keep it the same way.
    func testAViewIsStoredUnderItsID() async {
        await start(showing: .scheduled)
        XCTAssertEqual(state.selection(in: pane)?.stored, "view:" + FixedView.scheduled.id.uuidString)
    }

    func testTheViewSwitchTakesAName() {
        func view(_ name: String) -> FixedView? {
            LaunchOptions(arguments: ["TaskMenu", "--testing-window", "--view", name]).view
        }
        XCTAssertEqual(view("today"), .today)
        XCTAssertEqual(view("completed"), .completed)
        XCTAssertNil(view("other"))
    }

    // MARK: - Rows

    func testRowsNameTheirListAndSubtasksDoNot() async throws {
        await start("--accounts", "2", showing: .all)
        let entries = rows.active
        XCTAssertEqual(entries.first { $0.task.id == "due-today" }?.listTag, "Due Dates")
        let subtask = try XCTUnwrap(entries.first { $0.indentLevel == 1 })
        XCTAssertNil(subtask.listTag, "it is in its parent's list")
        XCTAssertTrue(rows.completed.isEmpty)
        XCTAssertEqual(state.openTaskCount(of: FixedView.all.view), entries.filter { !$0.task.isCompleted }.count)
    }

    func testTodayIsCutIntoOverdueAndToday() async {
        await start(showing: .today)
        let entries = rows.active
        let sections = sections(.today)
        XCTAssertEqual(sections.map(\.heading), [.overdue, .today])
        XCTAssertEqual(sections.last?.start, sections.first?.rows.count)
        XCTAssertEqual(rowIDs(sections).flatMap { $0 }, entries.map(\.task.id))
        XCTAssertTrue(entries.allSatisfy { $0.indentLevel == 0 }, "a subtask is a row like any other")
        XCTAssertEqual(state.openTaskCount(of: FixedView.today.view), entries.count)
    }

    func testAllHasAHeadingForEachListWithTasks() async {
        await start("--accounts", "2", showing: .all)
        XCTAssertEqual(sections(.all).map(\.heading), [
            .list("seeded-list"), .list("seeded-due-dates"), .list("seeded-long-subtasks"),
            .list("work-projects"), .list("work-team"),
        ])
    }

    func testCompletedHasOnlyCompletedTasksAndNoHeadings() async {
        await start(showing: .completed)
        XCTAssertFalse(rows.active.isEmpty)
        XCTAssertTrue(rows.active.allSatisfy(\.task.isCompleted))
        XCTAssertTrue(rows.active.allSatisfy { $0.listTag != nil && $0.indentLevel == 0 })
        XCTAssertTrue(rows.completed.isEmpty, "they are not a section of their own here")
        XCTAssertEqual(sections(.completed).map(\.heading), [nil])
    }

    func testAnEmptyViewSaysWhy() async {
        await start(showing: .today)
        pane.searchText = "no task has this"
        XCTAssertEqual(EmptyTaskList.reason(in: state, pane: pane), .noSearchResults)
        pane.searchText = ""
        XCTAssertEqual(EmptyTaskList.reason(in: state, pane: pane), .noTasks)
        // One list Google never answered for: no tasks is not certain.
        state.taskLists.append(TaskList(id: "never-loaded", title: "New", selfLink: nil, updated: nil))
        XCTAssertEqual(EmptyTaskList.reason(in: state, pane: pane), .notLoaded)
    }

    // MARK: - Ticking

    func testTickingInTodayGoesToTheTasksOwnList() async throws {
        await start("--accounts", "2", showing: .today)
        let task = try XCTUnwrap(rows.active.first { $0.task.id == "work-projects-0" }?.task)
        let before = try XCTUnwrap(state.openTaskCount(ofListID: "work-projects"))
        let pause = TickPause()
        pause.toggle(task, in: state, pane: pane)
        let held = try XCTUnwrap(pause.rows(for: TickPause.Shown(state: state, pane: pane)))
        XCTAssertEqual(held.active.first { $0.task.id == task.id }?.task.isCompleted, true, "it stays for a moment")
        for _ in 0..<200 where state.openTaskCount(ofListID: "work-projects") == before {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(state.openTaskCount(ofListID: "work-projects"), before - 1)
        XCTAssertFalse(rows.active.contains { $0.task.id == task.id })
    }

    // MARK: - The list for new tasks

    func testNewTasksGoToThePickedListElseTheDefaultOne() async throws {
        await start("--accounts", "2", showing: .all)
        XCTAssertEqual(state.addTargetList(in: pane)?.id, "seeded-list")
        state.setNewTaskList("work-team")
        XCTAssertEqual(state.addTargetList(in: pane)?.id, "work-team")
        await state.show(.view(FixedView.completed.id), in: pane)
        XCTAssertNil(state.addTargetList(in: pane), "Completed takes none")
        // Gone with its account: back to the default list.
        await state.removeAccount(try XCTUnwrap(state.accounts.last?.id))
        XCTAssertEqual(state.newTaskList?.id, "seeded-list")
    }

    func testTheListForNewTasksIsRememberedUntilSigningOut() async {
        await start()
        state.setNewTaskList("seeded-due-dates")
        let defaults = UserDefaults(suiteName: "TaskMenu.TestingWindow")
        XCTAssertEqual(defaults?.string(forKey: Constants.UserDefaults.newTaskListIDKey), "seeded-due-dates")
        state.signOut()
        XCTAssertNil(state.newTaskListID)
        XCTAssertNil(defaults?.string(forKey: Constants.UserDefaults.newTaskListIDKey))
    }

    // MARK: - Dragging in All

    func testATaskMovesAmongItsOwnListsTasks() async throws {
        await start(showing: .all)
        XCTAssertFalse(state.canReorderTasks(in: pane), "the Mac app doesn't offer it")
        XCTAssertTrue(state.canReorderWithinLists(in: pane))
        let task = try XCTUnwrap(rows.active.first { $0.task.id == "delete-target" }?.task)
        await state.moveTask(task, toParent: nil, after: "active-standalone", in: pane)
        func place(_ id: String) -> Int? { rows.active.firstIndex { $0.task.id == id } }
        XCTAssertEqual(place("delete-target"), try XCTUnwrap(place("active-standalone")) + 1)

        // Not after a task of another list.
        let shown = rows.active.map(\.task.id)
        await state.moveTask(task, toParent: nil, after: "due-today", in: pane)
        XCTAssertEqual(rows.active.map(\.task.id), shown)

        await state.show(.view(FixedView.today.id), in: pane)
        XCTAssertFalse(state.canReorderWithinLists(in: pane), "by date")
    }

    // MARK: - Search

    func testTheSearchLooksInEveryList() async throws {
        await start("--accounts", "2", showing: .all)
        XCTAssertTrue(state.findTasks("  ").isEmpty)
        let title = try XCTUnwrap(state.tasks(in: "seeded-due-dates").first).title
        let found = state.findTasks(" " + title.uppercased() + " ")
        XCTAssertEqual(found.first?.list.id, "seeded-due-dates")
        XCTAssertEqual(found.first?.listTag, "Due Dates")
        let all = state.findTasks("a")
        XCTAssertGreaterThan(Set(all.map(\.list.accountID)).count, 1)
        let firstDone = all.firstIndex(where: \.task.isCompleted) ?? all.endIndex
        XCTAssertTrue(all[firstDone...].allSatisfy(\.task.isCompleted), "open ones first")
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
    }

    func testAResultIsTickedInItsListWhereverYouAre() async throws {
        await start()
        await state.show(.list("seeded-list"), in: pane)
        await state.refreshPickerCounts()
        let found = try XCTUnwrap(state.findTasks("Standalone due today").first)
        await state.toggleTask(found.task, listID: found.list.id)
        XCTAssertEqual(state.findTasks("Standalone due today").first?.task.isCompleted, true)
        XCTAssertEqual(state.selection(in: pane), .list("seeded-list"))
    }
}
