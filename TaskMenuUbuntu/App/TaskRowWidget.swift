import Adwaita
import CAdwaita
import Foundation

/// What the size of the window leaves room for in a row.
struct TaskRowLayout: Equatable {
    var isTiny = false
    var notesLines = 1
}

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
    /// In a saved view: the task's list, and its account when there are several.
    let tag: String?
    let accountIcon: String?
    let accountColor: String?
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
        tag = entry.listTag
        accountIcon = entry.account?.iconName
        accountColor = entry.account?.colorHex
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
    private let notes = Label("").cssClass(.caption).cssClass(.dimLabel)
    private let pending = Image(icon: .custom("emblem-synchronizing-symbolic")).cssClass(.dimLabel)
    private let flag = TaskRowWidget.makeFlag()
    private let date = Label("").cssClass(.caption)
    private let tag = Label("").cssClass(.caption).cssClass(.dimLabel)
    private let place = Box(orientation: .horizontal, spacing: 4)
    private let badge = AccountBadge(iconName: nil, colorHex: nil)
    /// Its text is the task's title, for a drop in another app.
    var dragSource: DragSource?
    private var layout: TaskRowLayout?
    private var isUpdating = false

    init(
        onClick: @escaping @MainActor () -> Void,
        onToggle: @escaping @MainActor () -> Void,
        onFold: @escaping @MainActor () -> Void,
        onMenu: @escaping @MainActor (Widget, Int, Int) -> Void
    ) {
        title.ellipsize = .end
        notes.ellipsize = .end
        pending.tooltipText = PendingEditPresentation.pendingMarkerLabel
        fold.addCSSClass("fold")
        let text = Box(orientation: .vertical).valign(.center).hexpand()
        text.appendAll([title, place, notes])
        notes.xalign = 0
        // Also for one line: rows keep their old height when it changes later.
        notes.wrap = true
        notes.pangoWrapMode = PANGO_WRAP_WORD_CHAR
        tag.ellipsize = .end
        place.appendAll([badge.widget, tag])
        line.appendAll([fold, check, text, pending, flag, date])
        line.marginEnd = 10
        widget.child = line

        check.onToggled { [weak self] in
            guard let self, !isUpdating else { return }
            onToggle()
        }
        fold.onClicked(onFold)
        let open = GestureClick()
        open.button = 1
        open.onReleased { [weak open] count, _, _ in
            guard let open, count == 1, !Keyboard.isExtendingSelection(open) else { return }
            onClick()
        }
        widget.addController(open)
        let click = GestureClick()
        click.button = 3
        click.onPressed { [weak widget] _, x, y in
            guard let widget else { return }
            onMenu(widget, Int(x), Int(y))
        }
        widget.addController(click)
    }

    var rowPointer: UnsafeMutablePointer<GtkListBoxRow> {
        UnsafeMutableRawPointer(widget.widgetPointer).assumingMemoryBound(to: GtkListBoxRow.self)
    }

    var hasFocus: Bool { widget.containsFocus }

    func update(_ model: TaskRowModel, layout: TaskRowLayout) {
        isUpdating = true
        defer { isUpdating = false }
        let isTiny = layout.isTiny
        place.visible = model.tag != nil && !isTiny
        if layout != self.layout {
            self.layout = layout
            notes.lines = max(layout.notesLines, 1)
        }
        line.marginTop = isTiny ? 1 : 6
        line.marginBottom = isTiny ? 1 : 6
        // A subtask starts right of its parent's circle, which follows the arrow.
        line.marginStart = model.isIndented ? (isTiny ? 48 : 62) : 10
        guard model != self.model else { return }
        self.model = model

        title.markup = model.titleMarkup
        dragSource?.setTextContent(model.title)
        tag.text = model.tag ?? ""
        badge.widget.visible = model.accountColor != nil
        if model.accountColor != nil { badge.show(iconName: model.accountIcon, colorHex: model.accountColor) }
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

    /// Drawn in the text's color: not every desktop has a font with a flag.
    private static func makeFlag() -> DrawingArea {
        let flag = DrawingArea()
        flag.contentWidth = 10
        flag.contentHeight = 12
        _ = flag.valign(.center)
        flag.setDrawFunc { [weak flag] context, _, _ in
            guard let flag else { return }
            var color = GdkRGBA()
            gtk_widget_get_color(flag.widgetPointer, &color)
            context.setSourceRGB(Double(color.red), Double(color.green), Double(color.blue))
            context.rectangle(x: 1, y: 1, width: 1.2, height: 11)
            context.rectangle(x: 2, y: 1, width: 7, height: 5.5)
            context.fill()
        }
        return flag
    }

    private func apply(_ tone: TaskRowDateLabel.Tone, to label: Widget) {
        set(label, .dimLabel, tone == .normal)
        set(label, .accent, tone == .dueToday)
        set(label, .warning, tone == .deadlineSoon)
        set(label, .error, tone == .overdue)
    }

    private func set(_ widget: Widget, _ style: CSSClass, _ isOn: Bool) {
        if isOn { widget.addCSSClass(style) } else { widget.removeCSSClass(style) }
    }
}

/// The keys held down with the mouse.
@MainActor
enum Keyboard {
    static func isExtendingSelection(_ controller: GObjectRef) -> Bool {
        let state = gtk_event_controller_get_current_event_state(controller.opaquePointer).rawValue
        return state & (GDK_CONTROL_MASK.rawValue | GDK_SHIFT_MASK.rawValue) != 0
    }

    /// The same, asked of the keyboard itself.
    static var isExtendingSelection: Bool {
        guard let display = gdk_display_get_default(), let seat = gdk_display_get_default_seat(display),
              let keyboard = gdk_seat_get_keyboard(seat)
        else { return false }
        return gdk_device_get_modifier_state(keyboard).rawValue
            & (GDK_CONTROL_MASK.rawValue | GDK_SHIFT_MASK.rawValue) != 0
    }
}
