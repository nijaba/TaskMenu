import Adwaita
import Foundation

/// The open task: title, notes, dates, list and subtasks.
/// Saves when it closes, like the iPhone app, so nothing typed is lost. The
/// circle by the title marks the task done without closing it. Only Escape
/// leaves without saving, and asks first.
@MainActor
final class TaskEditorView {
    private let state: AppState
    private let draft: TaskDraft
    private var editor: TaskEditor { draft.editor }
    private let onClose: @MainActor () -> Void
    private let title = TaskTitleField()
    private let check = CheckButton().cssClass(.selectionMode).valign(.start)
    private var isUpdatingCheck = false
    private let notes: NotesEditor
    private lazy var details = EditorDetails(
        onDate: { [weak self] in self?.saveFields() },
        onMove: { [weak self] in self?.move(toList: $0) }
    )
    /// Nil for a subtask: Google has one level of them.
    private lazy var subtasks: EditorSubtasks? = editor.original.parent != nil ? nil : EditorSubtasks(
        state: state,
        onAdd: { [weak self] in self?.addSubtask($0) },
        onOpen: { [weak self] in self?.openSubtask($0) },
        onToggle: { [weak self] in self?.toggleSubtask($0) }
    )
    private var opened: OpenedFields
    private var isAsking = false
    private var following: Observing?
    private var isClosed = false
    private var textScale = 1.0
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
        draft = TaskDraft(task: task, listID: listID)
        opened = OpenedFields(task)
        notes = NotesEditor(isFormatting: state.markdownNotesEnabled)
    }

    /// Beside or over the list, until `close` or another task.
    func embed() -> Widget {
        show()
        notes.openFormatted()
        let content = makeContent()
        // It can stay open for long, so each field saves when it is left.
        for field in [title.widget, notes.widget] {
            let focus = EventControllerFocus()
            focus.onLeave { [weak self] in self?.saveFields() }
            field.addController(focus)
        }
        following = Observing { [weak self] in self?.follow() }
        return content
    }

    func close() {
        guard !isClosed else { return }
        save()
        isClosed = true
        following?.stop()
        onClose()
    }

    /// Escape: closes without what was typed since the task was opened, which
    /// it asks about first. Ticks, subtasks and a move are done already.
    func drop(over parent: Widget, then closed: @escaping @MainActor () -> Void) {
        guard !isClosed, !isAsking else { return }
        take()
        guard opened.differs(from: editor) || subtasks?.isTyping ?? false else {
            close()
            return closed()
        }
        isAsking = true
        Task { @MainActor in
            let question = InAppAlert.discard(
                title: "Discard your changes?", message: "The task goes back to how it was when you opened it."
            )
            let isDiscarded = await Questions.discard(question, over: parent)
            isAsking = false
            guard isDiscarded, !isClosed else { return }
            opened.restore(editor, in: state)
            isClosed = true
            following?.stop()
            onClose()
            closed()
        }
    }

    func focusTitle() { title.focus() }

    /// Keeps what is typed, also while it stays open.
    func save() {
        guard !isClosed else { return }
        saveFields()
        subtasks?.add()
    }

    /// All but a subtask still being typed.
    private func saveFields() {
        guard !isClosed else { return }
        take()
        editor.save(in: state)
    }

    /// The trash button in the header.
    func askToDelete(over parent: Widget) {
        let count = state.tasks(in: editor.listID).count { $0.parent == editor.original.id }
        Task { @MainActor in
            if await Questions.confirmDelete(title: self.title.text, subtaskCount: count, over: parent) { self.delete() }
        }
    }

    private func delete() {
        let (task, listID) = state.locateTask(editor.original.id, lastListID: editor.listID)
        isClosed = true
        following?.stop()
        onClose()
        guard let task else { return }
        let pane = state.detachedPane(listID: listID)
        Task { await state.deleteTask(task, in: pane) }
    }

    private func makeContent() -> Widget {
        title.onReturn = { [weak self] in
            guard let self else { return }
            if isPage { close() } else { save() }
        }

        check.addCSSClass("task-check")
        // In line with the title's first line, inside its frame.
        check.marginTop = 4
        check.onToggled { [weak self] in
            guard let self, !isUpdatingCheck else { return }
            toggleDone()
        }
        let line = Box(orientation: .horizontal, spacing: 8)
        line.appendAll([check, title.widget.hexpand()])

        let box = Box(orientation: .vertical, spacing: 10).margins(12)
        box.appendAll([line, notes.widget, details.widget])
        if let subtasks { box.append(subtasks.widget) }
        notes.onOpened = { [weak self] in
            guard let self else { return }
            subtasks?.leavesRoom = true
            notes.widget.vexpand()
        }
        return box
    }

    /// Saves what is typed, then marks the task done or not done. It stays
    /// open, and a second click undoes the first, with the subtasks it ticked.
    private func toggleDone() {
        saveFields()
        // Saved on purpose: Escape doesn't take it back.
        opened = OpenedFields(editor.original)
        let (task, listID) = state.locateTask(editor.original.id, lastListID: editor.listID)
        guard !isClosed, let task else { return }
        draft.toggleDone(task, listID: listID, in: state, pane: state.detachedPane(listID: listID))
    }

    private func showDone(_ task: TaskItem) {
        isUpdatingCheck = true
        defer { isUpdatingCheck = false }
        check.active = task.isCompleted
        check.tooltipText = task.isCompleted ? "Mark as Not Done" : "Mark as Done"
        check.setAccessibleLabel(task.isCompleted ? "Completed: \(task.title)" : "Complete \(task.title)")
        title.isCrossedOut = task.isCompleted
    }

    /// Saves, then moves the task and closes, as on the Mac.
    private func move(toList destination: String) {
        save()
        let (task, listID) = state.locateTask(editor.original.id, lastListID: editor.listID)
        close()
        guard let task else { return }
        let pane = state.detachedPane(listID: listID)
        Task { await state.moveTask(task, toList: destination, from: pane) }
    }

    private func addSubtask(_ title: String) { editor.addSubtask(title, in: state) }

    private func openSubtask(_ id: String) {
        guard !isClosed else { return }
        let (subtask, listID) = state.locateTask(id, lastListID: editor.listID)
        guard let subtask else { return }
        save()
        onOpenSubtask(subtask, listID)
    }

    private func toggleSubtask(_ id: String) {
        let (subtask, listID) = state.locateTask(id, lastListID: editor.listID)
        guard let subtask else { return }
        let pane = state.detachedPane(listID: listID)
        Task { await state.toggleTask(subtask, in: pane) }
    }

    /// Takes over what a refresh brought, except in fields being edited.
    private func follow() {
        fitTextSize()
        guard !isClosed else { return }
        let (task, listID) = state.locateTask(editor.original.id, lastListID: editor.listID)
        guard let task else {
            // Deleted: nothing left to edit. Or its settings list was hidden.
            if state.isHiddenSettingsList(listID) { save() }
            isClosed = true
            Task { @MainActor in self.following?.stop(); self.onClose() }
            return
        }
        showDone(task)
        details.showList(of: task, listID: listID, in: state)
        subtasks?.show(of: task, listID: listID)
        notes.makesRoom = subtasks?.needsRoom ?? false
        guard task != editor.original else { return }
        take()
        opened.follow(from: editor.original, to: task)
        editor.follow(task)
        show()
    }

    /// Once the new size is applied.
    private func fitTextSize() {
        let scale = state.windowTextScale
        guard scale != textScale else { return }
        textScale = scale
        Task { @MainActor in
            title.fitLines()
            notes.fitLines()
            subtasks?.fitRows()
        }
    }

    private func take() {
        editor.title = title.text
        editor.notes = notes.text
        editor.dueDate = details.dueDate.date
        editor.deadline = details.deadline.date
    }

    private func show() {
        // Writing the same text again would move the cursor.
        if title.text != editor.title { title.text = editor.title }
        notes.text = editor.notes
        details.dueDate.date = editor.dueDate
        details.deadline.date = editor.deadline
    }
}

extension AppState {
    /// Shows one list without being on screen, for changes to a task that is
    /// open while its list may not be shown any more.
    func detachedPane(listID: String) -> TaskListPane {
        let pane = TaskListPane(id: TaskListPaneID(rawValue: "editor"))
        pane.selectedListId = listID
        pane.tasks = tasks(in: listID)
        return pane
    }
}

extension Questions {
    /// The Mac's words, which say how many subtasks go too.
    static func confirmDelete(title: String, subtaskCount: Int, over parent: Widget) async -> Bool {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let subtasks = switch subtaskCount {
        case 0: ""
        case 1: "Its subtask will be deleted too. "
        default: "Its \(subtaskCount) subtasks will be deleted too. "
        }
        return await confirm(
            title.isEmpty ? "Delete this task?" : "Delete “\(title)”?",
            detail: subtasks + "This can't be undone.", button: "Delete", over: parent
        )
    }
}
