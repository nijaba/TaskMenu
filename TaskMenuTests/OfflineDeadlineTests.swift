import XCTest
@testable import TaskMenu

/// Deadlines in the offline edit queue: sent only when the edit changed
/// them, kept through id swaps and recreated tasks, described in Review, and
/// refused ones waiting there with their reason.
@MainActor
final class OfflineDeadlineTests: OfflineEditTestCase {
    private let january = TaskDeadline(year: 2027, month: 1, day: 9)
    private let february = TaskDeadline(year: 2027, month: 2, day: 3)

    private func setDeadline(_ deadline: TaskDeadline?, on id: String, title: String? = nil, in state: AppState) async throws {
        var task = try XCTUnwrap(liveTask(id, in: state))
        task.deadline = deadline
        if let title { task.title = title }
        await state.updateTask(task, changesDeadline: true)
    }

    private func rename(_ id: String, to title: String, in state: AppState) async throws {
        var task = try XCTUnwrap(liveTask(id, in: state))
        task.title = title
        await state.updateTask(task)
    }

    private func serverTask(_ id: String) async -> TaskItem? {
        await api.serverTasks(in: "list1").first { $0.id == id }
    }

    /// Google's copy of t1 has a deadline before the app loads.
    private func makeOfflineStateWithDeadline() async -> AppState {
        await api.setDeadlineElsewhere("t1", in: "list1", to: january, updated: ServerTasksAPI.baseUpdated)
        return await makeOfflineState()
    }

    // MARK: Sending

    func testADeadlineSetOfflineIsShownThenSent() async throws {
        let state = await makeOfflineState()
        try await setDeadline(january, on: "t1", in: state)
        XCTAssertEqual(liveTask("t1", in: state)?.deadline, january)

        await goOnline(state)

        let writes = await api.writes
        XCTAssertEqual(writes, ["update t1 Buy milk deadline 2027-1-9"])
        XCTAssertEqual(liveTask("t1", in: state)?.deadline, january)
    }

    func testADeadlineClearedOfflineIsCleared() async throws {
        let state = await makeOfflineStateWithDeadline()
        try await setDeadline(nil, on: "t1", in: state)

        await goOnline(state)

        let writes = await api.writes
        XCTAssertEqual(writes, ["update t1 Buy milk deadline cleared"])
        XCTAssertNil(liveTask("t1", in: state)?.deadline)
    }

    func testAnotherEditLeavesTheDeadlineOut() async throws {
        let state = await makeOfflineStateWithDeadline()
        try await rename("t1", to: "Buy oat milk", in: state)
        await state.toggleTask(try XCTUnwrap(liveTask("t1", in: state)))

        await goOnline(state)

        let writes = await api.writes
        XCTAssertEqual(writes, ["update t1 Buy oat milk completed", "update t1a Whole milk completed"])
        let stored = await serverTask("t1")
        XCTAssertEqual(stored?.deadline, january)
    }

    /// The editor may hold an older copy than the list does.
    func testAnEditFromAStaleCopyDoesNotChangeTheDeadline() async throws {
        let state = await makeOfflineStateWithDeadline()
        var stale = try XCTUnwrap(liveTask("t1", in: state))
        stale.deadline = nil
        stale.title = "Buy oat milk"
        await state.updateTask(stale)
        XCTAssertEqual(liveTask("t1", in: state)?.deadline, january)

        await goOnline(state)

        let writes = await api.writes
        XCTAssertEqual(writes, ["update t1 Buy oat milk"])
    }

    func testARenameAfterADeadlineChangeStillSendsTheDeadline() async throws {
        let state = await makeOfflineState()
        try await setDeadline(january, on: "t1", in: state)
        try await rename("t1", to: "Buy oat milk", in: state)
        XCTAssertEqual(state.pendingEditCount, 1)

        await goOnline(state)

        let writes = await api.writes
        XCTAssertEqual(writes, ["update t1 Buy oat milk deadline 2027-1-9"])
    }

    func testADeadlinePutBackLeavesNothingToSend() async throws {
        let state = await makeOfflineStateWithDeadline()
        try await setDeadline(february, on: "t1", in: state)
        XCTAssertEqual(state.pendingEditCount, 1)
        try await setDeadline(january, on: "t1", in: state)
        XCTAssertEqual(state.pendingEditCount, 0)
    }

    func testATaskCreatedOfflineGetsItsDeadlineAfterTheCreate() async throws {
        let state = await makeOfflineState()
        let added = await state.addTask(title: "Renew passport")
        let id = try XCTUnwrap(added?.id)
        try await setDeadline(january, on: id, in: state)
        XCTAssertEqual(state.pendingEditCount, 1)

        await goOnline(state)

        let writes = await api.writes
        XCTAssertEqual(writes, ["create list1 Renew passport", "update srv-1 Renew passport deadline 2027-1-9"])
        XCTAssertEqual(liveTask("srv-1", in: state)?.deadline, january)
        XCTAssertEqual(state.pendingEditCount, 0)
    }

    func testARequestThatFailsOfflineQueuesTheDeadline() async throws {
        let state = makeState()
        await state.loadTaskLists()
        await api.setOffline(true)
        try await setDeadline(january, on: "t1", in: state)
        XCTAssertEqual(state.pendingEditCount, 1)

        await goOnline(state)

        let writes = await api.writes
        XCTAssertEqual(writes, ["update t1 Buy milk deadline 2027-1-9"])
    }

    func testMovingToAnotherListKeepsTheDeadline() async throws {
        let state = await makeOfflineStateWithDeadline()
        await state.moveTask(try XCTUnwrap(liveTask("t1", in: state)), toList: "list2")

        await goOnline(state)

        let moved = await api.serverTasks(in: "list2").first { $0.id == "t1" }
        XCTAssertEqual(moved?.deadline, january)
    }

    // MARK: Refusals and conflicts

    func testARefusedDeadlineWaitsInReviewWithItsReason() async throws {
        let state = await makeOfflineState()
        try await setDeadline(january, on: "t1", title: "Buy oat milk", in: state)
        await state.toggleTask(try XCTUnwrap(liveTask("t2", in: state)))
        await api.failWrite(
            startingWith: "update t1",
            with: APIError.serverError(400, "Deadlines are not permitted on recurring tasks")
        )

        await goOnline(state)

        // The rest of the queue goes on, and the refused edit is not retried.
        var writes = await api.writes
        XCTAssertEqual(writes, ["update t1 Buy oat milk", "update t2 Call Sam completed"], "the title is saved without the deadline")
        XCTAssertEqual(state.pendingEditCount, 0)
        XCTAssertEqual(state.pendingEditConflicts.count, 1)
        let conflict = try XCTUnwrap(state.pendingEditConflicts.first)
        XCTAssertEqual(conflict.reason, .failed(message: "Repeating tasks can't have a deadline."))
        XCTAssertEqual(conflict.changeDescription, "Deadline changed")
        XCTAssertEqual(editStore.snapshot?.conflicts.count, 1)

        // Try Again sends the deadline too.
        await state.resolveConflict(conflict.id, keepingMine: true)
        writes = await api.writes
        XCTAssertEqual(writes.last, "update t1 Buy oat milk deadline 2027-1-9")
        XCTAssertEqual(state.pendingEditConflicts, [])
    }

    func testADeadlineChangedElsewhereIsAConflict() async throws {
        let state = await makeOfflineState()
        try await setDeadline(january, on: "t1", in: state)
        await api.setDeadlineElsewhere("t1", in: "list1", to: february)

        await goOnline(state)

        let writes = await api.writes
        XCTAssertEqual(writes, [])
        let conflict = try XCTUnwrap(state.pendingEditConflicts.first)
        XCTAssertEqual(conflict.reason, .changedElsewhere)
        XCTAssertEqual(conflict.serverTask?.deadline, february)
    }

    func testKeepingMineForADeletedTaskBringsBackItsDeadline() async throws {
        let state = await makeOfflineStateWithDeadline()
        try await rename("t1", to: "Buy oat milk", in: state)
        await api.deleteElsewhere("t1", in: "list1")
        await goOnline(state)
        let conflict = try XCTUnwrap(state.pendingEditConflicts.first)
        XCTAssertEqual(conflict.reason, .deletedElsewhere)

        await state.resolveConflict(conflict.id, keepingMine: true)

        let writes = await api.writes
        XCTAssertEqual(writes, ["create list1 Buy oat milk", "update srv-1 Buy oat milk deadline 2027-1-9"])
        XCTAssertEqual(state.pendingEditCount, 0)
    }

    // MARK: Queue

    func testReviewSaysADeadlineWasRemoved() {
        var before = Self.task("t1", "Buy milk")
        before.deadline = january
        let after = Self.task("t1", "Buy milk")
        let conflict = PendingEditConflict(
            edit: PendingEdit(kind: .update(listID: "list1", before: before, after: after)),
            serverTask: nil,
            reason: .changedElsewhere
        )
        XCTAssertEqual(conflict.changeDescription, "Deadline removed")
    }

    func testReplacingATemporaryIDKeepsTheDeadline() {
        var before = Self.task("local-1", "Eggs")
        before.deadline = january
        var after = before
        after.deadline = february
        var queue = PendingEditQueue()
        queue.enqueue(.update(listID: "list1", before: before, after: after))

        queue.replaceTaskID("local-1", with: "srv-1")
        queue.rebase(taskID: "srv-1", updated: "2026-12-12T10:00:00.000Z")

        guard case let .update(_, newBefore, newAfter)? = queue.edits.first?.kind else {
            return XCTFail("The update is gone")
        }
        XCTAssertEqual(newAfter.id, "srv-1")
        XCTAssertEqual(newBefore.deadline, january)
        XCTAssertEqual(newAfter.deadline, february)
        XCTAssertEqual(queue.edits.first?.changesDeadline, true)
    }

    /// A queue saved by a version without deadlines still loads, and its
    /// edits leave the deadline alone.
    func testAQueueSavedBeforeDeadlinesStillLoads() throws {
        let renamed = Self.task("t1", "Buy oat milk")
        var queue = PendingEditQueue()
        queue.enqueue(.update(listID: "list1", before: Self.task("t1", "Buy milk"), after: renamed))
        let data = try JSONEncoder().encode(queue)
        // Without a deadline the file is what the earlier version wrote.
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("deadline"))

        let loaded = try JSONDecoder().decode(PendingEditQueue.self, from: data)

        XCTAssertEqual(loaded, queue)
        XCTAssertEqual(loaded.edits.first?.changesDeadline, false)
    }
}
