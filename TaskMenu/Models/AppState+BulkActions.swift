import Foundation

/// What a bulk action did: tasks changed, tasks whose request failed, and
/// tasks left alone (a subtask moved without its parent).
struct BulkTaskActionResult: Equatable, Sendable {
    var succeeded = 0
    var failed = 0
    var skipped = 0
}

extension AppState {
    func setTasksCompleted(_ completed: Bool, _ tasks: [TaskItem], in pane: TaskListPane? = nil) async -> BulkTaskActionResult {
        BulkTaskActionResult()
    }

    func deleteTasks(_ tasks: [TaskItem], in pane: TaskListPane? = nil) async -> BulkTaskActionResult {
        BulkTaskActionResult()
    }

    func moveTasks(_ tasks: [TaskItem], toList destinationListID: String, from pane: TaskListPane? = nil) async -> BulkTaskActionResult {
        BulkTaskActionResult()
    }
}
