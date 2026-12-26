import Adwaita
import CAdwaita

/// A list, and the editors that slide over it where there is no column for
/// them, as on the Mac: a task's, and a subtask's over its parent's. Going back
/// saves.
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

    let list: ListPaneView
    let widget = NavigationView()
    private let state: AppState
    private let prepare: @MainActor (Widget) -> Void
    private var open: [Open] = []
    private var showsStartButtons = true
    private var showsEndButtons = true

    /// `prepare` gets the content of every new editor, for the text size.
    init(list: ListPaneView, state: AppState, prepare: @escaping @MainActor (Widget) -> Void) {
        self.list = list
        self.state = state
        self.prepare = prepare
        widget.add(NavigationPage(child: list.widget, title: "Tasks"))
        widget.onPopped { [weak self] page in self?.popped(page) }
    }

    var hasEditor: Bool { !open.isEmpty }
    var scaledWidgets: [Widget] { open.map(\.content) }

    /// The task on top, to go on with elsewhere.
    var openTask: (task: TaskItem, listID: String)? { open.last.map { ($0.task, $0.listID) } }

    /// Opens a task in place of any other.
    func show(_ task: TaskItem, listID: String) {
        close()
        push(task, listID: listID)
    }

    private func push(_ task: TaskItem, listID: String) {
        guard open.last?.editor.taskID != state.firstID(ofTask: task.id) else { return }
        let editor = TaskEditorView(task: task, listID: listID, state: state) { [weak self] in self?.closed(task.id) }
        editor.isPage = true
        editor.onOpenSubtask = { [weak self] task, listID in self?.push(task, listID: listID) }
        let scroll = ScrolledWindow(child: editor.embed())
        scroll.setPolicy(horizontal: .never, vertical: .automatic)
        prepare(scroll)
        let header = HeaderBar()
        let page = NavigationPage(child: ToolbarView(content: scroll, topBar: header), title: "Edit Task")
        open.append(Open(page: page, header: header, content: scroll, editor: editor, task: task, listID: listID))
        showWindowButtons(start: showsStartButtons, end: showsEndButtons)
        widget.push(page)
    }

    /// Saves and closes every editor, without a slide.
    func close() {
        guard hasEditor else { return }
        let isAnimated = widget.animateTransitions
        widget.animateTransitions = false
        while !open.isEmpty { closeTop() }
        widget.animateTransitions = isAnimated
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
        if widget.visiblePage?.widgetPointer == last.page.widgetPointer { _ = widget.pop() }
    }

    /// The person went back.
    private func popped(_ page: NavigationPage) {
        guard let last = open.last, last.page.widgetPointer == page.widgetPointer else { return }
        last.editor.close()
    }

    func showWindowButtons(start: Bool, end: Bool) {
        (showsStartButtons, showsEndButtons) = (start, end)
        list.showWindowButtons(start: start, end: end)
        for page in open {
            adw_header_bar_set_show_start_title_buttons(page.header.opaquePointer, start ? 1 : 0)
            adw_header_bar_set_show_end_title_buttons(page.header.opaquePointer, end ? 1 : 0)
        }
    }
}
