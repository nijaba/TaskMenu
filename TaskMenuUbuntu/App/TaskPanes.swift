import Adwaita
import CAdwaita
import Foundation

/// The lists and the open task, in the window's panes: `AppState` has their
/// layout and changes it by the same rules as on the Mac. A window too small
/// for all of them shows the list used last. The panel under the icon has one
/// list, or two if that is set and they fit. Where no pane is for the open
/// task, it slides over its list.
@MainActor
final class TaskPanes {
    /// A list with the editors over it, in its frame.
    private final class List {
        let view: ListPaneView
        let pages: EditorPages
        let frame: PaneFrame
        /// Running while the list shows.
        var showing: Observing?

        init(view: ListPaneView, pages: EditorPages, frame: PaneFrame) {
            (self.view, self.pages, self.frame) = (view, pages, frame)
        }
    }

    let widget = Box(orientation: .vertical)
    private let state: AppState
    private unowned let window: MainWindow
    private var lists: [TaskListPaneID: List] = [:]
    private var root: Widget?
    private var splits: [(path: [Int], split: PaneSplit)] = []
    /// The layout shown.
    private var shown = WindowPaneLayout(root: .leaf(WindowPaneLeaf(paneID: .primary, role: .list)))
    private var hasShown = false
    /// All panes show, and not just the list used last.
    private var showsAll = false
    /// The panel's list used last.
    private var activePanelList = TaskListPaneID.primary
    /// The wide panel shows the open task beside its only list, as on the Mac.
    private var hasTaskBeside = false

    /// The editor's pane.
    private let noTask = StatusPage()
    private let noTaskHeader = HeaderBar()
    private lazy var column = EditorPages(
        root: ToolbarView(content: noTask, topBar: noTaskHeader), isColumn: true, state: state
    ) { [weak self] in self?.scale($0) }
    private lazy var editorFrame = makeEditorFrame()
    private var shownTextScale: String?

    init(state: AppState, window: MainWindow) {
        self.state = state
        self.window = window
        CutOffLayout.install(on: widget) { [weak self] width, height in
            self?.root?.place(x: 0, y: 0, width: width, height: height)
        }
    }

    // MARK: - Layout

    var hasEditor: Bool { shown.editorLeaf != nil }

    private var size: WindowPaneSize { WindowPaneSize(width: Double(widget.width), height: Double(widget.height)) }

    /// What there is room for.
    private func fittingLayout() -> (layout: WindowPaneLayout, showsAll: Bool) {
        if window.isPanel {
            let one = WindowPaneNode.leaf(WindowPaneLeaf(paneID: .primary, role: .list))
            guard window.isWide, state.sideBySideListsEnabled || hasTaskBeside else { return (WindowPaneLayout(root: one), false) }
            if !state.sideBySideListsEnabled { return (.initial(editorFraction: state.windowEditorFraction), false) }
            let two = WindowPaneNode.leaf(WindowPaneLeaf(paneID: .secondary, role: .list))
            return (WindowPaneLayout(root: .split(WindowPaneSplit(
                axis: .horizontal, children: [one, two], fractions: [0.5, 0.5]
            ))), false)
        }
        let layout = state.windowPaneLayout
        let active = state.activeWindowListPaneID
        // Past its minimum by a little before it goes, so it does not flicker.
        let slack = showsAll ? Double(TaskLayoutTier.hysteresis) : 0
        if !window.tier.isTiny, layout.fits(WindowPaneSize(width: size.width + slack, height: size.height + slack)) {
            return (layout, true)
        }
        return (WindowPaneLayout(root: .leaf(WindowPaneLeaf(paneID: active, role: .list))), false)
    }

    /// Follows the size and the layout in `state`.
    func layOut() {
        // Over the only list, until there is room beside it.
        if window.isPanel { hasTaskBeside = column.hasEditor || (lists[.primary]?.pages.hasEditor ?? false) }
        let (new, showsAll) = fittingLayout()
        self.showsAll = showsAll
        defer {
            showMarker()
            showRooms()
        }
        if hasShown, Self.shape(of: new.root) == Self.shape(of: shown.root) {
            shown = new
            for (path, split) in splits {
                if case .split(let node) = WindowPaneLayout.node(at: path, in: new.root) { split.fractions = node.fractions }
            }
            return
        }
        let old = shown
        let hadFocus = widget.containsFocus
        let editorHadFocus = [column.widget, lists[.primary]?.pages.widget].contains { $0?.containsFocus ?? false }
            && openPanelTask != nil
        let beside = window.isPanel && new.editorLeaf == nil ? column.openTask : nil
        leave(old, for: new)
        shown = new
        hasShown = true
        rebuild()
        // Goes on beside the list.
        if old.editorLeaf == nil, hasEditor {
            for list in lists.values {
                guard let (task, listID) = list.pages.openTask else { continue }
                list.pages.close()
                if let task = state.locateTask(task.id, lastListID: listID).task { showBesideList(task, listID: listID) }
            }
        }
        if let (task, listID) = beside, let task = state.locateTask(task.id, lastListID: listID).task {
            lists[.primary]?.pages.show(task, listID: listID)
        }
        guard hadFocus else { return }
        Task {
            if editorHadFocus, let pages = openPanelTask { pages.focusTitle() } else { self.activeList.view.focusTasks() }
        }
    }

    /// The panel's open task, wherever it is.
    private var openPanelTask: EditorPages? {
        guard window.isPanel else { return nil }
        return [column, lists[.primary]?.pages].compactMap { $0 }.first(where: \.hasEditor)
    }

    /// Saves and closes what `new` has no place for.
    private func leave(_ old: WindowPaneLayout, for new: WindowPaneLayout) {
        if new.editorLeaf == nil { column.close() }
        let kept = Set(new.listLeaves.map(\.paneID))
        let existing = Set((window.isPanel ? new : state.windowPaneLayout).listLeaves.map(\.paneID))
        for (id, list) in lists where !kept.contains(id) {
            list.pages.close()
            list.showing?.stop()
            list.showing = nil
            if !existing.contains(id) { lists[id] = nil }
        }
    }

    private static func shape(of node: WindowPaneNode) -> WindowPaneNode {
        guard case .split(let split) = node else { return node }
        return .split(WindowPaneSplit(axis: split.axis, children: split.children.map(shape), fractions: []))
    }

    private func rebuild() {
        if let root { widget.remove(root) }
        splits.forEach { $0.split.dismantle() }
        splits = []
        let root = make(shown.root, path: [], hasStart: true, hasEnd: true)
        self.root = root
        widget.append(root)
    }

    /// `hasStart` and `hasEnd`: at the window's upper corners, where its
    /// buttons are.
    private func make(_ node: WindowPaneNode, path: [Int], hasStart: Bool, hasEnd: Bool) -> Widget {
        switch node {
        case .leaf(let leaf) where leaf.role == .editor:
            editorFrame.paneID = leaf.paneID
            noTaskHeader.showWindowButtons(start: hasStart, end: hasEnd)
            column.showWindowButtons(start: hasStart, end: hasEnd)
            return editorFrame.widget
        case .leaf(let leaf):
            let list = list(leaf.paneID)
            list.view.showWindowButtons(start: hasStart, end: hasEnd)
            list.pages.showWindowButtons(start: hasStart, end: hasEnd)
            if list.showing == nil { list.showing = Observing { [weak view = list.view] in view?.show() } }
            return list.frame.widget
        case .split(let split):
            let isAcross = split.axis == .horizontal
            let last = split.children.count - 1
            let children = split.children.enumerated().map { index, child in
                make(
                    child, path: path + [index],
                    hasStart: hasStart && index == 0, hasEnd: hasEnd && index == (isAcross ? last : 0)
                )
            }
            let minimums = split.children.map { child in
                let size = WindowPaneLayout(root: child).minimumSize
                return Int(isAcross ? size.width : size.height)
            }
            let widget = PaneSplit(axis: split.axis, children: children, fractions: split.fractions, minimums: minimums)
            widget.onDragged = { [weak self] fractions in
                guard let self else { return }
                if showsAll {
                    state.setWindowPaneFractions(fractions, atSplit: path)
                } else if hasEditor, let share = fractions.last {
                    state.windowEditorFraction = share
                }
            }
            splits.append((path, widget))
            return widget.widget
        }
    }

    // MARK: - Lists

    private func list(_ id: TaskListPaneID) -> List {
        if let list = lists[id] { return list }
        let view = ListPaneView(pane: state.listPane(for: id), state: state, window: window)
        let pages = EditorPages(root: view.widget, isColumn: false, state: state) { [weak self] in self?.scale($0) }
        let list = List(view: view, pages: pages, frame: makeFrame(id, content: pages.widget))
        view.scaledWidgets.forEach(scale)
        list.frame.onResize = { [weak self] _, _ in self?.showRooms() }
        let focus = EventControllerFocus()
        focus.onEnter { [weak self] in self?.activate(id) }
        pages.widget.addController(focus)
        // Text fields have their own use for these.
        view.widget.addKeyboardShortcut("<Control>a") { [weak view] in
            view?.selectAll()
            return view != nil
        }
        view.widget.addKeyboardShortcut("Escape") { [weak self, weak view] in
            if view?.clearSelection() ?? false { return true }
            return self?.window.closePanel() ?? false
        }
        lists[id] = list
        return list
    }

    private func makeFrame(_ id: TaskListPaneID, content: Widget) -> PaneFrame {
        let frame = PaneFrame(paneID: id, content: content)
        frame.canDrag = { [weak self] in self.map { $0.showsAll && $0.shown.leaves.count > 1 } ?? false }
        frame.onDock = { [weak self, weak frame] dropped, edge in
            guard let self, let frame, showsAll else { return }
            saveOpenTask()
            state.dockWindowPane(dropped, beside: frame.paneID, toward: edge)
        }
        return frame
    }

    private var shownLists: [List] { shown.listLeaves.compactMap { lists[$0.paneID] } }

    private var activeID: TaskListPaneID {
        let id = window.isPanel ? activePanelList : state.activeWindowListPaneID
        return shown.leaf(id)?.role == .list ? id : shown.listLeaves[0].paneID
    }

    private var activeList: List { list(activeID) }

    /// The list used last.
    var active: ListPaneView { activeList.view }

    /// The same, without an editor over it.
    var uncovered: ListPaneView {
        activeList.pages.close()
        return activeList.view
    }

    private func activate(_ id: TaskListPaneID) {
        if window.isPanel { activePanelList = id } else { state.activateWindowListPane(id) }
        showMarker()
    }

    /// Only one list has a selection.
    func selectionChanged(in view: ListPaneView) {
        for (id, list) in lists {
            if list.view === view { activate(id) } else { list.view.clearSelection() }
        }
    }

    func showLists() { shownLists.forEach { $0.view.show() } }

    private func showRooms() {
        let isAlone = shown.listLeaves.count == 1 && !hasEditor
        for (index, list) in shownLists.enumerated() {
            let frame = list.frame.widget
            guard frame.width > 0 else { continue }
            var room = PaneRoom(
                width: frame.width, height: frame.height, tier: window.tier,
                isAlone: isAlone, isInPanes: showsAll && shown.leaves.count > 1, isWindowCramped: window.isCramped
            )
            room.isFirst = index == 0
            guard room != list.view.room else { continue }
            list.view.room = room
            list.view.show()
        }
    }

    /// With several lists, which one the editor follows.
    private func showMarker() {
        let hasMarker = hasEditor && shown.listLeaves.count > 1
        for (id, list) in lists { list.frame.isMarked = hasMarker && id == activeID }
    }

    // MARK: - The open task

    private func makeEditorFrame() -> PaneFrame {
        noTask.title = "No task selected"
        noTask.addCSSClass(.compact)
        let frame = makeFrame(WindowPaneLayout.editorPaneID, content: column.widget)
        column.prepareHeader = { [weak self] in self?.prepareEditorHeader($0) }
        // The list gets the whole panel again.
        column.onEmpty = { [weak self] in
            guard let self, window.isPanel else { return }
            Task { if !self.column.hasEditor { self.layOut() } }
        }
        column.widget.addKeyboardShortcut("Escape") { [weak self] in
            guard let self, window.isPanel, column.hasEditor else { return false }
            column.close()
            return true
        }
        prepareEditorHeader(noTaskHeader)
        return frame
    }

    /// Its title picks the pane up, and its menu is about the pane.
    private func prepareEditorHeader(_ header: HeaderBar) {
        let title = Label("Task").cssClass(.heading)
        title.addCSSClass(PaneFrame.handleClass)
        header.titleWidget = title
        guard showsAll || !window.isPanel else { return }
        let menu = Button(icon: .viewMore).cssClass(.flat)
        menu.tooltipText = "Pane"
        menu.setAccessibleLabel("Pane actions")
        menu.onClicked { [weak self, weak menu] in
            guard let self, let menu, let id = shown.editorLeaf?.paneID else { return }
            let popover = MenuPopover()
            window.addTextSizeItem(to: popover)
            addItems(for: id, to: popover)
            popover.open(from: menu)
        }
        header.packEnd(menu)
    }

    /// Shows a selected task in the pane for it, if there is one.
    func showBesideList(_ task: TaskItem, listID: String) {
        if hasEditor { column.show(task, listID: listID) }
    }

    /// Opens a task to edit it: beside the list, or else over it.
    func open(_ task: TaskItem, listID: String, in view: ListPaneView) {
        if window.isPanel, window.isWide, !state.sideBySideListsEnabled, !hasEditor {
            // Opened first: the column stays only with a task in it.
            column.show(task, listID: listID)
            layOut()
        }
        if hasEditor {
            showBesideList(task, listID: listID)
            column.focusTitle()
        } else {
            lists.values.first { $0.view === view }?.pages.show(task, listID: listID)
        }
    }

    func saveOpenTask() {
        column.save()
        lists.values.forEach { $0.pages.save() }
    }

    func closeEditors() {
        column.close()
        lists.values.forEach { $0.pages.close() }
    }

    // MARK: - Text size

    func setTextScale(_ style: String) {
        guard style != shownTextScale else { return }
        let old = shownTextScale
        shownTextScale = style
        for widget in lists.values.flatMap({ $0.view.scaledWidgets + $0.pages.scaledWidgets }) + column.scaledWidgets {
            if let old { widget.removeCSSClass(old) }
            scale(widget)
        }
    }

    /// A list or editor comes with the text size of the moment.
    private func scale(_ content: Widget) {
        guard let shownTextScale else { return }
        content.addCSSClass(shownTextScale)
        content.addCSSClass("scaled")
    }

    // MARK: - Commands

    /// The pane with the focus, else the list used last.
    private var focusedID: TaskListPaneID {
        if let editorLeaf = shown.editorLeaf, editorFrame.widget.containsFocus { return editorLeaf.paneID }
        return activeID
    }

    /// The end of a pane's menu. Nothing where only one list has room.
    func addItems(for view: ListPaneView, to menu: MenuPopover) {
        guard showsAll, let id = lists.first(where: { $0.value.view === view })?.key else { return }
        addItems(for: id, to: menu)
    }

    private func addItems(for id: TaskListPaneID, to menu: MenuPopover) {
        guard showsAll, let leaf = shown.leaf(id) else { return }
        menu.separator()
        for direction in [WindowPaneDirection.right, .down] {
            menu.item(
                "Split \(direction.title)", isEnabled: shown.canSplit(id, toward: direction, in: size),
                keys: direction == .right ? "<Control>d" : "<Control><Shift>d"
            ) { [weak self] in self?.split(id, toward: direction) }
        }
        let canMove = { [shown] in shown.neighbor(of: id, toward: $0) != nil }
        menu.submenu("Move Pane", isEnabled: WindowPaneDirection.allCases.contains(where: canMove)) { submenu in
            for direction in WindowPaneDirection.allCases {
                submenu.item(direction.title, isEnabled: canMove(direction)) { [weak self] in
                    self?.saveOpenTask()
                    self?.state.moveWindowPane(id, toward: direction)
                }
            }
        }
        let role: WindowPaneRole = leaf.role == .list ? .editor : .list
        menu.item(role == .editor ? "Show as Editor" : "Show as List", isEnabled: shown.canSetRole(id, to: role)) { [weak self] in
            self?.saveOpenTask()
            self?.state.setWindowPaneRole(id, to: role)
        }
        menu.separator()
        menu.item("Close Pane", isEnabled: shown.canClose(id), keys: "<Control><Alt>w") { [weak self] in self?.close(id) }
    }

    private func split(_ id: TaskListPaneID, toward direction: WindowPaneDirection) {
        guard showsAll, shown.canSplit(id, toward: direction, in: size) else { return }
        saveOpenTask()
        state.splitWindowPane(id, toward: direction)
    }

    private func close(_ id: TaskListPaneID) {
        guard showsAll, shown.canClose(id) else { return }
        saveOpenTask()
        state.closeWindowPane(id)
    }

    func splitFocused(toward direction: WindowPaneDirection) { split(focusedID, toward: direction) }

    func closeFocused() { close(focusedID) }

    func focusPane(toward direction: WindowPaneDirection) {
        if let id = shown.neighbor(of: focusedID, toward: direction) { focus(id) }
    }

    func focusNextPane() {
        let ids = shown.leaves.map(\.paneID)
        guard let index = ids.firstIndex(of: focusedID) else { return }
        focus(ids[(index + 1) % ids.count])
    }

    private func focus(_ id: TaskListPaneID) {
        if shown.leaf(id)?.role == .editor {
            if column.hasEditor { column.focusTitle() } else { _ = editorFrame.widget.childFocus() }
        } else {
            activate(id)
            activeList.view.focusTasks()
        }
    }
}

extension HeaderBar {
    func showWindowButtons(start: Bool, end: Bool) {
        adw_header_bar_set_show_start_title_buttons(opaquePointer, start ? 1 : 0)
        adw_header_bar_set_show_end_title_buttons(opaquePointer, end ? 1 : 0)
    }
}

private extension Widget {
    func childFocus() -> Bool { gtk_widget_child_focus(widgetPointer, GTK_DIR_TAB_FORWARD) != 0 }
}
