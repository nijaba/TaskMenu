import Adwaita
import CAdwaita
import Foundation

/// The rows of one section, in a `ListBox`. Changes only the rows that differ
/// from the ones shown.
@MainActor
final class TaskSectionView {
    struct Actions {
        /// A plain click on a row.
        let click: @MainActor (_ id: String) -> Void
        /// Return, or a double click.
        let open: @MainActor (_ id: String) -> Void
        /// `clicked`: with the mouse. Ctrl and Shift add to the selection.
        let selectionChanged: @MainActor (TaskSectionView) -> Void
        let toggle: @MainActor (_ id: String) -> Void
        let fold: @MainActor (_ id: String) -> Void
        /// The line over a task's completed subtasks, by its row's ID.
        let toggleCompleted: @MainActor (_ rowID: String) -> Void
        let showOlder: @MainActor () -> Void
        /// The field for new subtasks: whether its text was taken.
        let addSubtask: @MainActor (_ title: String) async -> Bool
        let closeSubtaskField: @MainActor () -> Void
        /// What is typed there, also while a search hides the field.
        let typedSubtask: @MainActor () -> String
        let typeSubtask: @MainActor (String) -> Void
        let menu: @MainActor (_ id: String, Widget, _ x: Int, _ y: Int) -> Void
        /// Keys on the row with the focus. False when it has no use for the key.
        let key: @MainActor (_ id: String, RowKey) -> Bool
        let dragBegan: @MainActor (_ id: String) -> Void
        let dragEnded: @MainActor () -> Void
    }

    enum RowKey: String, CaseIterable {
        case toggle = "space"
        case delete = "Delete"
        case moveUp = "<Alt>Up"
        case moveDown = "<Alt>Down"
        case moveToTop = "<Alt>Home"
        case moveToBottom = "<Alt>End"
        case indent = "<Alt>Right"
        case outdent = "<Alt>Left"
        case menu = "<Shift>F10"
    }

    let list = ListBox()
    private let actions: Actions
    private enum Row {
        case task(TaskRowWidget)
        case completedSubtasks(CompletedSubtasksRow)
        case newSubtask(SubtaskField)
        case heading(HeadingRow)
        case showOlder(SlidingRow)

        @MainActor var row: SlidingRow {
            switch self {
            case .task(let row): row.row
            case .completedSubtasks(let row): row.row
            case .newSubtask(let field): field.row
            case .heading(let heading): heading.row
            case .showOlder(let row): row
            }
        }

        @MainActor var widget: ListBoxRow { row.widget }
    }

    private var rows: [String: Row] = [:]
    /// Every row, in order; `taskIDs` leaves out those that are no tasks.
    private(set) var shownIDs: [String] = []
    private(set) var taskIDs: [String] = []
    /// Rows still sliding out of the list.
    private var leavingCount = 0
    /// More changes than this at once are another list rather than an edit.
    private static let mostSliding = 40
    private var isUpdating = false
    private var marked: (id: String, style: String)?

    init(actions: Actions) {
        self.actions = actions
        list.selectionMode = .multiple
        list.addCSSClass("task-list")
        // A click only selects; the rows say when one was clicked.
        list.activateOnSingleClick = false
        list.onRowActivated { [weak self] row in
            guard let self, let id = shownIDs.first(where: { rows[$0]?.widget.index == row.index }) else { return }
            actions.open(id)
        }
        list.onSignal("selected-rows-changed") { [weak self] in
            guard let self, !isUpdating else { return }
            actions.selectionChanged(self)
        }
    }

    /// `isAnimated`: rows that come, go or move slide.
    func show(_ models: [ListRowModel], layout: TaskRowLayout, selected: Set<String>, isAnimated: Bool = false) {
        isUpdating = true
        defer { isUpdating = false }
        let focused = shownIDs.firstIndex { rows[$0]?.widget.containsFocus == true }
        let focusedID = focused.map { shownIDs[$0] }
        // The field for subtasks gives it back to its task, above it.
        let isInField = if case .newSubtask = focusedID.flatMap({ rows[$0] }) { true } else { false }

        let ids = models.map(\.id)
        let changes = ids.difference(from: shownIDs)
        let slides = isAnimated && changes.count <= Self.mostSliding
        let kept = Set(ids)
        var lostFocus = false
        var removed: Set<String> = []
        for case let .remove(_, id, _) in changes.removals {
            removed.insert(id)
            guard let row = rows[id]?.row else { continue }
            if id == focusedID { lostFocus = true }
            if kept.contains(id) {
                takeOut(row, slides: slides)
            } else {
                rows[id] = nil
                if slides { slideOut(row) } else { list.remove(row.widget) }
            }
        }
        shownIDs.removeAll { removed.contains($0) }
        for case let .insert(index, id, _) in changes.insertions {
            let row = rows[id] ?? makeRow(for: models[index])
            rows[id] = row
            // Rows on their way out are in the list too, so by the next row.
            let position = shownIDs.indices.contains(index) ? rows[shownIDs[index]]?.widget.index : nil
            shownIDs.insert(id, at: index)
            if slides { row.row.close() }
            list.insert(row.widget, position: position ?? -1)
            if slides { row.row.open() }
        }
        for model in models {
            switch (rows[model.id], model) {
            case let (.task(row), .task(model)): row.update(model, layout: layout)
            case let (.completedSubtasks(row), .completedSubtasks(_, count, isOpen, isPastIcon)):
                row.update(count: count, isOpen: isOpen, isPastIcon: isPastIcon)
            case let (.newSubtask(field), .newSubtask(_, isPastIcon)): field.update(isPastIcon: isPastIcon)
            case let (.heading(row), .heading(_, title, icon, color)): row.update(title, accountIcon: icon, accountColor: color)
            default: break
            }
        }
        taskIDs = models.filter(\.isTask).map(\.id)
        showList()
        list.setMargins(layout.isTiny ? 0 : 6)
        select(selected)

        guard lostFocus, let focused, !shownIDs.isEmpty else { return }
        // A moved row keeps the focus, a row that went passes it on.
        let id = focusedID.flatMap { rows[$0] == nil ? nil : $0 } ?? shownIDs[min(isInField ? max(focused - 1, 0) : focused, shownIDs.count - 1)]
        _ = rows[id]?.widget.grabFocus()
    }

    private func showList() { list.visible = !shownIDs.isEmpty || leavingCount > 0 }

    /// For a row that moves: its old place closes while it opens elsewhere.
    private func takeOut(_ row: SlidingRow, slides: Bool) {
        let (index, height) = (row.widget.index, row.widget.height)
        list.remove(row.widget)
        guard slides else { return }
        let space = SlidingRow(height: height)
        list.insert(space.widget, position: index)
        slideOut(space)
    }

    private func slideOut(_ row: SlidingRow) {
        leavingCount += 1
        row.leave()
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(SlidingRow.duration + 30))
            guard let self else { return }
            list.remove(row.widget)
            leavingCount -= 1
            showList()
        }
    }

    func flash(_ id: String) { rows[id]?.row.flash() }

    func focusSubtaskField() {
        for case .newSubtask(let field) in rows.values { field.focus() }
    }

    // MARK: - Selection

    var selectedIDs: [String] {
        taskIDs.filter { rows[$0]?.widget.isSelected ?? false }
    }

    func select(_ ids: Set<String>) {
        let wasUpdating = isUpdating
        isUpdating = true
        defer { isUpdating = wasUpdating }
        for id in taskIDs {
            guard let widget = rows[id]?.widget else { continue }
            let row = UnsafeMutableRawPointer(widget.widgetPointer).assumingMemoryBound(to: GtkListBoxRow.self)
            let isSelected = widget.isSelected
            if ids.contains(id), !isSelected { gtk_list_box_select_row(list.opaquePointer, row) }
            if !ids.contains(id), isSelected { gtk_list_box_unselect_row(list.opaquePointer, row) }
        }
    }

    func focusFirstRow() -> Bool {
        guard let first = taskIDs.first else { return false }
        return rows[first]?.widget.grabFocus() ?? false
    }

    func widget(of id: String) -> Widget? { rows[id]?.widget }

    // MARK: - Drops

    /// The place that `y` of this list points at: the middle of a row that
    /// `canNest` allows, else above or below it.
    func drop(atY y: Double, canNest: (_ row: Int) -> Bool) -> TaskRowDrop {
        guard let row = gtk_list_box_get_row_at_y(list.opaquePointer, Int32(y)) else {
            return .above(row: y <= 0 ? 0 : shownIDs.count)
        }
        let position = Int(gtk_list_box_row_get_index(row))
        let index = shownIDs.firstIndex { (rows[$0]?.widget.index ?? -1) >= position } ?? shownIDs.count
        guard shownIDs.indices.contains(index), let widget = rows[shownIDs[index]]?.widget, widget.index == position else {
            return .above(row: index)
        }
        let share = (y - widget.offset(in: list).y) / Double(max(widget.height, 1))
        if (0.25...0.75).contains(share), canNest(index) { return .onto(row: index) }
        return .above(row: share < 0.5 ? index : index + 1)
    }

    /// Shows where the task would go: a line between rows, or the row it
    /// goes under. Nil takes it away.
    func markDrop(_ drop: TaskRowDrop?) {
        let mark: (id: String, style: String)? = switch drop {
        case .onto(let index): (shownIDs[index], "drop-onto")
        case .above(let index) where shownIDs.indices.contains(index): (shownIDs[index], "drop-above")
        case .above: shownIDs.last.map { ($0, "drop-below") }
        case nil: nil
        }
        guard mark?.id != marked?.id || mark?.style != marked?.style else { return }
        if let marked { rows[marked.id]?.widget.removeCSSClass(marked.style) }
        if let mark { rows[mark.id]?.widget.addCSSClass(mark.style) }
        marked = mark
    }

    private func makeRow(for model: ListRowModel) -> Row {
        let id = model.id
        return switch model {
        case .task: .task(makeTaskRow(id))
        case .completedSubtasks:
            .completedSubtasks(CompletedSubtasksRow { [actions] in actions.toggleCompleted(id) })
        case .newSubtask:
            .newSubtask(SubtaskField(
                text: actions.typedSubtask(), onType: actions.typeSubtask,
                add: actions.addSubtask, close: actions.closeSubtaskField
            ))
        case .heading: .heading(HeadingRow())
        case .showOlder: .showOlder(makeShowOlderRow())
        }
    }

    private func makeShowOlderRow() -> SlidingRow {
        let button = Button(label: "Show Older").cssClass(.flat).halign(.center)
        button.setAccessibleLabel("Show older tasks")
        button.onClicked(actions.showOlder)
        let row = SlidingRow()
        row.child = button
        row.widget.selectable = false
        row.widget.activatable = false
        return row
    }

    private func makeTaskRow(_ id: String) -> TaskRowWidget {
        let actions = actions
        let row = TaskRowWidget(
            onClick: { actions.click(id) },
            onToggle: { actions.toggle(id) },
            onFold: { actions.fold(id) },
            onMenu: { actions.menu(id, $0, $1, $2) }
        )
        for key in RowKey.allCases {
            row.widget.addKeyboardShortcut(key.rawValue) { actions.key(id, key) }
        }
        row.widget.addKeyboardShortcut("Menu") { actions.key(id, .menu) }
        let drag = DragSource()
        drag.actions = GDK_ACTION_MOVE
        drag.onDragBegin { actions.dragBegan(id) }
        drag.onDragEnd { actions.dragEnded() }
        row.dragSource = drag
        row.widget.addController(drag)
        return row
    }
}

extension GObjectRef {
    /// A signal without arguments that the toolkit has no method for.
    func onSignal(_ name: String, _ handler: @escaping @MainActor () -> Void) {
        final class Handler {
            let run: @MainActor () -> Void
            init(_ run: @escaping @MainActor () -> Void) { self.run = run }
        }
        let callback: @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer) -> Void = { _, data in
            let handler = Unmanaged<Handler>.fromOpaque(data).takeUnretainedValue()
            MainActor.assumeIsolated { handler.run() }
        }
        g_signal_connect_data(
            UnsafeMutableRawPointer(opaquePointer), name, unsafeBitCast(callback, to: GCallback.self),
            Unmanaged.passRetained(Handler(handler)).toOpaque(),
            { data, _ in if let data { Unmanaged<AnyObject>.fromOpaque(data).release() } },
            GConnectFlags(rawValue: 0)
        )
    }
}

extension Widget {
    /// Where the top left corner is in `ancestor`.
    func offset(in ancestor: Widget) -> (x: Double, y: Double) {
        var origin = graphene_point_t(x: 0, y: 0)
        var result = graphene_point_t(x: 0, y: 0)
        guard gtk_widget_compute_point(widgetPointer, ancestor.widgetPointer, &origin, &result) != 0 else { return (0, 0) }
        return (Double(result.x), Double(result.y))
    }

    /// Whether this widget or one inside it has the keyboard focus.
    var containsFocus: Bool {
        guard let root = gtk_widget_get_root(widgetPointer), let focus = gtk_root_get_focus(root) else { return false }
        return focus == widgetPointer || gtk_widget_is_ancestor(focus, widgetPointer) != 0
    }

    func setClass(_ name: String, _ isOn: Bool) {
        if isOn { addCSSClass(name) } else { removeCSSClass(name) }
    }
}
