import Adwaita
import CAdwaita

/// The editors that slide over a list, or that fill the column beside it, as on
/// the Mac: a task's, and a subtask's over its parent's. Going back saves.
@MainActor
final class EditorPages {
    private struct Open {
        let page: NavigationPage
        let header: HeaderBar
        let content: ScrolledWindow
        let editor: TaskEditorView
        let task: TaskItem
        let listID: String
    }

    let widget = NavigationView()
    /// In the column a task takes the place of the last one, with no way back.
    private let isColumn: Bool
    private let state: AppState
    private let prepare: @MainActor (Widget) -> Void
    private var open: [Open] = []
    /// Gets the header of every new editor.
    var prepareHeader: @MainActor (HeaderBar) -> Void = { _ in }
    /// The last one closed.
    var onEmpty: @MainActor () -> Void = {}
    private var showsStartButtons = true
    private var showsEndButtons = true

    /// `root` shows while no task is open. `prepare` gets the content of every
    /// new editor, for the text size.
    init(root: Widget, isColumn: Bool, state: AppState, prepare: @escaping @MainActor (Widget) -> Void) {
        self.isColumn = isColumn
        self.state = state
        self.prepare = prepare
        showsStartButtons = !isColumn
        widget.add(NavigationPage(child: root, title: isColumn ? "Task" : "Tasks"))
        widget.onPopped { [weak self] page in self?.popped(page) }
    }

    var hasEditor: Bool { !open.isEmpty }
    var scaledWidgets: [Widget] { open.map(\.content) }

    /// The task on top, to go on with elsewhere.
    var openTask: (task: TaskItem, listID: String)? { open.last.map { ($0.task, $0.listID) } }

    /// Opens a task in place of any other.
    func show(_ task: TaskItem, listID: String) {
        guard !isOpen(task) else { return }
        close()
        push(task, listID: listID)
    }

    func focusTitle() { open.last?.editor.focusTitle() }

    private func isOpen(_ task: TaskItem) -> Bool {
        open.contains { $0.editor.taskID == state.firstID(ofTask: task.id) }
    }

    private func push(_ task: TaskItem, listID: String) {
        guard !isOpen(task) else { return }
        let takesPlace = isColumn && open.isEmpty
        let editor = TaskEditorView(task: task, listID: listID, state: state) { [weak self] in self?.closed(task.id) }
        editor.isPage = !takesPlace
        editor.onOpenSubtask = { [weak self] task, listID in self?.push(task, listID: listID) }
        let scroll = ScrolledWindow(child: editor.embed())
        scroll.setPolicy(horizontal: .never, vertical: .automatic)
        prepare(scroll)
        let header = HeaderBar()
        prepareHeader(header)
        let done = Button(label: "Done").cssClass(.suggestedAction)
        done.tooltipText = "Save and close"
        done.onClicked { [weak editor] in editor?.close() }
        header.packEnd(done)
        let trash = Button(iconName: "user-trash-symbolic").cssClass(.flat)
        trash.tooltipText = "Delete Task"
        trash.setAccessibleLabel("Delete Task")
        trash.onClicked { [weak editor, weak trash] in
            if let trash { editor?.askToDelete(over: trash) }
        }
        header.packEnd(trash)
        let page = NavigationPage(child: ToolbarView(content: scroll, topBar: header), title: isColumn ? "Task" : "Edit Task")
        page.canPop = !takesPlace
        open.append(Open(page: page, header: header, content: scroll, editor: editor, task: task, listID: listID))
        showWindowButtons(start: showsStartButtons, end: showsEndButtons)
        if takesPlace { withoutSlide { widget.push(page) } } else { widget.push(page) }
    }

    private func withoutSlide(_ change: () -> Void) {
        let isAnimated = widget.animateTransitions
        widget.animateTransitions = false
        change()
        widget.animateTransitions = isAnimated
    }

    /// Saves and closes every editor, without a slide.
    func close() {
        guard hasEditor else { return }
        withoutSlide { while !open.isEmpty { closeTop() } }
    }

    private func closeTop() {
        guard let last = open.last else { return }
        last.editor.close()
        // An editor whose task was deleted is done already, and says so later.
        closed(last.task.id)
    }

    func save() { open.forEach { $0.editor.save() } }

    /// The editor is done: by Return, Delete, or because the task is gone.
    private func closed(_ taskID: String) {
        guard let index = open.firstIndex(where: { $0.task.id == taskID }) else { return }
        // A subtask's editor over it goes too.
        while open.count > index + 1 { closeTop() }
        let last = open.removeLast()
        defer { if open.isEmpty { onEmpty() } }
        guard widget.visiblePage?.widgetPointer == last.page.widgetPointer else { return }
        if isColumn, open.isEmpty { withoutSlide { _ = widget.pop() } } else { _ = widget.pop() }
    }

    /// The person went back.
    private func popped(_ page: NavigationPage) {
        guard let last = open.last, last.page.widgetPointer == page.widgetPointer else { return }
        last.editor.close()
    }

    func showWindowButtons(start: Bool, end: Bool) {
        (showsStartButtons, showsEndButtons) = (start, end)
        for page in open { page.header.showWindowButtons(start: start, end: end) }
    }
}
