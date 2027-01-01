import Foundation

/// A row among the open tasks: a task, or the line that opens a task's
/// completed subtasks, or the field for new ones, or a heading of a fixed view.
enum ListRow {
    case task(TaskListTaskEntry)
    case completedSubtasks(parentID: String, count: Int, isOpen: Bool)
    case newSubtask(parentID: String)
    case heading(FixedViewHeading)
    /// The button after the last task Completed draws.
    case showOlder

    var entry: TaskListTaskEntry? {
        if case .task(let entry) = self { entry } else { nil }
    }

    /// The task this row is under.
    var parentID: String? {
        switch self {
        case .task(let entry): entry.indentLevel > 0 ? entry.task.parent : nil
        case .completedSubtasks(let id, _, _), .newSubtask(let id): id
        case .heading, .showOlder: nil
        }
    }

    /// `rows` with a heading above each first task of a day or a list.
    static func headed(_ rows: [ListRow], by heading: (TaskItem) -> FixedViewHeading?) -> [ListRow] {
        var last: FixedViewHeading?
        return rows.flatMap { row -> [ListRow] in
            // Subtasks go with their task.
            guard let entry = row.entry, entry.indentLevel == 0, let heading = heading(entry.task), heading != last
            else { return [row] }
            last = heading
            return [.heading(heading), row]
        }
    }

    /// The rows of `entries`, without the subtasks of `folded` parents. As on
    /// the Mac, completed subtasks are behind a line of their own, except
    /// while searching, and the field is right under its task, where Google
    /// puts a new subtask.
    static func rows(
        _ entries: [TaskListTaskEntry], folded: Set<String>, open: Set<String>, isSearching: Bool,
        addingUnder newParentID: String? = nil
    ) -> [ListRow] {
        var rows: [ListRow] = []
        var counted: Set<String> = []
        for entry in entries {
            guard entry.indentLevel > 0, let parentID = entry.task.parent else {
                rows.append(.task(entry))
                if entry.task.id == newParentID { rows.append(.newSubtask(parentID: entry.task.id)) }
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
    /// `isPastIcon`: starts after its task's account icon, as subtasks do.
    case completedSubtasks(id: String, count: Int, isOpen: Bool, isPastIcon: Bool)
    case newSubtask(id: String, isPastIcon: Bool)
    /// The account only where its name is in the title.
    case heading(id: String, title: String, accountIcon: String?, accountColor: String?)
    case showOlder

    var id: String {
        switch self {
        case .task(let model): model.id
        case .completedSubtasks(let id, _, _, _), .newSubtask(let id, _), .heading(let id, _, _, _): id
        case .showOlder: "show-older"
        }
    }

    var isTask: Bool {
        if case .task = self { true } else { false }
    }
}
