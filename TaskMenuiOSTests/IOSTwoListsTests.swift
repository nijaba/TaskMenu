import SwiftUI
import XCTest
@testable import TaskMenu

/// Two lists side by side on iPad: each has its own list, search, sort and
/// open task.
@MainActor
final class IOSTwoListsTests: XCTestCase {
    private func makeState() async -> AppState {
        let state = AppStateFactory.testing(
            LaunchOptions(arguments: ["--testing-window", "--accounts", "2", "--side-by-side"])
        )
        await state.refreshEverything()
        await state.show(.list("seeded-list"))
        await state.show(.list("work-projects"), in: state.secondaryPane)
        return state
    }

    func testEachSideShowsItsOwnList() async {
        let state = await makeState()
        XCTAssertEqual(state.selection, .list("seeded-list"))
        XCTAssertEqual(state.selection(in: state.secondaryPane), .list("work-projects"))
        let left = TaskRows(state: state)
        let right = TaskRows(state: state, pane: state.secondaryPane)
        XCTAssertFalse(right.active.isEmpty)
        XCTAssertTrue(Set(left.active.map(\.task.id)).isDisjoint(with: right.active.map(\.task.id)))
    }

    func testSearchAndSortStayOnTheirSide() async {
        let state = await makeState()
        let before = TaskRows(state: state).active.map(\.task.id)
        state.secondaryPane.searchText = "nothing has this"
        state.setSortOrder(.dueDate, in: state.secondaryPane)
        XCTAssertEqual(TaskRows(state: state).active.map(\.task.id), before)
        XCTAssertEqual(EmptyTaskList.reason(in: state, pane: state.secondaryPane), .noSearchResults)
        XCTAssertEqual(state.primaryPane.sortOrder, .myOrder)
    }

    func testATaskIsFoundOnItsOwnSideOnly() async throws {
        let state = await makeState()
        let id = try XCTUnwrap(state.secondaryPane.tasks.first?.id)
        XCTAssertEqual(state.openTask(id, in: state.secondaryPane)?.listID, "work-projects")
        XCTAssertNil(state.openTask(id))
    }

    func testATickOnTheRightChangesTheTaskThere() async throws {
        let state = await makeState()
        let pane = state.secondaryPane
        let task = try XCTUnwrap(pane.tasks.first { !$0.isCompleted })
        TickPause(duration: .zero).toggle(task, in: state, pane: pane, showsCompleted: true)
        for _ in 0..<100 where pane.tasks.first(where: { $0.id == task.id })?.isCompleted != true {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(pane.tasks.first { $0.id == task.id }?.isCompleted, true)
    }

    func testBothOpenTasksKeepWhatIsTyped() async throws {
        let state = await makeState()
        let openTask = OpenTask()
        let left = try XCTUnwrap(state.tasks.first)
        let right = try XCTUnwrap(state.secondaryPane.tasks.first)
        let drafts = [
            openTask.draft(left.id, task: left, listID: "seeded-list"),
            openTask.draft(right.id, task: right, listID: "work-projects")
        ]
        openTask.close(allBut: [left.id, right.id], in: state)
        XCTAssertFalse(drafts.contains(where: \.isClosed))
        openTask.close(allBut: [left.id], in: state)
        XCTAssertEqual(drafts.map(\.isClosed), [false, true])
    }

    func testTwoListsNeedRoom() {
        XCTAssertTrue(MainLayout.hasRoomForTwoLists(in: CGSize(width: 744, height: 1133)), "iPad mini, upright")
        XCTAssertFalse(MainLayout.hasRoomForTwoLists(in: CGSize(width: 639, height: 1024)))
    }

    func testTheListTheKeysComeToShowsWhereTheyAreButKeepsASelection() {
        let picks = TaskPicks()
        picks.placeCursor(in: ["a", "b"])
        XCTAssertNil(picks.cursor)
        picks.wantsCursor = true
        picks.placeCursor(in: ["a", "b"])
        XCTAssertEqual(picks.cursor, "a")
        picks.startSelecting(["b"])
        picks.wantsCursor = true
        picks.placeCursor(in: ["a", "b"])
        XCTAssertEqual(picks.ids, ["b"])
        XCTAssertNil(picks.cursor)
    }

    func testTheKeysBetweenTheListsNeedTwoButWorkOverAnOpenTask() {
        let keys = KeyCommands()
        keys.isActive = true
        XCTAssertFalse(keys.isEnabled(.rightList))
        keys.showsTwoLists = true
        keys.showsList = false
        XCTAssertTrue(keys.isEnabled(.rightList))
        XCTAssertFalse(keys.isEnabled(.nextTask))
    }
}
