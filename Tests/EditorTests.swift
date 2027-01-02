import XCTest
@testable import TaskMenu

final class EditorTests: XCTestCase {
    func testLineBreaksInATitleBecomeSpacesOneForOne() {
        XCTAssertEqual(TaskTitleField.singleParagraph("a\nb\r\nc\u{2028}d"), "a b  c d")
        XCTAssertEqual(TaskTitleField.singleParagraph("Café 🎉"), "Café 🎉")
    }

    func testOnlyMuchLongerNotesAreCut() async {
        let isCut = await MainActor.run { [130, 180, 260].map { NotesEditor.cuts($0, to: 152) } }
        XCTAssertEqual(isCut, [false, false, true])
    }

    /// The open task's list need not be the one on screen: in the second of
    /// two lists, or once the first shows another one.
    @MainActor
    func testTheEditorChangesTasksOfAListThatIsNotShown() async throws {
        let state = try await makeState()
        await state.selectList("seeded-long-subtasks")
        await state.selectList("seeded-list")

        let subtask = try XCTUnwrap(state.tasks(in: "seeded-long-subtasks").first { $0.title == "Long edit subtask 01" })
        await state.toggleTask(subtask, in: state.detachedPane(listID: "seeded-long-subtasks"))
        XCTAssertEqual(state.tasks(in: "seeded-long-subtasks").first { $0.id == subtask.id }?.isCompleted, true)

        let parent = try XCTUnwrap(state.tasks(in: "seeded-long-subtasks").first { $0.parent == nil })
        await state.moveTask(parent, toList: "seeded-empty", from: state.detachedPane(listID: "seeded-long-subtasks"))
        XCTAssertEqual(state.tasks(in: "seeded-empty").count, 13)
        XCTAssertEqual(state.tasks(in: "seeded-long-subtasks").count, 0)

        await state.deleteTask(parent, in: state.detachedPane(listID: "seeded-empty"))
        XCTAssertEqual(state.tasks(in: "seeded-empty").count, 0)
        XCTAssertNil(state.errorMessage)
        XCTAssertEqual(state.primaryPane.selectedListId, "seeded-list")
    }

    /// The circle of the open task, as on the iPhone and the Mac.
    @MainActor
    func testTheCircleSavesThenTicksAndASecondClickUndoesIt() async throws {
        let state = try await makeState()
        let list = "seeded-long-subtasks"
        await state.selectList(list)
        let parent = try XCTUnwrap(state.tasks(in: list).first { $0.parent == nil })
        let family = { @MainActor in state.tasks(in: list).filter { $0.id == parent.id || $0.parent == parent.id } }
        let first = try XCTUnwrap(family().first { $0.parent != nil && !$0.isCompleted })
        let before = Set(family().filter(\.isCompleted).map(\.id) + [first.id])
        await state.toggleTask(first, in: state.detachedPane(listID: list))

        let draft = TaskDraft(task: parent, listID: list)
        draft.editor.title = "Typed before the click"
        draft.toggleDone(parent, listID: list, in: state, pane: state.detachedPane(listID: list))
        try await wait { family().allSatisfy(\.isCompleted) }
        let done = try XCTUnwrap(state.tasks(in: list).first { $0.id == parent.id })
        XCTAssertEqual(done.title, "Typed before the click")

        draft.toggleDone(done, listID: list, in: state, pane: state.detachedPane(listID: list))
        // The subtask that was done before stays done.
        try await wait { Set(family().filter(\.isCompleted).map(\.id)) == before }
    }

    @MainActor
    func testEscapePutsTheTaskBackAsItWasOpened() async throws {
        let state = try await makeState()
        let list = "seeded-list"
        let task = try XCTUnwrap(state.tasks(in: list).first { !$0.isCompleted })
        let editor = TaskEditor(task: task, listID: list)
        var opened = OpenedFields(task)
        XCTAssertFalse(opened.differs(from: editor))
        editor.title += " "
        XCTAssertFalse(opened.differs(from: editor), "nothing that would be saved")

        editor.title = "Typed"
        editor.dueDate = Date()
        // As when the title is left.
        editor.save(in: state)
        editor.notes = "Typed too"
        XCTAssertTrue(opened.differs(from: editor))

        // New notes from another device stay, its copy of the saved title does not.
        var refreshed = editor.original
        refreshed.notes = "From elsewhere"
        opened.follow(from: editor.original, to: refreshed)
        opened.restore(editor, in: state)
        let restored = try XCTUnwrap(state.tasks(in: list).first { $0.id == task.id })
        XCTAssertEqual(restored.title, task.title)
        XCTAssertEqual(restored.dueDate, task.dueDate)
        XCTAssertEqual(restored.notes, "From elsewhere")
        XCTAssertFalse(opened.differs(from: editor))
    }

    @MainActor
    private func makeState() async throws -> AppState {
        var options = LaunchOptions(arguments: [])
        options.isTesting = true
        nonisolated(unsafe) let defaults = try XCTUnwrap(UserDefaults(suiteName: "EditorTests"))
        let reminders = ReminderSchedule(defaults: defaults, show: { _ in }, withdraw: { _ in })
        let state = AppStateFactory.make(options, reminders: reminders)
        await state.refreshEverything()
        return state
    }

    @MainActor
    private func wait(until isTrue: () -> Bool) async throws {
        for _ in 0..<200 where !isTrue() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(isTrue())
    }
}
