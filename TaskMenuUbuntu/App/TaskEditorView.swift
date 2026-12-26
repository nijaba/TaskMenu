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
    private let notes = TextView()
    private let newSubtask = Entry(placeholder: "Add a subtask")
    private lazy var dueDate = DateButton(name: "Scheduled") {}
    private lazy var deadline = DateButton(name: "Deadline") {}
    private var following: Observing?
    private var closePresentation: @MainActor () -> Void = {}
    private var isClosed = false

    init(task: TaskItem, listID: String, state: AppState, onClose: @escaping @MainActor () -> Void) {
        self.state = state
        self.onClose = onClose
        editor = TaskEditor(task: task, listID: listID)
    }

    /// In the window where it fits, else in a window of its own.
    func present(over parent: ApplicationWindow, inOwnWindow: Bool) {
        show()
        let content = ToolbarView(content: makeContent(), topBar: HeaderBar(title: "Edit Task"))
        if inOwnWindow {
            let window = Adwaita.Window()
            window.title = "Edit Task"
            window.setDefaultSize(width: 380, height: 420)
            window.transientFor = parent
            window.content = content
            closePresentation = { [weak window] in window?.close() }
            window.addKeyboardShortcut(key: .escape) { [weak window] in
                window?.close()
                return true
            }
            window.onCloseRequest { [weak self] in
                self?.finish()
                return false
            }
            window.present()
        } else {
            let dialog = Adwaita.Dialog()
            dialog.title = "Edit Task"
            dialog.contentWidth = 420
            dialog.contentHeight = 440
            dialog.child = content
            closePresentation = { [weak dialog] in _ = dialog?.close() }
            dialog.onClosed { [weak self] in self?.finish() }
            dialog.present(parent)
        }
        following = Observing { [weak self] in self?.follow() }
    }

    func close() { closePresentation() }

    /// Keeps what is typed, also while it stays open.
    func save() {
        guard !isClosed else { return }
        take()
        editor.save(in: state)
        addSubtask()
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
        close()
        onClose()
        if let task { Task { await state.deleteTask(task) } }
    }

    private func makeContent() -> Widget {
        notes.wrapMode = .wordChar
        notes.leftMargin = 10
        notes.rightMargin = 10
        notes.topMargin = 8
        notes.bottomMargin = 8
        // Tab goes on to the next field.
        notes.acceptsTab = false
        notes.setAccessibleLabel("Notes")
        title.setAccessibleLabel("Title")
        title.onActivate { [weak self] in self?.close() }
        newSubtask.onActivate { [weak self] in self?.addSubtask() }
        deadline.firstDate = { [weak self] in TaskDetailDeadline.defaultDate(dueDate: self?.dueDate.date) }

        let notesFrame = ScrolledWindow(child: notes).vexpand().cssClass(.card)
        notesFrame.minContentHeight = 60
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
        buttons.appendAll([delete, done])

        let box = Box(orientation: .vertical, spacing: 10).margins(12)
        box.appendAll([title, notesFrame, dates])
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
        guard !isClosed,
              let task = state.locateTask(editor.original.id, lastListID: editor.listID).task,
              task != editor.original
        else { return }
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
        if notes.text != editor.notes { notes.text = editor.notes }
        dueDate.date = editor.dueDate
        deadline.date = editor.deadline
    }
}

extension Questions {
    static func confirmDelete(title: String, over parent: Widget) async -> Bool {
        await confirm("Delete “\(title)”?", detail: "Its subtasks go with it. This can't be undone.", button: "Delete", over: parent)
    }
}
