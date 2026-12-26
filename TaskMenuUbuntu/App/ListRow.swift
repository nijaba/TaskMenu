import Foundation

/// A row among the open tasks: a task, or the line that opens a task's
/// completed subtasks.
enum ListRow {
    case task(TaskListTaskEntry)
    case completedSubtasks(parentID: String, count: Int, isOpen: Bool)

    /// The rows of `entries`, without the subtasks of `folded` parents. As on
    /// the Mac, completed subtasks are behind a line of their own, except
    /// while searching.
    static func rows(
        _ entries: [TaskListTaskEntry], folded: Set<String>, open: Set<String>, isSearching: Bool
    ) -> [ListRow] {
        var rows: [ListRow] = []
        var counted: Set<String> = []
        for entry in entries {
            guard entry.indentLevel > 0, let parentID = entry.task.parent else {
                rows.append(.task(entry))
                continue
            }
            guard !folded.contains(parentID) else { continue }
            guard entry.task.isCompleted, !isSearching else {
                rows.append(.task(entry))
                continue
            }
            if counted.insert(parentID).inserted {
                let count = entries.count { $0.task.parent == parentID && $0.task.isCompleted }
                rows.append(.completedSubtasks(parentID: parentID, count: count, isOpen: open.contains(parentID)))
            }
            if open.contains(parentID) { rows.append(.task(entry)) }
        }
        return rows
    }
}

/// What one row of a `TaskSectionView` shows.
enum ListRowModel: Equatable {
    case task(TaskRowModel)
    case completedSubtasks(id: String, count: Int, isOpen: Bool)

    var id: String {
        switch self {
        case .task(let model): model.id
        case .completedSubtasks(let id, _, _): id
        }
    }

    var isTask: Bool {
        if case .task = self { true } else { false }
    }
}
