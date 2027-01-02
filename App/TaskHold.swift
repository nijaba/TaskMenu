import Foundation

/// Keeps a list's rows where they are for a moment after a click on a circle,
/// with their new circles; the change itself is sent at once. A second click
/// in that time undoes the first, with the subtasks it ticked. The Mac's
/// `TaskListContentView` and the iPhone's `TickPause` do the same.
@MainActor
final class TaskHold {
    /// What the list shows. Only the same list, search and sort is held still.
    struct Shown: Equatable {
        let listID: String?
        let view: SavedView?
        let search: String
        let sort: TaskSortOrder
        let isSortReversed: Bool

        @MainActor
        init(state: AppState, pane: TaskListPane) {
            listID = pane.selectedListId
            view = state.savedView(in: pane)
            search = pane.searchText
            sort = pane.sortOrder
            isSortReversed = pane.isSortReversed
        }
    }

    private let duration: Duration
    /// The rows can move again.
    var onEnd: @MainActor () -> Void = {}
    private var held: (shown: Shown, rows: TaskRows)?
    /// Circles shown ahead of the tasks, by task ID: those just clicked, and
    /// those of several tasks still being sent.
    private var completion: [String: Bool] = [:]
    /// The open subtasks a click on their parent ticked with it.
    private var tickedWithParent: [String: [TaskItem]] = [:]
    /// Tasks still being sent one after another.
    private var beingSent: Set<String> = []
    private var batches = 0
    private var end: Task<Void, Never>?

    init(duration: Duration = .milliseconds(500)) {
        self.duration = duration
    }

    /// The rows to show: `current`, unless they are held still. Their tasks
    /// are as they were; `task(_:)` has their circles.
    func rows(_ current: TaskRows, for shown: Shown) -> TaskRows {
        guard let held else { return current }
        if held.shown == shown { return held.rows }
        stop()
        return current
    }

    /// `task` with the circle it shows for now.
    func task(_ task: TaskItem) -> TaskItem {
        var task = task
        task.isCompleted = completion[task.id] ?? task.isCompleted
        return task
    }

    /// A click on the circle of `task`. Returns the tasks to toggle.
    func click(_ task: TaskItem, among tasks: [TaskItem], rows: TaskRows, for shown: Shown) -> [TaskItem] {
        guard self.task(task).isCompleted else {
            show([task], completed: true, among: tasks, rows: rows, for: shown)
            return [task]
        }
        // Those clicked open again meanwhile are open already.
        let ticked = (tickedWithParent.removeValue(forKey: task.id) ?? []).filter { completion[$0.id] == true }
        show([task] + ticked, completed: false, among: tasks, rows: rows, for: shown)
        return [task] + ticked
    }

    /// Several tasks at once. They keep their circles until `sent`, also
    /// those whose turn comes late.
    func begin(_ tasks: [TaskItem], completed: Bool, among all: [TaskItem], rows: TaskRows, for shown: Shown) {
        let changed = show(tasks, completed: completed, among: all, rows: rows, for: shown)
        beingSent.formUnion(changed)
        batches += 1
    }

    /// The tasks of one `begin` were sent, or refused.
    func sent() {
        batches -= 1
        guard batches == 0 else { return }
        let ids = beingSent
        beingSent = []
        // While the rows are held, the end of that does the rest.
        guard held == nil else { return }
        ids.forEach { completion[$0] = nil }
        onEnd()
    }

    @discardableResult
    private func show(
        _ changed: [TaskItem], completed: Bool, among tasks: [TaskItem], rows: TaskRows, for shown: Shown
    ) -> [String] {
        if held?.shown != shown {
            stop()
            held = (shown, rows)
        }
        var ids = changed.map(\.id)
        for task in changed {
            completion[task.id] = completed
            guard completed else { continue }
            let subtasks = tasks.filter { $0.parent == task.id && !self.task($0).isCompleted }
            tickedWithParent[task.id] = subtasks
            subtasks.forEach { completion[$0.id] = true }
            ids += subtasks.map(\.id)
        }
        end?.cancel()
        end = Task { [weak self, duration] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, let self else { return }
            stop()
            onEnd()
        }
        return ids
    }

    /// The circles follow the tasks again.
    private func stop() {
        end?.cancel()
        end = nil
        held = nil
        tickedWithParent = [:]
        completion = completion.filter { beingSent.contains($0.key) }
    }
}
