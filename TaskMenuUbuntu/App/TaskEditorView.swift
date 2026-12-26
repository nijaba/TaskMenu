import Adwaita
import Foundation

/// The open task: title, notes, dates, a field for new subtasks, and Delete.
/// Saves when it closes, like the iPhone app, so nothing typed is lost.
@MainActor
final class TaskEditorView {
    private let state: AppState
    private let editor: TaskEditor
    private let onClose: @MainActor () -> Void
    private let title = Entry()
    private let notes: NotesEditor
    private let newSubtask = Entry(placeholder: "Add a subtask")
    private lazy var dueDate = DateButton(name: "Scheduled") { [weak self] in self?.saveIfEmbedded() }
    private lazy var deadline = DateButton(name: "Deadline") { [weak self] in self?.saveIfEmbedded() }
    private var following: Observing?
    private var closePresentation: @MainActor () -> Void = {}
    private var isClosed = false
    /// Beside the list, where it needs no Done button.
    private var isEmbedded = false
    /// Over the list instead of beside it.
    var isPage = false
    /// Called with a subtask to open, and its list.
    var onOpenSubtask: @MainActor (_ subtask: TaskItem, _ listID: String) -> Void = { _, _ in }
    /// The task as the list names it.
    let taskID: String

    init(task: TaskItem, listID: String, state: AppState, onClose: @escaping @MainActor () -> Void) {
        self.state = state
        self.onClose = onClose
        taskID = state.firstID(ofTask: task.id)
        editor = TaskEditor(task: task, listID: listID)
        notes = NotesEditor(isFormatting: state.markdownNotesEnabled)
    }

    /// Beside or over the list, until `close` or another task.
    func embed() -> Widget {
        isEmbedded = true
        show()
        notes.openFormatted()
        closePresentation = { [weak self] in self?.finish() }
        let content = makeContent()
        // It can stay open for long, so each field saves when it is left.
        for field in [title, notes.widget] {
            let focus = EventControllerFocus()
            focus.onLeave { [weak self] in self?.saveIfEmbedded() }
            field.addController(focus)
        }
        following = Observing { [weak self] in self?.follow() }
        return content
    }

    func close() { closePresentation() }

    func focusTitle() { _ = title.grabFocus() }

    /// Keeps what is typed, also while it stays open.
    func save() {
        guard !isClosed else { return }
        take()
        editor.save(in: state)
        addSubtask()
    }

    private func saveIfEmbedded() {
        guard isEmbedded, !isClosed else { return }
        take()
        editor.save(in: state)
    }

    private func finish() {
        guard !isClosed else { return }
        save()
        isClosed = true
        following?.stop()
        onClose()
    }

    private func delete() {
        let (task, _) = state.locateTask(editor.original.id, lastListID: editor.listID)
        isClosed = true
        following?.stop()
        if !isEmbedded { close() }
        onClose()
        if let task { Task { await state.deleteTask(task) } }
    }

    private func makeContent() -> Widget {
        title.setAccessibleLabel("Title")
        title.onActivate { [weak self] in
            guard let self else { return }
            if isEmbedded, !isPage { save() } else { close() }
        }
        newSubtask.onActivate { [weak self] in self?.addSubtask() }
        deadline.firstDate = { [weak self] in TaskDetailDeadline.defaultDate(dueDate: self?.dueDate.date) }

        let dates = Box(orientation: .horizontal, spacing: 6)
        dates.appendAll([dueDate.widget, deadline.widget])

        let delete = Button(label: "Delete…").cssClass(.destructiveAction)
        delete.onClicked { [weak self, weak delete] in
            guard let self, let delete else { return }
            Task { @MainActor in
                if await Questions.confirmDelete(title: self.title.text, over: delete) { self.delete() }
            }
        }
        let done = Button(label: "Done").cssClass(.suggestedAction).hexpand().halign(.end)
        done.onClicked { [weak self] in self?.close() }
        let buttons = Box(orientation: .horizontal, spacing: 8)
        buttons.appendAll(isEmbedded ? [delete] : [delete, done])

        let box = Box(orientation: .vertical, spacing: 10).margins(12)
        box.appendAll([title, notes.widget, dates])
        // Google takes no subtask under a subtask or a completed task.
        if editor.original.parent == nil, !editor.original.isCompleted { box.append(newSubtask) }
        box.append(buttons)
        return box
    }

    private func addSubtask() {
        editor.addSubtask(newSubtask.text, in: state)
        newSubtask.text = ""
    }

    /// Takes over what a refresh brought, except in fields being edited.
    private func follow() {
        guard !isClosed else { return }
        guard let task = state.locateTask(editor.original.id, lastListID: editor.listID).task else {
            // Deleted: nothing left to edit beside the list.
            if isEmbedded {
                isClosed = true
                Task { @MainActor in self.following?.stop(); self.onClose() }
            }
            return
        }
        guard task != editor.original else { return }
        take()
        editor.follow(task)
        show()
    }

    private func take() {
        editor.title = title.text
        editor.notes = notes.text
        editor.dueDate = dueDate.date
        editor.deadline = deadline.date
    }

    private func show() {
        // Writing the same text again would move the cursor.
        if title.text != editor.title { title.text = editor.title }
        notes.text = editor.notes
        dueDate.date = editor.dueDate
        deadline.date = editor.deadline
    }
}

extension Questions {
    static func confirmDelete(title: String, over parent: Widget) async -> Bool {
        await confirm("Delete “\(title)”?", detail: "Any subtasks go with it. This can't be undone.", button: "Delete", over: parent)
    }
}
