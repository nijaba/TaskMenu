import XCTest
@testable import TaskMenu

/// Add Subtask in a task's touch-and-hold menu: the field under the task.
@MainActor
final class IOSSubtaskComposerTests: XCTestCase {
    private var state: AppState!

    private func start(_ arguments: String...) async {
        state = AppStateFactory.testing(LaunchOptions(arguments: ["TaskMenu", "--testing-window"] + arguments))
        await state.refreshEverything()
    }

    private func entry(_ id: String) throws -> TaskListTaskEntry {
        let rows = TaskRows(state: state)
        return try XCTUnwrap((rows.active + rows.completed).first { $0.task.id == id })
    }

    private func subtaskTitles(of id: String) -> [String] {
        TaskRows(state: state).active.filter { $0.task.parent == id }.map(\.task.title)
    }

    func testOnlyOpenTopLevelTasksTakeSubtasks() async throws {
        await start()
        await state.show(.list("seeded-list"))
        XCTAssertNotNil(SubtaskComposer(under: try entry("active-parent"), in: state))
        XCTAssertNil(SubtaskComposer(under: try entry("active-child"), in: state), "Google has one level of subtasks")
        XCTAssertNil(SubtaskComposer(under: try entry("completed-child"), in: state))
        let done = try XCTUnwrap(TaskRows(state: state).completed.first)
        XCTAssertNil(SubtaskComposer(under: done, in: state))
    }

    func testAddsOneAfterTheOtherOnTop() async throws {
        await start()
        await state.show(.list("seeded-list"))
        let before = subtaskTitles(of: "active-parent")
        let composer = try XCTUnwrap(SubtaskComposer(under: try entry("active-parent"), in: state))
        composer.title = "  First "
        XCTAssertTrue(composer.add(in: state))
        XCTAssertEqual(composer.title, "", "ready for the next one")
        composer.title = "Second"
        XCTAssertTrue(composer.add(in: state))
        XCTAssertEqual(subtaskTitles(of: "active-parent"), ["Second", "First"] + before)
        await state.waitForPendingEditSync()
        await state.refreshShownList(in: state.primaryPane)
        XCTAssertEqual(subtaskTitles(of: "active-parent"), ["Second", "First"] + before, "Google has them too")
        XCTAssertNil(state.errorMessage)
    }

    func testAnEmptyFieldAddsNothing() async throws {
        await start()
        await state.show(.list("seeded-list"))
        let before = subtaskTitles(of: "active-parent")
        let composer = try XCTUnwrap(SubtaskComposer(under: try entry("active-parent"), in: state))
        composer.title = " \n"
        XCTAssertFalse(composer.add(in: state))
        XCTAssertEqual(subtaskTitles(of: "active-parent"), before)
    }

    /// What is left in the field is added as it closes, by then maybe with
    /// another list on screen.
    func testGoesToItsOwnListAfterAnotherOneOpened() async throws {
        await start()
        await state.show(.list("seeded-list"))
        let composer = try XCTUnwrap(SubtaskComposer(under: try entry("active-parent"), in: state))
        composer.title = "Left in the field"
        await state.show(.list("seeded-due-dates"))
        XCTAssertTrue(composer.add(in: state))
        await state.waitForPendingEditSync()
        await state.show(.list("seeded-list"))
        XCTAssertEqual(subtaskTitles(of: "active-parent").first, "Left in the field")
    }

    func testAddsNothingUnderADeletedTask() async throws {
        await start()
        await state.show(.list("seeded-list"))
        let parent = try entry("active-parent")
        let composer = try XCTUnwrap(SubtaskComposer(under: parent, in: state))
        composer.title = "Too late"
        await state.deleteTask(parent.task)
        XCTAssertFalse(composer.add(in: state))
        await state.waitForPendingEditSync()
        await state.refreshShownList(in: state.primaryPane)
        XCTAssertFalse(state.tasks.contains { $0.title == "Too late" })
        XCTAssertNil(state.errorMessage)
    }

    func testAddsInASavedView() async throws {
        await start("--view")
        await state.show(.view(TestingWindowAccountProvider.seededView.id))
        let composer = try XCTUnwrap(SubtaskComposer(under: try entry("due-today"), in: state))
        composer.title = "Pick a slot"
        XCTAssertTrue(composer.add(in: state))
        XCTAssertEqual(subtaskTitles(of: "due-today"), ["Pick a slot"])
        await state.waitForPendingEditSync()
        await state.show(.list("seeded-due-dates"))
        XCTAssertEqual(subtaskTitles(of: "due-today"), ["Pick a slot"])
    }

    func testAddsOffline() async throws {
        await start("--offline")
        await state.show(.list("seeded-list"))
        let waiting = state.pendingEditCount
        let composer = try XCTUnwrap(SubtaskComposer(under: try entry("active-parent"), in: state))
        composer.title = "On the train"
        XCTAssertTrue(composer.add(in: state))
        XCTAssertEqual(subtaskTitles(of: "active-parent").first, "On the train")
        XCTAssertEqual(state.pendingEditCount, waiting + 1)
    }

    func testTheFieldIsRightUnderItsTask() async throws {
        await start()
        await state.show(.list("seeded-list"))
        let entries = TaskRows(state: state).active
        let ids = TaskListRow.rows(entries, addingUnder: "active-parent").map(\.id)
        let parent = try XCTUnwrap(ids.firstIndex(of: "active-parent"))
        XCTAssertEqual(ids[parent + 1], "new-subtask")
        XCTAssertEqual(ids.count, entries.count + 1)
        XCTAssertEqual(TaskListRow.rows(entries, addingUnder: nil).map(\.id), entries.map(\.task.id))
    }

    /// Return leaves the keyboard on an empty field, without a moment in
    /// which nothing has it: that would close the field.
    func testReturnKeepsTheKeyboardOnAnEmptyField() throws {
        let view = SubtaskFieldView(text: "")
        var typed = ""
        var added: [String] = []
        var closes = 0
        view.onChange = { typed = $0 }
        view.onReturn = {
            guard !typed.isEmpty else { return false }
            added.append(typed)
            typed = ""
            return true
        }
        view.onClose = { closes += 1 }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 300, height: 100)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        view.frame = CGRect(x: 0, y: 0, width: 300, height: 30)
        window.addSubview(view)
        XCTAssertTrue(view.field.isFirstResponder)

        for title in ["First", "Second", "Third"] {
            let field = view.field
            field.insertText(title)
            XCTAssertFalse(view.textFieldShouldReturn(field))
            XCTAssertTrue(view.field.isFirstResponder)
            XCTAssertEqual(view.field.text, "")
            XCTAssertFalse(view.field.isHidden)
            XCTAssertTrue(field.isHidden)
        }
        XCTAssertEqual(added, ["First", "Second", "Third"])
        XCTAssertEqual(closes, 0)
        _ = view.textFieldShouldReturn(view.field)
        XCTAssertEqual(closes, 1, "Return in the empty field closes it")
        view.field.resignFirstResponder()
        XCTAssertEqual(closes, 2, "and so does losing the keyboard")
    }
}
