import Foundation

/// The rows of a task list: open tasks with their subtasks, then the
/// completed ones. Follows the search text while searching.
@MainActor
struct TaskRows {
    var active: [TaskListTaskEntry] = []
    var completed: [TaskListTaskEntry] = []

    var isEmpty: Bool { active.isEmpty && completed.isEmpty }

    init(state: AppState, pane: TaskListPane? = nil, showsCompleted: Bool = true) {
        let pane = pane ?? state.primaryPane
        if state.savedView(in: pane)?.show == .completed {
            active = TaskListPresentation.displayRootTasks(from: state, pane: pane).map {
                TaskListTaskEntry(task: $0, indentLevel: 0, section: .completed, listTag: state.listTag(for: $0, in: pane))
            }
            return
        }
        for task in TaskListPresentation.incompleteRootTasks(from: state, pane: pane) {
            active.append(TaskListTaskEntry(
                task: task, indentLevel: 0, section: .active,
                listTag: state.listTag(for: task, in: pane), account: state.rowAccount(for: task, in: pane)
            ))
            // A completed subtask stays under its open parent, after the open ones.
            let subtasks = TaskListPresentation.displaySubtasks(of: task.id, from: state, pane: pane)
            active += subtasksWithCompletedLast(subtasks).filter { showsCompleted || !$0.isCompleted }.map {
                TaskListTaskEntry(task: $0, indentLevel: 1, section: .active)
            }
        }
        guard showsCompleted else { return }
        let source = TaskListPresentation.completedSectionSourceTasks(from: state, pane: pane)
        let sourceIDs = Set(source.map(\.id))
        completed = completedTasksForFinalSection(source).map { task in
            let isSubtask = task.parent.map(sourceIDs.contains) ?? false
            return TaskListTaskEntry(
                task: task, indentLevel: isSubtask ? 1 : 0, section: .completed,
                listTag: isSubtask ? nil : state.listTag(for: task, in: pane),
                account: isSubtask ? nil : state.rowAccount(for: task, in: pane)
            )
        }
    }

    /// Open tasks with rows of their own below them, which can be folded.
    var parentIDs: Set<String> { Set(active.filter { $0.indentLevel > 0 }.compactMap(\.task.parent)) }

    /// The open tasks without the subtasks of folded ones.
    func active(folding ids: Set<String>) -> [TaskListTaskEntry] {
        active.filter { entry in entry.indentLevel == 0 || !(entry.task.parent.map(ids.contains) ?? false) }
    }
}

/// A row among the open tasks: a task, or the field for a new subtask.
enum TaskListRow: Identifiable {
    case task(TaskListTaskEntry)
    case newSubtask

    var id: String {
        switch self {
        case .task(let entry): entry.task.id
        case .newSubtask: "new-subtask"
        }
    }

    /// `entries` with the field right under `parentID`, where the subtask
    /// it adds goes.
    static func rows(_ entries: [TaskListTaskEntry], addingUnder parentID: String?) -> [TaskListRow] {
        entries.flatMap { entry -> [TaskListRow] in
            entry.task.id == parentID ? [.task(entry), .newSubtask] : [.task(entry)]
        }
    }
}

/// What a task list without rows says.
enum EmptyTaskList: Equatable {
    case loading, noSearchResults, noTasks
    /// Never fetched, so whether it has tasks is not known.
    case notLoaded
    /// A view with no lists left.
    case noLists
    /// A view of an account that has to sign in again, by its name.
    case signInAgain(String)

    @MainActor
    static func reason(in state: AppState, pane: TaskListPane? = nil) -> EmptyTaskList {
        let pane = pane ?? state.primaryPane
        if pane.isLoading { return .loading }
        let listIDs = state.viewResolution(in: pane)?.lists.map(\.id)
            ?? [pane.selectedListId].compactMap(\.self)
        if listIDs.isEmpty {
            guard let view = state.savedView(in: pane) else { return .notLoaded }
            let expired = state.accounts.first { account in
                account.needsSignIn && view.members.contains { $0.accountID == account.id }
            }
            return expired.map { .signInAgain($0.displayName) } ?? .noLists
        }
        if listIDs.contains(where: { state.cachedTasks(forListID: $0) == nil }) { return .notLoaded }
        return pane.isSearching ? .noSearchResults : .noTasks
    }
}

/// "Updated just now", "Updated 5 min ago", "Updated 9:38 AM".
func updatedText(_ date: Date, now: Date) -> String {
    let minutes = Int(now.timeIntervalSince(date) / 60)
    if minutes < 1 { return "Updated just now" }
    if minutes < 60 { return "Updated \(minutes) min ago" }
    let isToday = Calendar.current.isDate(date, inSameDayAs: now)
    return "Updated " + date.formatted(date: isToday ? .omitted : .abbreviated, time: .shortened)
}
