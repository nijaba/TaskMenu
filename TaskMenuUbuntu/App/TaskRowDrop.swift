import Foundation

/// Where a dragged task is let go among the rows of open tasks.
enum TaskRowDrop: Equatable {
    /// On a row: it becomes that task's last subtask.
    case onto(row: Int)
    /// Above the row with this index, or below the last one.
    case above(row: Int)

    /// Where the task goes, by the Mac's rules: a task without subtasks can
    /// also go under another one, by dropping it on it or among its subtasks.
    /// `entries` has all rows, also those folded away. Nil when the drop
    /// makes no sense.
    func destination(
        of task: TaskItem, in rows: [ListRow], entries: [TaskListTaskEntry], hasSubtasks: Bool,
        reversed: Bool, listIDs: [String: String]?
    ) -> TaskMoveDestination? {
        func canNest(under parentID: String) -> Bool {
            guard let parent = entries.first(where: { $0.task.id == parentID }), parent.indentLevel == 0, parent.task.parent == nil,
                  parentID != task.id, !parent.task.isCompleted, !task.isCompleted,
                  listIDs?[parentID] == listIDs?[task.id]
            else { return false }
            return task.parent == parentID || !hasSubtasks
        }
        switch self {
        case .onto(let index):
            guard rows.indices.contains(index), case .task(let entry) = rows[index], canNest(under: entry.task.id) else { return nil }
            let last = entries.last { $0.task.parent == entry.task.id && !$0.task.isCompleted && $0.task.id != task.id }
            return TaskMoveDestination(parentID: entry.task.id, previousTaskID: last?.task.id)
        case .above(let index):
            guard (0...rows.count).contains(index) else { return nil }
            let tasks = rows.compactMap(\.entry)
            let above = rows.prefix(index).compactMap(\.entry)
            let next = rows.dropFirst(index).first { $0.entry?.task.id != task.id }
            if task.parent == nil, let parentID = next?.parentID, canNest(under: parentID) {
                return TaskMoveDestination(
                    parentID: parentID,
                    previousTaskID: above.last { $0.task.parent == parentID && !$0.task.isCompleted }?.task.id
                )
            }
            guard let source = tasks.firstIndex(where: { $0.task.id == task.id }) else { return nil }
            return taskDropDestination(in: tasks, from: source, to: above.count, reversed: reversed, listIDs: listIDs)
        }
    }
}
