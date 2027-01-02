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
    /// The notes in full, for when their preview is cut off.
    let notesTooltip: String?
    let date: String?
    let dateTone: TaskRowDateLabel.Tone
    /// Nil without a deadline.
    let flagTone: TaskRowDateLabel.Tone?
    let dateDescription: String?
    let showsDeadline: Bool
    let isDone: Bool
    let isIndented: Bool
    let isPending: Bool
    /// In a saved view: the task's list, and its account when there are several.
    let tag: String?
    /// Of the account that the tag names.
    let tagIcon: String?
    let tagColor: String?
    let accountIcon: String?
    let accountColor: String?
    /// Whether the row starts after its parent's icon, which speaks for both.
    let isPastIcon: Bool
    /// Nil for a row without subtasks to fold.
    let isFolded: Bool?

    @MainActor
    init(entry: TaskListTaskEntry, state: AppState, pane: TaskListPane, isParent: Bool, showsNotes: Bool, showsDate: Bool = true) {
        let task = entry.task
        // Stays the same when Google gives a new task its real ID.
        id = state.firstID(ofTask: task.id)
        title = task.title.isEmpty ? "(No title)" : task.title
        let linked = NotesMarkup.linked(title)
        titleMarkup = task.isCompleted ? "<s>\(linked)</s>" : linked
        notesMarkup = if !showsNotes || !state.notesPreviewEnabled {
            nil
        } else if state.markdownNotesEnabled {
            task.notes.flatMap(NotesMarkup.preview)
        } else {
            taskNotesPreview(for: task).map(PangoMarkup.escape)
        }
        notesTooltip = notesMarkup == nil ? nil : task.notes.map(Self.tooltip)
        // A deadline is news also under the heading of the day.
        let label = TaskRowDateLabel(task: task).flatMap { showsDate || $0.flagTone != nil ? $0 : nil }
        date = label?.text
        dateTone = task.isCompleted ? .normal : label?.tone ?? .normal
        flagTone = label?.flagTone
        dateDescription = label?.fullDescription
        showsDeadline = label?.showsDeadline ?? false
        isDone = task.isCompleted
        isIndented = entry.indentLevel > 0
        tag = entry.listTag
        let tagAccount = tag == nil ? nil : state.tagAccount(for: task, in: pane)
        tagIcon = tagAccount?.iconName
        tagColor = tagAccount?.colorHex
        accountIcon = entry.account?.iconName
        accountColor = entry.account?.colorHex
        isPastIcon = entry.account == nil && state.rowAccount(for: task, in: pane) != nil
        isPending = state.isPending(taskID: task.id)
        isFolded = isParent ? pane.collapsedTaskIDs.contains(task.id) : nil
    }

    /// Long notes are cut: a tooltip taller than the screen can't be read.
    static func tooltip(_ notes: String) -> String {
        let limit = 800
        let notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        return notes.count > limit ? notes.prefix(limit).trimmingCharacters(in: .whitespacesAndNewlines) + "…" : notes
    }
}

/// One row, laid out as on the Mac: fold arrow, account, circle, then the
/// title, list and date on one line with the notes below it. Kept while its
/// task changes, so the keyboard focus stays.
@MainActor
final class TaskRowWidget {
    /// The Mac's circles: 18 points beside a 13 point title, 16 for a subtask
    /// and 14 in a tiny window, in the color of secondary text.
    static let styles = """
        .task-check check { min-width: 1.4em; min-height: 1.4em; padding: 0; -gtk-icon-size: 1em; }
        .task-check.subtask check { min-width: 1.24em; min-height: 1.24em; -gtk-icon-size: 0.9em; }
        .task-check.tiny check { min-width: 1.1em; min-height: 1.1em; -gtk-icon-size: 0.8em; }
        .task-check check:not(:checked) { box-shadow: inset 0 0 0 1.5px alpha(currentColor, 0.55); }
        .task-check check:not(:checked):hover { box-shadow: inset 0 0 0 1.5px alpha(currentColor, 0.8); }
        .completed-subtasks { min-height: 0; padding: 3px 8px 3px 4px; font-weight: normal; }
        .subtask-field { min-height: 1.8em; padding: 0 8px; }
        """

    /// An account's icon with the space after it.
    static let iconWidth = 20

    let row = SlidingRow()
    var widget: ListBoxRow { row.widget }
    private(set) var model: TaskRowModel?
    private let grid = Grid()
    private let fold = Button(iconName: "pan-down-symbolic").cssClass(.flat).valign(.center)
    private let check = CheckButton().cssClass(.selectionMode).valign(.center)
    private let title = Label("").valign(.center)
    private let notes = Label("").cssClass(.caption)
    private let pending = Image(icon: .custom("emblem-synchronizing-symbolic")).cssClass(.dimLabel)
    private let flag = TaskRowWidget.makeDrawing(width: 10, height: 12) { context in
        context.rectangle(x: 1, y: 1, width: 1.2, height: 11)
        context.rectangle(x: 2, y: 1, width: 7, height: 5.5)
    }
    private let date = Label("").cssClass(.caption).valign(.center)
    /// Stands for the date in a tiny window.
    private let dot = TaskRowWidget.makeDrawing(width: 7, height: 7) { context in
        context.arc(centerX: 3.5, centerY: 3.5, radius: 3.5, startAngle: 0, endAngle: 2 * .pi)
    }
    private let tag = Label("").cssClass(.caption).cssClass(.dimLabel).valign(.center)
    private let tagBadge = AccountBadge(iconName: nil, colorHex: nil, size: 12)
    private let tagBox = Box(orientation: .horizontal, spacing: 4)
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
        check.addCSSClass("task-check")
        title.xalign = 0
        notes.xalign = 0
        // Also for one line: rows keep their old height when it changes later.
        notes.wrap = true
        notes.pangoWrapMode = PANGO_WRAP_WORD_CHAR
        tag.ellipsize = .end
        tagBox.appendAll([tagBadge.widget, tag])
        let line = TaskTitleLine.make(title: title, tag: tagBox, others: [flag, dot, date, pending]).hexpand()
        badge.widget.marginEnd = 4
        check.marginEnd = 8
        for (column, item) in [fold, badge.widget, check, line].enumerated() {
            grid.attach(item, column: column, row: 0)
        }
        grid.attach(notes, column: 3, row: 1)
        grid.marginEnd = 10
        row.child = grid

        check.onToggled { [weak self] in
            guard let self, !isUpdating else { return }
            onToggle()
        }
        fold.onClicked(onFold)
        let pointer = EventControllerMotion()
        pointer.onEnter { [weak self] _, _ in self?.explainCutOffText() }
        widget.addController(pointer)
        let open = GestureClick()
        open.button = 1
        open.onReleased { [weak open] count, _, _ in
            guard let open, count == 1, !Keyboard.isExtendingSelection(open) else { return }
            onClick()
        }
        widget.addController(open)
        let click = GestureClick()
        click.button = 3
        click.onPressed { [weak widget = row.widget] _, x, y in
            guard let widget else { return }
            onMenu(widget, Int(x), Int(y))
        }
        widget.addController(click)
    }

    func update(_ model: TaskRowModel, layout: TaskRowLayout) {
        isUpdating = true
        defer { isUpdating = false }
        let isTiny = layout.isTiny
        if layout != self.layout {
            self.layout = layout
            notes.lines = max(layout.notesLines, 1)
        }
        check.setClass("tiny", isTiny)
        check.setClass("subtask", model.isIndented)
        grid.marginTop = isTiny ? 1 : 5
        grid.marginBottom = isTiny ? 1 : 5
        grid.marginStart = (model.isIndented ? 24 : 4) + (model.isPastIcon ? Self.iconWidth : 0)
        date.visible = model.date != nil && !isTiny
        dot.visible = model.date != nil && !model.showsDeadline && isTiny
        guard model != self.model else { return }
        self.model = model

        title.markup = model.titleMarkup
        dragSource?.setTextContent(model.title)
        tagBox.visible = model.tag != nil
        tagBadge.widget.visible = model.tagColor != nil
        tagBadge.show(iconName: model.tagIcon, colorHex: model.tagColor)
        tag.text = model.tag ?? ""
        tag.tooltipText = model.tag
        badge.widget.visible = model.accountColor != nil
        if model.accountColor != nil { badge.show(iconName: model.accountIcon, colorHex: model.accountColor) }
        set(title, .dimLabel, model.isDone)
        notes.visible = model.notesMarkup != nil
        notes.markup = model.notesMarkup ?? ""
        notes.opacity = model.isDone ? 0.4 : 0.55
        check.active = model.isDone
        check.setAccessibleLabel(model.isDone ? "Completed: \(model.title)" : "Complete \(model.title)")
        pending.visible = model.isPending
        // Its place stays, so all circles line up.
        fold.sensitive = model.isFolded != nil
        fold.opacity = model.isFolded == nil ? 0 : 1
        fold.iconName = model.isFolded == true ? "pan-end-symbolic" : "pan-down-symbolic"
        fold.setAccessibleLabel(model.isFolded == true ? "Show subtasks" : "Hide subtasks")
        date.text = model.date ?? ""
        date.tooltipText = model.dateDescription
        apply(model.dateTone, to: date)
        dot.tooltipText = model.dateDescription ?? model.date.map { "Scheduled \($0)" }
        apply(model.dateTone, to: dot)
        flag.visible = model.flagTone != nil
        flag.tooltipText = model.dateDescription
        apply(model.flagTone ?? .normal, to: flag)
    }

    /// A title or notes without room for all of it show it in full under the
    /// pointer.
    private func explainCutOffText() {
        title.tooltipText = title.isCutOff ? model?.title : nil
        notes.tooltipText = notes.isCutOff ? model?.notesTooltip : nil
    }

    /// Drawn in the text's color: not every desktop has a font with a flag.
    private static func makeDrawing(
        width: Int, height: Int, _ shape: @escaping @MainActor (CairoContext) -> Void
    ) -> DrawingArea {
        let area = DrawingArea()
        area.contentWidth = width
        area.contentHeight = height
        _ = area.valign(.center)
        area.setDrawFunc { [weak area] context, _, _ in
            guard let area else { return }
            var color = GdkRGBA()
            gtk_widget_get_color(area.widgetPointer, &color)
            context.setSourceRGB(Double(color.red), Double(color.green), Double(color.blue))
            shape(context)
            context.fill()
        }
        return area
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

private extension Label {
    var isCutOff: Bool {
        gtk_label_get_layout(opaquePointer).map { pango_layout_is_ellipsized($0) != 0 } ?? false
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
