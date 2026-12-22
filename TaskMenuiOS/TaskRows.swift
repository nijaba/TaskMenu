import Foundation

/// The rows of a task list: open tasks with their subtasks, then the
/// completed ones. Follows the search text while searching.
@MainActor
struct TaskRows {
    var active: [TaskListTaskEntry] = []
    var completed: [TaskListTaskEntry] = []

    var isEmpty: Bool { active.isEmpty && completed.isEmpty }

    init(state: AppState, showsCompleted: Bool = true) {
        let pane = state.primaryPane
        for task in TaskListPresentation.incompleteRootTasks(from: state) {
            active.append(TaskListTaskEntry(
                task: task, indentLevel: 0, section: .active,
                listTag: state.listTag(for: task, in: pane), account: state.rowAccount(for: task, in: pane)
            ))
            // A completed subtask stays under its open parent, after the open ones.
            let subtasks = TaskListPresentation.displaySubtasks(of: task.id, from: state)
            active += subtasksWithCompletedLast(subtasks).filter { showsCompleted || !$0.isCompleted }.map {
                TaskListTaskEntry(task: $0, indentLevel: 1, section: .active)
            }
        }
        guard showsCompleted else { return }
        let source = TaskListPresentation.completedSectionSourceTasks(from: state)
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
    static func reason(in state: AppState) -> EmptyTaskList {
        if state.primaryPane.isLoading { return .loading }
        let listIDs = state.viewResolution(in: state.primaryPane)?.lists.map(\.id)
            ?? [state.selectedListId].compactMap(\.self)
        if listIDs.isEmpty {
            guard let view = state.shownView else { return .notLoaded }
            let expired = state.accounts.first { account in
                account.needsSignIn && view.members.contains { $0.accountID == account.id }
            }
            return expired.map { .signInAgain($0.displayName) } ?? .noLists
        }
        if listIDs.contains(where: { state.cachedTasks(forListID: $0) == nil }) { return .notLoaded }
        return state.isSearching ? .noSearchResults : .noTasks
    }
}

/// How a due date reads under a task.
struct DueLabel: Equatable {
    enum Tone { case overdue, today, normal }

    var text: String
    var tone: Tone

    init?(task: TaskItem, now: Date = Date(), calendar: Calendar = .current) {
        guard let due = task.dueDate(in: calendar) else { return nil }
        text = DateFormatting.relativeString(from: due, relativeTo: now, calendar: calendar)
        if task.isCompleted {
            tone = .normal
        } else if calendar.isDate(due, inSameDayAs: now) {
            tone = .today
        } else {
            tone = due < now ? .overdue : .normal
        }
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
