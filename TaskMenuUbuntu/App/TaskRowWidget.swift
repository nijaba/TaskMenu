import Adwaita
import Foundation

/// What one row shows.
struct TaskRowModel: Equatable {
    let id: String
    let title: String
    /// Pango markup: the title with its links, and the notes' preview.
    let titleMarkup: String
    let notesMarkup: String?
    let date: String?
    let dateTone: TaskRowDateLabel.Tone
    /// Nil without a deadline.
    let flagTone: TaskRowDateLabel.Tone?
    let dateDescription: String?
    let isDone: Bool
    let isIndented: Bool
    let isPending: Bool
    /// Nil for a row without subtasks to fold.
    let isFolded: Bool?

    @MainActor
    init(entry: TaskListTaskEntry, state: AppState, pane: TaskListPane, isParent: Bool, showsNotes: Bool) {
        let task = entry.task
        // Stays the same when Google gives a new task its real ID.
        id = state.firstID(ofTask: task.id)
        title = task.title.isEmpty ? "(No title)" : task.title
        titleMarkup = NotesMarkup.linked(title)
        notesMarkup = if !showsNotes || !state.notesPreviewEnabled {
            nil
        } else if state.markdownNotesEnabled {
            task.notes.flatMap(NotesMarkup.preview)
        } else {
            taskNotesPreview(for: task).map(PangoMarkup.escape)
        }
        let label = TaskRowDateLabel(task: task)
        date = label?.text
        dateTone = task.isCompleted ? .normal : label?.tone ?? .normal
        flagTone = label?.flagTone
        dateDescription = label?.fullDescription
        isDone = task.isCompleted
        isIndented = entry.indentLevel > 0
        isPending = state.isPending(taskID: task.id)
        isFolded = isParent ? pane.collapsedTaskIDs.contains(task.id) : nil
    }
}

/// One row: fold arrow, circle, title over notes, date. Kept while its task
/// changes, so the keyboard focus stays.
@MainActor
final class TaskRowWidget {
    let widget = ListBoxRow()
    private(set) var model: TaskRowModel?
    private let line = Box(orientation: .horizontal, spacing: 8)
    private let fold = Button(iconName: "pan-down-symbolic").cssClass(.flat).valign(.center)
    private let check = CheckButton().cssClass(.selectionMode).valign(.center)
    private let title = Label("").halign(.start)
    private let notes = Label("").halign(.start).cssClass(.caption).cssClass(.dimLabel)
    private let pending = Image(icon: .custom("emblem-synchronizing-symbolic")).cssClass(.dimLabel)
    private let flag = Label("⚑").cssClass(.caption)
    private let date = Label("").cssClass(.caption)
    private var isUpdating = false

    init(
        onToggle: @escaping @MainActor () -> Void,
        onFold: @escaping @MainActor () -> Void,
        onMenu: @escaping @MainActor (Widget, Int, Int) -> Void
    ) {
        title.ellipsize = .end
        notes.ellipsize = .end
        pending.tooltipText = PendingEditPresentation.pendingMarkerLabel
        fold.addCSSClass("fold")
        let text = Box(orientation: .vertical).valign(.center).hexpand()
        text.appendAll([title, notes])
        line.appendAll([fold, check, text, pending, flag, date])
        line.marginEnd = 10
        widget.child = line

        check.onToggled { [weak self] in
            guard let self, !isUpdating else { return }
            onToggle()
        }
        fold.onClicked(onFold)
        let click = GestureClick()
        click.button = 3
        click.onPressed { [weak widget] _, x, y in
            guard let widget else { return }
            onMenu(widget, Int(x), Int(y))
        }
        widget.addController(click)
    }

    func update(_ model: TaskRowModel, isTiny: Bool) {
        isUpdating = true
        defer { isUpdating = false }
        line.marginTop = isTiny ? 1 : 6
        line.marginBottom = isTiny ? 1 : 6
        // A subtask starts right of its parent's circle, which follows the arrow.
        line.marginStart = model.isIndented ? (isTiny ? 48 : 62) : 10
        guard model != self.model else { return }
        self.model = model

        title.markup = model.titleMarkup
        set(title, .dimLabel, model.isDone)
        notes.visible = model.notesMarkup != nil
        notes.markup = model.notesMarkup ?? ""
        check.active = model.isDone
        check.setAccessibleLabel(model.isDone ? "Completed: \(model.title)" : "Complete \(model.title)")
        pending.visible = model.isPending
        fold.visible = model.isFolded != nil
        fold.iconName = model.isFolded == true ? "pan-end-symbolic" : "pan-down-symbolic"
        fold.setAccessibleLabel(model.isFolded == true ? "Show subtasks" : "Hide subtasks")
        date.visible = model.date != nil
        date.text = model.date ?? ""
        date.tooltipText = model.dateDescription
        apply(model.dateTone, to: date)
        flag.visible = model.flagTone != nil
        flag.tooltipText = model.dateDescription
        apply(model.flagTone ?? .normal, to: flag)
    }

    private func apply(_ tone: TaskRowDateLabel.Tone, to label: Label) {
        set(label, .dimLabel, tone == .normal)
        set(label, .accent, tone == .dueToday)
        set(label, .warning, tone == .deadlineSoon)
        set(label, .error, tone == .overdue)
    }

    private func set(_ widget: Widget, _ style: CSSClass, _ isOn: Bool) {
        if isOn { widget.addCSSClass(style) } else { widget.removeCSSClass(style) }
    }
}
