import Foundation

/// The fields of one task while they are being edited. Saves only what the
/// user changed, against the task as it is by then, so a refresh or a tick
/// made meanwhile is kept.
@MainActor
@Observable
final class TaskEditor {
    let listID: String
    var title: String
    var notes: String
    var dueDate: Date?
    var deadline: Date?
    /// The task the fields were last in step with.
    private(set) var original: TaskItem
    /// `original`'s due date as put in `dueDate`. A due date is a day, so
    /// after a change of time zone the same one reads as another moment.
    private var originalDueDate: Date?
    private var originalDeadline: Date?

    init(task: TaskItem, listID: String) {
        self.listID = listID
        original = task
        title = task.title
        notes = task.notes ?? ""
        dueDate = task.dueDate
        originalDueDate = task.dueDate
        deadline = task.deadlineDate
        originalDeadline = task.deadlineDate
    }

    var hasNotes: Bool { notes.contains { !$0.isWhitespace } }

    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Takes over what a refresh brought, except in fields being edited.
    func follow(_ task: TaskItem) {
        // A space just typed after the title stays while the title does.
        if trimmedTitle == original.title, task.title != original.title { title = task.title }
        if notes == original.notes ?? "" { notes = task.notes ?? "" }
        if dueDate == originalDueDate {
            dueDate = task.dueDate
            originalDueDate = task.dueDate
        }
        if deadline == originalDeadline {
            deadline = task.deadlineDate
            originalDeadline = task.deadlineDate
        }
        original = task
    }

    /// `task` with the user's changes; nil when there are none. An emptied
    /// title is not saved.
    func changed(_ task: TaskItem) -> TaskItem? {
        var result = task
        if !trimmedTitle.isEmpty, trimmedTitle != original.title { result.title = trimmedTitle }
        if notes != original.notes ?? "" { result.notes = notes.isEmpty ? nil : notes }
        if dueDate != originalDueDate { result.dueDate = dueDate }
        if TaskDetailDeadline.isChanged(from: originalDeadline, to: deadline) { result.deadlineDate = deadline }
        return PendingEditQueue.hasSameFields(result, task) ? nil : result
    }

    /// Saves the changes, if any. They are safe when this returns, see
    /// `AppState.saveEdit`.
    func save(in state: AppState) {
        let (live, listID) = state.locateTask(original.id, lastListID: listID)
        guard let updated = changed(live ?? original) else { return }
        state.saveEdit(before: live ?? original, after: updated, listID: listID)
        original = updated
        originalDueDate = dueDate
        originalDeadline = deadline
    }

    /// Ticks or unticks the checklist box at `location` in the notes, and saves.
    func toggleCheckbox(at location: Int, in state: AppState) {
        guard let toggled = MarkdownEditing.toggleCheckbox(in: notes, boxLocation: location) else { return }
        notes = toggled
        save(in: state)
    }

    /// Saves a new subtask of the task, unless it is blank.
    func addSubtask(_ title: String, in state: AppState) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let (live, listID) = state.locateTask(original.id, lastListID: listID)
        state.saveNewSubtask(title: title, parentID: live?.id ?? original.id, listID: listID)
    }
}

/// The field under a task in the list for its new subtasks, one after the
/// other.
@MainActor
@Observable
final class SubtaskComposer {
    private let editor: TaskEditor
    var title = ""

    /// Nil where Google takes no subtask: under a subtask or a done task.
    init?(under entry: TaskListTaskEntry, in state: AppState, pane: TaskListPane? = nil) {
        guard Self.canAdd(under: entry),
              let listID = state.listID(ofTaskID: entry.task.id, in: pane ?? state.primaryPane)
        else { return nil }
        editor = TaskEditor(task: entry.task, listID: listID)
    }

    static func canAdd(under entry: TaskListTaskEntry) -> Bool {
        entry.section == .active && entry.indentLevel == 0 && !entry.task.isCompleted
    }

    /// The task it adds to: a task made offline gets another ID once sent.
    func parentID(in state: AppState) -> String? {
        state.locateTask(editor.original.id, lastListID: editor.listID).0?.id
    }

    /// Adds what is typed, ready for the next one. False when there is
    /// nothing to add, or the task is gone.
    @discardableResult
    func add(in state: AppState) -> Bool {
        let typed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        title = ""
        guard !typed.isEmpty, parentID(in: state) != nil else { return false }
        editor.addSubtask(typed, in: state)
        return true
    }
}

/// What the open task's screen shows and has not saved yet. Kept outside the
/// screen, which is built anew when the device turns.
@MainActor
@Observable
final class TaskDraft {
    let editor: TaskEditor
    var newSubtask = ""
    /// The notes as typed instead of formatted.
    var editsNotes: Bool
    fileprivate(set) var isClosed = false

    init(task: TaskItem, listID: String) {
        editor = TaskEditor(task: task, listID: listID)
        // As on the Mac: notes open formatted, a task without any ready to type.
        editsNotes = !editor.hasNotes
    }

    func save(in state: AppState) {
        editor.save(in: state)
        editor.addSubtask(newSubtask, in: state)
        newSubtask = ""
    }
}

/// The draft of the open task. Other screens save it before they move or
/// delete tasks, or sign out.
@MainActor
final class OpenTask {
    private var drafts: [String: TaskDraft] = [:]

    /// The same one until `close`. `id` is the first ID the task had.
    func draft(_ id: String, task: TaskItem, listID: String) -> TaskDraft {
        if let draft = drafts[id] { return draft }
        let draft = TaskDraft(task: task, listID: listID)
        drafts[id] = draft
        return draft
    }

    func save(in state: AppState) {
        for draft in drafts.values { draft.save(in: state) }
    }

    /// Saves and forgets every task but those open now.
    func close(allBut ids: Set<String>, in state: AppState) {
        let closed = drafts.filter { !ids.contains($0.key) }
        drafts = drafts.filter { ids.contains($0.key) }
        for draft in closed.values {
            draft.isClosed = true
            draft.save(in: state)
        }
    }
}

extension AppState {
    /// A task by its ID, also when that is the temporary one it had before
    /// Google created it.
    func currentTask(_ id: String, inList listID: String) -> TaskItem? {
        let id = syncedTaskIDs[id] ?? id
        return tasks(in: syncedListIDs[listID] ?? listID).first { $0.id == id }
    }

    /// A task and its list, also after it moved to another one. The task is
    /// nil once it is gone.
    func locateTask(_ id: String, lastListID: String) -> (task: TaskItem?, listID: String) {
        let lastListID = syncedListIDs[lastListID] ?? lastListID
        for listID in [lastListID] + taskLists.map(\.id) {
            if let task = currentTask(id, inList: listID) { return (task, listID) }
        }
        return (nil, lastListID)
    }

    /// The ID a task had first, so its screen stays the same one when Google
    /// gives the task its real ID.
    func firstID(ofTask id: String) -> String {
        syncedTaskIDs.first { $0.value == id }?.key ?? id
    }
}

/// The quick choices of the due date menu.
enum DueDateChoice: CaseIterable {
    case today, tomorrow, nextWeek

    var title: String {
        switch self {
        case .today: "Today"
        case .tomorrow: "Tomorrow"
        case .nextWeek: "Next Week"
        }
    }

    func date(from now: Date = Date(), calendar: Calendar = .current) -> Date {
        let days = switch self {
        case .today: 0
        case .tomorrow: 1
        case .nextWeek: 7
        }
        let today = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: days, to: today) ?? today
    }
}
