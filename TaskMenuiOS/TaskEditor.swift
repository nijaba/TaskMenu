import Foundation
import Observation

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
    /// `AppState.saveEdit`. Returns the changed task.
    @discardableResult
    func save(in state: AppState) -> TaskItem? {
        let (live, listID) = state.locateTask(original.id, lastListID: listID)
        guard let updated = changed(live ?? original) else { return nil }
        state.saveEdit(before: live ?? original, after: updated, listID: listID)
        original = updated
        originalDueDate = dueDate
        originalDeadline = deadline
        return updated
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
        state.saveNewTask(title: title, parentID: live?.id ?? original.id, listID: listID, isLast: true)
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
    /// Long notes are cut until Show More or a tap in them.
    var showsAllNotes = false
    fileprivate(set) var isClosed = false
    /// The open subtasks that were ticked with the task.
    @ObservationIgnored private var tickedWithTask: [String] = []

    init(task: TaskItem, listID: String) {
        editor = TaskEditor(task: task, listID: listID)
        // Notes open formatted, a task without any ready to type.
        editsNotes = !editor.hasNotes
    }

    /// `addsSubtask`: false while the user may come right back to a subtask
    /// that is only half typed.
    func save(in state: AppState, addsSubtask: Bool = true) {
        editor.save(in: state)
        guard addsSubtask else { return }
        editor.addSubtask(newSubtask, in: state)
        newSubtask = ""
    }

    /// The circle of the open task: saves what is typed, then ticks or unticks
    /// `task`. Unticking undoes a tick made here, with the subtasks it ticked.
    /// A subtask title still being typed stays where it is.
    func toggleDone(_ task: TaskItem, listID: String, in state: AppState, pane: TaskListPane) {
        let saved = editor.save(in: state)
        let task = state.currentTask(task.id, inList: listID) ?? task
        let subtasks = state.subtasks(of: task.id, inList: state.syncedListIDs[listID] ?? listID)
        var changed = [task]
        if task.isCompleted {
            let ticked = Set(tickedWithTask.map { state.syncedTaskIDs[$0] ?? $0 })
            changed += subtasks.filter { $0.isCompleted && ticked.contains($0.id) }
            tickedWithTask = []
        } else {
            tickedWithTask = subtasks.filter { !$0.isCompleted }.map(\.id)
        }
        for task in changed {
            Task {
                await state.finishSaving(saved)
                await state.toggleTask(task, in: pane, listID: listID)
            }
        }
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

    func save(in state: AppState, addsSubtask: Bool = true) {
        for draft in drafts.values { draft.save(in: state, addsSubtask: addsSubtask) }
    }

    /// Saves and forgets a task whose screen was left.
    func close(_ id: String, in state: AppState) {
        guard let draft = drafts.removeValue(forKey: id) else { return }
        draft.isClosed = true
        draft.save(in: state)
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
    /// To wait for before ticking a task `TaskEditor.save` just saved. In the
    /// demo that edit only shows once it is sent, and a tick made before then
    /// would send the old title again.
    func finishSaving(_ saved: TaskItem?) async {
        if isDemoMode, let saved { _ = await updateTask(saved) }
    }

    /// Subtasks in Google's order, also those a saved view hides.
    func subtasks(of taskID: String, inList listID: String) -> [TaskItem] {
        tasksSortedByGooglePosition(tasks(in: listID).filter { $0.parent == taskID })
    }

    /// A task by its ID, also when that is the temporary one it had before
    /// Google created it.
    func currentTask(_ id: String, inList listID: String) -> TaskItem? {
        let id = syncedTaskIDs[id] ?? id
        return tasks(in: syncedListIDs[listID] ?? listID).first { $0.id == id }
    }

    /// A task and its list, also after it moved to another one. The task is
    /// nil once it is gone, or its settings list is hidden.
    func locateTask(_ id: String, lastListID: String) -> (task: TaskItem?, listID: String) {
        let lastListID = syncedListIDs[lastListID] ?? lastListID
        for listID in [lastListID] + taskLists.map(\.id) where !isHiddenSettingsList(listID) {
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
