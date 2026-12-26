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

        @MainActor var widget: ListBoxRow {
            switch self {
            case .task(let row): row.widget
            case .completedSubtasks(let row): row.widget
            }
        }
    }

    private var rows: [String: Row] = [:]
    /// Every row, in order; `taskIDs` leaves out those that are no tasks.
    private(set) var shownIDs: [String] = []
    private(set) var taskIDs: [String] = []
    private var isUpdating = false
    private var marked: (id: String, style: String)?

    init(actions: Actions) {
        self.actions = actions
        list.selectionMode = .multiple
        list.addCSSClass("task-list")
        // A click only selects; the rows say when one was clicked.
        list.activateOnSingleClick = false
        list.onRowActivated { [weak self] row in
            guard let self, shownIDs.indices.contains(row.index) else { return }
            actions.open(shownIDs[row.index])
        }
        list.onSignal("selected-rows-changed") { [weak self] in
            guard let self, !isUpdating else { return }
            actions.selectionChanged(self)
        }
    }

    func show(_ models: [ListRowModel], layout: TaskRowLayout, selected: Set<String>) {
        isUpdating = true
        defer { isUpdating = false }
        let focused = shownIDs.firstIndex { rows[$0]?.widget.containsFocus == true }
        let focusedID = focused.map { shownIDs[$0] }
        var lostFocus = false

        let ids = models.map(\.id)
        let kept = Set(ids)
        for id in shownIDs where !kept.contains(id) {
            if id == focusedID { lostFocus = true }
            if let row = rows.removeValue(forKey: id) { list.remove(row.widget) }
        }
        shownIDs.removeAll { !kept.contains($0) }
        for (index, model) in models.enumerated() {
            let row = rows[model.id] ?? makeRow(for: model)
            rows[model.id] = row
            if index >= shownIDs.count || shownIDs[index] != model.id {
                if let old = shownIDs.firstIndex(of: model.id) {
                    if model.id == focusedID { lostFocus = true }
                    shownIDs.remove(at: old)
                    list.remove(row.widget)
                }
                shownIDs.insert(model.id, at: index)
                list.insert(row.widget, position: index)
            }
            switch (row, model) {
            case let (.task(row), .task(model)): row.update(model, layout: layout)
            case let (.completedSubtasks(row), .completedSubtasks(_, count, isOpen)): row.update(count: count, isOpen: isOpen)
            default: break
            }
        }
        taskIDs = models.filter(\.isTask).map(\.id)
        list.visible = !models.isEmpty
        list.setMargins(layout.isTiny ? 0 : 6)
        select(selected)

        guard lostFocus, let focused, !shownIDs.isEmpty else { return }
        // A moved row keeps the focus, a row that went passes it on.
        let id = focusedID.flatMap { rows[$0] == nil ? nil : $0 } ?? shownIDs[min(focused, shownIDs.count - 1)]
        _ = rows[id]?.widget.grabFocus()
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

    /// How many tasks are above a place among the rows.
    func taskIndex(atRow index: Int) -> Int {
        let tasks = Set(taskIDs)
        return shownIDs.prefix(index).count { tasks.contains($0) }
    }

    /// The place among the rows, 0 for above the first, that `y` of this
    /// list points at.
    func dropIndex(atY y: Double) -> Int {
        guard let row = gtk_list_box_get_row_at_y(list.opaquePointer, Int32(y)) else {
            return y <= 0 ? 0 : shownIDs.count
        }
        let index = Int(gtk_list_box_row_get_index(row))
        guard shownIDs.indices.contains(index), let widget = rows[shownIDs[index]]?.widget else { return index }
        let middle = widget.offset(in: list).y + Double(widget.height) / 2
        return y < middle ? index : index + 1
    }

    /// Draws the line where the task would go; nil takes it away.
    func markDrop(at index: Int?) {
        let mark: (id: String, style: String)? = index.flatMap { index in
            if shownIDs.indices.contains(index) { return (shownIDs[index], "drop-above") }
            return shownIDs.last.map { ($0, "drop-below") }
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
        }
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
