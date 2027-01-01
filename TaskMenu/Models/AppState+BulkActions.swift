import Foundation

/// What a bulk action did: tasks changed, tasks whose request failed, and
/// tasks left alone (already in the requested state, or a subtask moved
/// without its parent).
struct BulkTaskActionResult: Equatable, Sendable {
    var succeeded = 0
    var failed = 0
    var skipped = 0
}

/// Actions on a multi-selection. Each loops through the single-task method,
/// so optimistic updates, rollbacks, reminders and the cascade rules stay in
/// one place; whether a task succeeded is read back from the pane afterwards.
/// With more than one task, failures are summed up in `errorMessage`.
extension AppState {
    func setTasksCompleted(_ completed: Bool, _ tasks: [TaskItem], in pane: TaskListPane? = nil) async -> BulkTaskActionResult {
        let pane = pane ?? primaryPane
        var result = BulkTaskActionResult()
        for task in tasks {
            // Live state: completing a parent may already have completed a
            // selected subtask.
            guard let live = pane.tasks.first(where: { $0.id == task.id }), live.isCompleted != completed else {
                result.skipped += 1
                continue
            }
            await toggleTask(live, in: pane)
            if pane.tasks.first(where: { $0.id == task.id })?.isCompleted == completed {
                result.succeeded += 1
            } else {
                result.failed += 1
            }
        }
        reportBulkFailures(result, of: tasks.count, verb: completed ? "marked done" : "marked not done")
        return result
    }

    func deleteTasks(_ tasks: [TaskItem], in pane: TaskListPane? = nil) async -> BulkTaskActionResult {
        let pane = pane ?? primaryPane
        var result = BulkTaskActionResult()
        for task in tasks {
            // A selected subtask of a deleted parent went with it.
            guard pane.tasks.contains(where: { $0.id == task.id }) else {
                result.succeeded += 1
                continue
            }
            await deleteTask(task, in: pane)
            if pane.tasks.contains(where: { $0.id == task.id }) {
                result.failed += 1
            } else {
                result.succeeded += 1
            }
        }
        reportBulkFailures(result, of: tasks.count, verb: "deleted")
        return result
    }

    /// Each move puts its task first in the destination, so the tasks are
    /// moved last to first to arrive in the order they had.
    /// Lists a multi-selection can move to.
    /// Tasks only move within their own account: one account's lists, less
    /// a list that already holds every selected task; none across accounts.
    func bulkMoveDestinations(for tasks: [TaskItem], in pane: TaskListPane) -> [TaskList] {
        let listIDs = Set(tasks.compactMap { listID(ofTaskID: $0.id, in: pane) })
        let accountIDs = Set(listIDs.map { id in taskLists.first { $0.id == id }?.accountID })
        guard accountIDs.count == 1, let accountID = accountIDs.first else { return [] }
        return ordinaryLists.filter { list in
            list.accountID == accountID && !(listIDs.count == 1 && listIDs.contains(list.id))
        }
    }

    func moveTasks(_ tasks: [TaskItem], toList destinationListID: String, from pane: TaskListPane? = nil) async -> BulkTaskActionResult {
        let pane = pane ?? primaryPane
        let selectedIDs = Set(tasks.map(\.id))
        var result = BulkTaskActionResult()
        var roots: [TaskItem] = []
        for task in tasks {
            let live = pane.tasks.first { $0.id == task.id } ?? task
            if let parent = live.parent {
                if selectedIDs.contains(parent) {
                    result.succeeded += 1
                } else {
                    result.skipped += 1
                }
            } else {
                roots.append(live)
            }
        }
        for task in roots.reversed() {
            await moveTask(task, toList: destinationListID, from: pane)
            if pane.tasks.contains(where: { $0.id == task.id }) {
                result.failed += 1
            } else {
                result.succeeded += 1
            }
        }
        reportBulkFailures(result, of: tasks.count, verb: "moved")
        return result
    }

    /// One task keeps the single-task message; several get a count first.
    private func reportBulkFailures(_ result: BulkTaskActionResult, of count: Int, verb: String) {
        guard result.failed > 0, count > 1 else { return }
        let summary = "\(result.failed) of \(count) tasks couldn't be \(verb)."
        if let detail = errorMessage, !detail.isEmpty {
            errorMessage = "\(summary) \(detail)"
        } else {
            errorMessage = summary
        }
    }
}
