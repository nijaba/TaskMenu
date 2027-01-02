import Adwaita
import CAdwaita
import Foundation

/// The open task's subtasks, as on the Mac: a field for a new one, then each
/// with its circle, done ones last. A click on one opens its own editor.
@MainActor
final class EditorSubtasks {
    private struct Model: Equatable {
        let id: String
        let title: String
        let isDone: Bool
    }

    @MainActor
    private final class Row {
        let widget = ListBoxRow()
        let check = CheckButton().cssClass(.selectionMode).valign(.center)
        private let title = Label("").halign(.start).hexpand()
        private var model: Model?
        private(set) var isUpdating = false

        init() {
            check.addCSSClass("task-check")
            check.addCSSClass("subtask")
            title.ellipsize = .end
            title.xalign = 0
            let line = Box(orientation: .horizontal, spacing: 8)
            line.setMargins(5)
            line.appendAll([check, title, Image(icon: .goNext).cssClass(.dimLabel)])
            widget.child = line
        }

        func show(_ model: Model) {
            guard model != self.model else { return }
            self.model = model
            isUpdating = true
            defer { isUpdating = false }
            let name = model.title.isEmpty ? "(No title)" : model.title
            let text = PangoMarkup.escape(name)
            title.markup = model.isDone ? "<s>\(text)</s>" : text
            title.tooltipText = name
            if model.isDone { title.addCSSClass(.dimLabel) } else { title.removeCSSClass(.dimLabel) }
            check.active = model.isDone
            check.setAccessibleLabel(model.isDone ? "Completed: \(name)" : "Complete \(name)")
            widget.setAccessibleLabel("Edit subtask \(name)")
        }
    }

    /// Rows that stay in view when there is little height, and scroll there.
    private static let fewestRows = 2
    /// Rows that show once the notes are opened.
    private static let rowsBesideNotes = 5

    let widget = Box(orientation: .vertical, spacing: 6)
    private let state: AppState
    private let newSubtask = Entry(placeholder: "Add subtask")
    private let list = ListBox()
    private let scroll = ScrolledWindow()
    private var rows: [String: Row] = [:]
    private var shownIDs: [String] = []
    /// Opened notes take the room; the rows past the first scroll.
    var leavesRoom = false { didSet { if leavesRoom != oldValue { fitRows() } } }
    /// More of them than show beside opened notes.
    var needsRoom: Bool { shownIDs.count > Self.rowsBesideNotes }
    private let onAdd: @MainActor (_ title: String) -> Void
    private let onOpen: @MainActor (_ id: String) -> Void
    private let onToggle: @MainActor (_ id: String) -> Void

    init(
        state: AppState,
        onAdd: @escaping @MainActor (_ title: String) -> Void,
        onOpen: @escaping @MainActor (_ id: String) -> Void,
        onToggle: @escaping @MainActor (_ id: String) -> Void
    ) {
        self.state = state
        self.onAdd = onAdd
        self.onOpen = onOpen
        self.onToggle = onToggle
        newSubtask.setIcon(position: GTK_ENTRY_ICON_PRIMARY, iconName: "list-add-symbolic")
        newSubtask.setIconActivatable(position: GTK_ENTRY_ICON_PRIMARY, activatable: false)
        newSubtask.onActivate { [weak self] in self?.add() }
        list.selectionMode = .none
        list.addCSSClass("task-list")
        list.setAccessibleLabel("Subtasks")
        list.onRowActivated { [weak self] row in
            guard let self, shownIDs.indices.contains(row.index) else { return }
            self.onOpen(shownIDs[row.index])
        }
        scroll.child = list
        scroll.visible = false
        scroll.setPolicy(horizontal: .never, vertical: .automatic)
        scroll.propagateNaturalHeight = true
        widget.appendAll([
            Label("Subtasks").halign(.start).cssClass(.captionHeading).cssClass(.dimLabel), newSubtask, scroll,
        ])
        widget.onMap { [weak self] in self?.fitRows() }
    }

    var isTyping: Bool { !newSubtask.text.allSatisfy(\.isWhitespace) }

    /// Adds what is typed. The field stays ready for the next one.
    func add() {
        let title = newSubtask.text
        newSubtask.text = ""
        onAdd(title)
    }

    /// The subtasks of `task`, which `state` has in `listID`.
    func show(of task: TaskItem, listID: String) {
        // Google takes no subtask under a completed task.
        newSubtask.visible = !task.isCompleted
        let subtasks = subtasksWithCompletedLast(
            tasksSortedByGooglePosition(state.tasks(in: listID).filter { $0.parent == task.id })
        )
        // An ID stays the same when Google gives a new task its real one.
        let models = subtasks.map { Model(id: state.firstID(ofTask: $0.id), title: $0.title, isDone: $0.isCompleted) }
        let ids = models.map(\.id)
        for model in models {
            let row = rows[model.id] ?? makeRow(model.id)
            rows[model.id] = row
            row.show(model)
        }
        widget.visible = !task.isCompleted || !ids.isEmpty
        guard ids != shownIDs else { return }
        let focused = shownIDs.first { rows[$0]?.widget.containsFocus == true }
        for id in shownIDs { if let row = rows[id] { list.remove(row.widget) } }
        rows = rows.filter { ids.contains($0.key) }
        for id in ids { if let row = rows[id] { list.append(row.widget) } }
        shownIDs = ids
        scroll.visible = !ids.isEmpty
        fitRows()
        if let focused, let row = rows[focused] { _ = row.widget.grabFocus() }
    }

    /// Again after a change of the text size.
    func fitRows() {
        guard let row = shownIDs.first.flatMap({ rows[$0] }) else { return }
        var height: CInt = 0
        gtk_widget_measure(row.widget.widgetPointer, GTK_ORIENTATION_VERTICAL, -1, nil, &height, nil, nil)
        let all = height * CInt(leavesRoom ? min(shownIDs.count, Self.rowsBesideNotes) : shownIDs.count)
        scroll.setContentHeight(min(all, height * CInt(Self.fewestRows))...max(all, 1))
    }

    private func makeRow(_ id: String) -> Row {
        let row = Row()
        row.check.onToggled { [weak self, weak row] in
            guard let self, let row, !row.isUpdating else { return }
            onToggle(id)
        }
        row.widget.addKeyboardShortcut("space") { [weak row] in
            guard let row else { return false }
            row.check.active.toggle()
            return true
        }
        return row
    }
}
