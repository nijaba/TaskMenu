import XCTest
@testable import TaskMenu

final class EditorTests: XCTestCase {
    func testLineBreaksInATitleBecomeSpacesOneForOne() {
        XCTAssertEqual(TaskTitleField.singleParagraph("a\nb\r\nc\u{2028}d"), "a b  c d")
        XCTAssertEqual(TaskTitleField.singleParagraph("Café 🎉"), "Café 🎉")
    }

    /// The open task's list need not be the one on screen: in the second of
    /// two lists, or once the first shows another one.
    @MainActor
    func testTheEditorChangesTasksOfAListThatIsNotShown() async throws {
        var options = LaunchOptions(arguments: [])
        options.isTesting = true
        nonisolated(unsafe) let defaults = try XCTUnwrap(UserDefaults(suiteName: "EditorTests"))
        let reminders = ReminderSchedule(defaults: defaults, show: { _ in }, withdraw: { _ in })
        let state = AppStateFactory.make(options, reminders: reminders)
        await state.refreshEverything()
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
}
