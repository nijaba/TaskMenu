import Foundation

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
        // Notes open formatted, a task without any ready to type.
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

extension TaskEditor {
    /// Ticks or unticks the checklist box at `location` in the notes, and saves.
    func toggleCheckbox(at location: Int, in state: AppState) {
        guard let toggled = MarkdownEditing.toggleCheckbox(in: notes, boxLocation: location) else { return }
        notes = toggled
        save(in: state)
    }
}
