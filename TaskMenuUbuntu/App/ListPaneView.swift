import Adwaita
import CAdwaita
import Foundation

/// One list or saved view: its header, tasks, and the field to add one. The
/// window shows one or two of them.
@MainActor
final class ListPaneView {
    /// Tasks on their way from one place to another.
    private struct Drag {
        weak var source: ListPaneView?
        let ids: [String]
    }

    private static var drag: Drag?

    let widget = ToolbarView()
    let pane: TaskListPane
    private let state: AppState
    private unowned let window: MainWindow

    private let header = HeaderBar()
    /// Given by the panes, with the size.
    var room = PaneRoom()
    private let picker = Button().cssClass(.flat)
    private let pickerBadge = AccountBadge(iconName: nil, colorHex: nil)
    private let pickerTitle = Label("").cssClass(.heading)
    private let count = Label("").cssClass(.dimLabel)
    private let menuButton = Button(icon: .viewMore).cssClass(.flat)
    private let searchButton = Button(icon: .editFind).cssClass(.flat)
    private let searchField = SearchEntry().hexpand()
    private let searchCount = Label("").cssClass(.caption).cssClass(.dimLabel)
    private let searchRow = Box(orientation: .horizontal, spacing: 8)
    private let nameField = ListNameField()
    private let demoBanner = Banner(title: "Demo mode — sample data")
    private lazy var headerButtons = ListHeaderButtons(
        onRefresh: { [weak self] in self?.window.refresh() },
        onTwoLists: { [state] in state.sideBySideListsEnabled.toggle() },
        onSort: { [weak self] in self?.openSortMenu(from: $0) },
        onPin: { [state] in state.isPopoverPinned.toggle() }
    )
    private let note = Label("").cssClass(.caption).cssClass(.dimLabel).margins(12)
    private let empty = StatusPage()
    private let retry = Button(label: "Try Again").cssClass(.pill).halign(.center)
    private lazy var completedHeader = CompletedHeader { [weak self] in self?.toggleShowsCompleted() }
    private let content = Box(orientation: .vertical)
    private let scroll = ScrolledWindow()
    private let selectionBar = Box(orientation: .horizontal, spacing: 6).margins(12)
    private let selectionCount = Label("").halign(.start).hexpand()
    private let selectionDone = Button(label: "Done").cssClass(.suggestedAction)
    private lazy var supportCard = SupportCardView(
        onLeaveTip: { [weak self] in
            self?.state.dismissSupportCard()
            self?.window.openSupport()
        },
        onDecline: { [state] in state.dismissSupportCard() }
    )
    private lazy var newTask = NewTaskField(state: state, pane: pane) { [weak self] in
        self?.selectedTasks.map(\.id) ?? []
    }
    private var active: TaskSectionView!
    private var completed: TaskSectionView!

    /// The rows of open tasks shown, and all there are with nothing folded.
    private var activeRows: [ListRow] = []
    private var activeEntries: [TaskListTaskEntry] = []
    /// How many tasks Completed draws; more after each "Show Older".
    private var completedRowsShown = FixedView.completedRowLimit
    /// Holds the rows still after a click on a circle.
    private let hold = TaskHold()
    /// The change to several tasks sent last.
    private var sending: Task<Void, Never>?
    /// Rows of tasks whose completed subtasks show, in this list or view.
    private var openCompletedRows: Set<String> = []
    /// The task with the field for new subtasks under it, by its row's ID.
    private var newSubtaskRow: String?
    private var newSubtaskListID = ""
    private var typedSubtask = ""
    /// The rows of new tasks, to light up once they show.
    private var newRows: Set<String> = []
    private var lastShown: TaskHold.Shown?
    private var isSearchOpen = false
    private var shownSearch = ""
    /// Opened from the menu or by key where there is no room for it.
    private var isNewTaskOpen = false
    /// The selected rows, by the IDs the rows have.
    private(set) var selection: Set<String> = []

    init(pane: TaskListPane, state: AppState, window: MainWindow) {
        self.pane = pane
        self.state = state
        self.window = window
        makeHeader()
        makeContent()
        makeSelectionBar()
        hold.onEnd = { [weak self] in self?.show() }
        newTask.onAdded = { [weak self] in self?.flash($0.id) }
        newTask.onDone = { [weak self] in
            guard let self, isNewTaskOpen else { return }
            isNewTaskOpen = false
            show()
        }
        widget.addTopBar(header)
        widget.addTopBar(demoBanner)
        widget.addTopBar(searchRow)
        // Not a bottom bar: those get too little height for text that wraps.
        let tasks = Box(orientation: .vertical)
        tasks.appendAll([scroll, supportCard.widget])
        widget.setContent(tasks)
        widget.addBottomBar(selectionBar)
        widget.addBottomBar(newTask.widget)
    }

    // MARK: - Building

    private func makeHeader() {
        pickerTitle.ellipsize = .end
        let pickerContent = Box(orientation: .horizontal, spacing: 4)
        pickerContent.appendAll([pickerBadge.widget, pickerTitle, Image(icon: .custom("pan-down-symbolic"))])
        picker.child = pickerContent
        picker.addCSSClass(PaneFrame.handleClass)
        picker.onClicked { [weak self] in self?.openPicker() }
        menuButton.setAccessibleLabel("Main Menu")
        menuButton.onClicked { [weak self] in self?.openMenu() }
        searchButton.setAccessibleLabel("Search")
        searchButton.onClicked { [weak self] in self?.toggleSearch() }
        header.titleWidget = Label("")
        header.packStart(picker)
        header.packStart(nameField.widget)
        nameField.onChanged = { [weak self] in
            guard let self else { return }
            nameField.widget.visible = nameField.isOpen
            picker.visible = !nameField.isOpen
        }
        header.packEnd(menuButton)
        header.packEnd(headerButtons.pin)
        header.packEnd(headerButtons.sort)
        header.packEnd(headerButtons.twoLists)
        header.packEnd(headerButtons.refresh)
        header.packEnd(searchButton)
        header.packEnd(count)

        demoBanner.buttonLabel = "Exit Demo"
        demoBanner.onButtonClicked { [state] in state.exitDemoMode() }

        searchField.placeholderText = "Filter tasks…"
        searchRow.setMargins(6)
        searchRow.appendAll([searchField, searchCount])
        searchField.onSearchChanged { [weak self] in
            guard let self else { return }
            shownSearch = searchField.text
            pane.searchText = searchField.text
        }
        searchField.onStopSearch { [weak self] in
            guard let self else { return }
            // The first Escape empties the field, the next one leaves it.
            let isEmpty = searchField.text.isEmpty
            closeSearch()
            if isEmpty { focusTasks() }
        }
    }

    private func makeContent() {
        let actions = TaskSectionView.Actions(
            click: { [weak self] in self?.clicked($0) },
            open: { [weak self] in self?.open($0) },
            selectionChanged: { [weak self] in self?.selectionChanged(in: $0) },
            toggle: { [weak self] in self?.toggle([$0]) },
            fold: { [weak self] in self?.fold($0) },
            toggleCompleted: { [weak self] in self?.toggleCompletedSubtasks($0) },
            showOlder: { [weak self] in
                self?.completedRowsShown += FixedView.completedRowLimit
                self?.show()
            },
            addSubtask: { [weak self] in await self?.addSubtask($0) ?? false },
            closeSubtaskField: { [weak self] in self?.closeSubtaskField() },
            typedSubtask: { [weak self] in self?.typedSubtask ?? "" },
            typeSubtask: { [weak self] in self?.typedSubtask = $0 },
            menu: { [weak self] in self?.openRowMenu($0, from: $1, x: $2, y: $3) },
            key: { [weak self] in self?.pressed($1, on: $0) ?? false },
            dragBegan: { [weak self] in self?.dragBegan($0) },
            dragEnded: { ListPaneView.drag = nil }
        )
        active = TaskSectionView(actions: actions)
        completed = TaskSectionView(actions: actions)
        note.wrap = true
        note.xalign = 0
        retry.onClicked { [weak self] in self?.window.refresh() }
        empty.child = retry
        empty.addCSSClass(.compact)
        content.appendAll([note, active.list, empty, completedHeader.widget, completed.list])
        scroll.child = content
        scroll.addCSSClass("tasks")
        scroll.vexpand()
        scroll.setPolicy(horizontal: .never, vertical: .automatic)

        let drop = DropTarget.forText(actions: GDK_ACTION_MOVE)
        drop.onMotion(preferredAction: { [weak self] x, y in
            self?.dragged(toX: x, y: y) == true ? GDK_ACTION_MOVE : GdkDragAction(rawValue: 0)
        })
        drop.onLeave { [weak self] in self?.showDrop(nil) }
        drop.onDrop { [weak self] _ in self?.dropped() ?? false }
        scroll.addController(drop)
    }

    private func makeSelectionBar() {
        selectionDone.onClicked { [weak self] in self?.toggleSelection() }
        let more = Button(icon: .viewMore).cssClass(.flat)
        more.setAccessibleLabel("More for the selected tasks")
        more.onClicked { [weak self, weak more] in
            guard let self, let more else { return }
            openSelectionMenu(from: more)
        }
        let cancel = Button(iconName: "window-close-symbolic").cssClass(.flat)
        cancel.tooltipText = "Clear the selection (Esc)"
        cancel.setAccessibleLabel("Clear the selection")
        cancel.onClicked { [weak self] in _ = self?.clearSelection() }
        selectionCount.ellipsize = .end
        selectionBar.appendAll([selectionCount, selectionDone, more, cancel])
    }

    /// What the text size applies to: everything but the header.
    var scaledWidgets: [Widget] { [content, searchRow, supportCard.widget, newTask.widget, selectionBar] }

    func showWindowButtons(start: Bool, end: Bool) { header.showWindowButtons(start: start, end: end) }

    // MARK: - Showing

    /// Reads everything it shows from `state`, so it runs again when any of
    /// that changes.
    func show() {
        let view = state.savedView(in: pane)
        pickerTitle.text = state.selectedList(in: pane) == nil && view == nil ? "TaskMenu" : state.paneTitle(pane)
        let account = state.paneAccount(pane)
        picker.tooltipText = account.map { $0.shortName == nil ? $0.displayName : "\($0.displayName) · \($0.email ?? "")" }
        pickerBadge.show(account)

        // A saved view brings its own filter.
        if pane.searchText != shownSearch {
            shownSearch = pane.searchText
            searchField.text = pane.searchText
            isSearchOpen = !pane.searchText.isEmpty
        }
        let isFiltering = pane.isSearching
        let isCramped = room.isCramped
        let layout = TaskRowLayout(isTiny: room.isTiny, notesLines: room.notesLines)
        // The current ones are read even while others show, to follow changes.
        let shown = TaskHold.Shown(state: state, pane: pane)
        let rows = hold.rows(TaskRows(state: state, pane: pane), for: shown)
        // Another list, search or sort shows at once.
        let isSame = shown == lastShown
        if shown.listID != lastShown?.listID || shown.view?.id != lastShown?.view?.id {
            saveTypedSubtask()
            (openCompletedRows, newSubtaskRow, newRows) = ([], nil, [])
        }
        if !isSame { completedRowsShown = FixedView.completedRowLimit }
        lastShown = shown
        let parents = rows.parentIDs
        let folded = isFiltering ? [] : pane.collapsedTaskIDs
        // Rows say "Today", and the window can stay open overnight.
        _ = (pane.viewDay, state.shownDay)
        let now = Date()
        let headed = state.viewWithHeadings(in: pane)
        // By `state`: a task just ticked is no longer among the view's.
        let heading: @MainActor (TaskItem) -> FixedViewHeading? = { [state, pane] task in
            headed.flatMap { FixedViewHeading.of(task, listID: state.listID(ofTaskID: task.id, in: pane), in: $0, now: now) }
        }
        let model: @MainActor (TaskListTaskEntry) -> ListRowModel = { [state, pane, hold] entry in
            var entry = entry
            let heading = heading(entry.task)
            entry.task = hold.task(entry.task)
            // All names the list in its headings.
            if case .list = heading { entry.listTag = nil }
            return .task(TaskRowModel(
                entry: entry, state: state, pane: pane,
                isParent: !isFiltering && parents.contains(entry.task.id),
                showsNotes: !layout.isTiny, showsDate: heading?.saysDate != true
            ))
        }
        let hasOlder = view?.show == .completed && rows.active.count > completedRowsShown
        activeEntries = hasOlder ? Array(rows.active.prefix(completedRowsShown)) : rows.active
        activeRows = ListRow.headed(ListRow.rows(
            activeEntries, folded: folded,
            open: parents.filter { openCompletedRows.contains(completedRowID(of: $0)) }, isSearching: isFiltering,
            addingUnder: newSubtaskRow.flatMap { id in rows.active.first { state.firstID(ofTask: $0.task.id) == id }?.task.id }
        ), by: heading) + (hasOlder ? [.showOlder] : [])
        let isPastIcon: @MainActor (String) -> Bool = { [state, pane] id in
            rows.active.first { $0.task.id == id }.map { state.rowAccount(for: $0.task, in: pane) != nil } ?? false
        }
        active.show(activeRows.map { row in
            switch row {
            case .task(let entry): model(entry)
            case .heading(let heading): headingModel(heading, now: now)
            case .showOlder: .showOlder
            case let .completedSubtasks(parentID, count, isOpen):
                .completedSubtasks(
                    id: completedRowID(of: parentID), count: count, isOpen: isOpen, isPastIcon: isPastIcon(parentID)
                )
            case .newSubtask(let parentID):
                .newSubtask(id: "new-subtask:" + state.firstID(ofTask: parentID), isPastIcon: isPastIcon(parentID))
            }
        }, layout: layout, selected: selection, isAnimated: isSame && !active.shownIDs.isEmpty)
        let showsDone = showsCompleted || isFiltering
        completed.show(
            showsDone ? rows.completed.map(model) : [], layout: layout, selected: selection, isAnimated: isSame
        )
        flashNewRows()
        completedHeader.widget.visible = !rows.completed.isEmpty && !isCramped
        completedHeader.show(count: rows.completed.count, isExpanded: showsDone, isSearching: isFiltering)
        // Rows that went leave the selection.
        let left = selection.intersection(active.taskIDs + completed.taskIDs)
        if left != selection { selection = left }

        count.text = "\(rows.active.count { !hold.task($0.task).isCompleted })"
        // How many were ever completed says nothing.
        count.visible = !isFiltering && room.hasCount && view?.show != .completed
        searchCount.visible = isFiltering
        searchCount.text = searchResultCountText(state.searchMatchCount(in: pane))
        let missing = isCramped ? nil : state.viewResolution(in: pane)?.note
        note.visible = missing != nil
        note.text = missing ?? ""
        showEmpty(rows.active.isEmpty && !(showsDone && !rows.completed.isEmpty))

        // With several lists, one card is enough.
        supportCard.widget.visible = state.showsSupportCard && room.isFirst && room.hasSupportCard
        supportCard.isNarrow = room.isNarrow
        demoBanner.revealed = state.isDemoMode && room.isFirst && !isCramped
        // Hidden it would still keep the list from getting narrow.
        demoBanner.visible = demoBanner.revealed
        searchButton.visible = !showsSearch && !isCramped
        searchRow.visible = showsSearch || isSearchOpen
        headerButtons.refresh.visible = room.hasHeaderButtons
        headerButtons.sort.visible = room.hasHeaderButtons && canSort
        // A window has its panes instead.
        headerButtons.twoLists.visible = room.hasHeaderButtons && window.isPanel && !state.popoverShowsPanes
        headerButtons.pin.visible = window.isPanel && (room.hasHeaderButtons || room.isFirst)
        headerButtons.show(
            hasTwoLists: state.sideBySideListsEnabled,
            isPinned: state.isPopoverPinned,
            isLoading: state.isLoading || pane.isLoading,
            sortTitle: view?.sort.displayName ?? pane.sortOrder.displayName,
            isReversed: view?.isSortReversed ?? pane.isSortReversed,
            isOwnOrder: view != nil || pane.sortOrder == .myOrder && !pane.isSortReversed
        )
        // Without room for all three buttons, Close stays.
        header.decorationLayout = room.hasWindowButtons ? nil : ":close"
        header.setClass("cramped", isCramped)
        showSelection()
    }

    /// As on the Mac a tiny window has only its menu for refreshing and
    /// sorting, and here a button for the search.
    private var showsSearch: Bool { !room.isTiny && !room.isCramped }

    private var showsCompleted: Bool { state.savedView(in: pane)?.showsCompleted ?? window.showsCompleted }

    private func toggleShowsCompleted() {
        if let view = state.savedView(in: pane) {
            state.setViewShowsCompleted(!view.showsCompleted, in: pane)
        } else {
            window.showsCompleted.toggle()
        }
    }

    /// The four fixed views have an order of their own.
    private var canSort: Bool { state.fixedView(in: pane) == nil }

    /// Nothing can be added to finished tasks.
    private var canAddTasks: Bool { state.savedView(in: pane)?.show != .completed }

    /// Where subtasks are rows of their own, a new one would not show under
    /// its task. The editor still adds them.
    private var canAddSubtasks: Bool { state.savedView(in: pane)?.show.isFlat != true }

    private func headingModel(_ heading: FixedViewHeading, now: Date) -> ListRowModel {
        guard case .list(let listID) = heading else {
            return .heading(id: heading.rowID, title: heading.title(now: now) ?? "", accountIcon: nil, accountColor: nil)
        }
        let list = state.heading(ofListID: listID)
        return .heading(
            id: heading.rowID, title: list?.title ?? "",
            accountIcon: list?.account?.iconName, accountColor: list?.account?.colorHex
        )
    }

    private func showEmpty(_ isEmpty: Bool) {
        empty.visible = isEmpty
        guard isEmpty else { return }
        retry.visible = false
        empty.description = nil
        switch EmptyTaskList.reason(in: state, pane: pane) {
        case .loading: empty.title = "Loading…"
        case .noSearchResults: empty.title = "No results"
        case .noTasks:
            empty.title = switch state.savedView(in: pane)?.show {
            case .dueToday: "Nothing scheduled for today"
            case .scheduled: "No scheduled tasks"
            case .completed: "No completed tasks"
            case .all, .open, nil: "No open tasks"
            }
        case .noLists:
            empty.title = "No lists in this view"
            empty.description = "Choose its lists with Edit View, at the end of the list menu."
        case .signInAgain(let account):
            empty.title = "\(account) is signed out"
            empty.description = "Sign it in again in Settings."
        case .notLoaded:
            empty.title = state.isLoading ? "Loading…" : "Tasks not loaded"
            retry.visible = !state.isLoading
        }
    }

    // MARK: - Selection

    private var selectedIDs: [String] { active.selectedIDs + completed.selectedIDs }

    private var selectedTasks: [TaskItem] { selectedIDs.compactMap { listAndTask($0)?.task } }

    private var hasSelection: Bool { selection.count > 1 }

    private func showSelection() {
        selectionBar.visible = hasSelection
        newTask.widget.visible = canAddTasks && !hasSelection && (!room.isCramped || isNewTaskOpen)
        newTask.show()
        guard hasSelection else { return }
        selectionCount.text = "\(selection.count) selected"
        selectionDone.label = selectedTasks.allSatisfy(\.isCompleted) ? "Not Done" : "Done"
    }

    private func selectionChanged(in section: TaskSectionView) {
        let other = section === active ? completed! : active!
        // Without Ctrl or Shift only one section has a selection.
        if section.selectedIDs.count == 1, !other.selectedIDs.isEmpty, !Keyboard.isExtendingSelection { other.select([]) }
        selection = Set(selectedIDs)
        showSelection()
        guard !selection.isEmpty else { return }
        window.selectionChanged(in: self)
        // The editor beside the list follows the arrow keys too.
        showSelectedBesideList()
    }

    func showSelectedBesideList() {
        guard selection.count == 1, let id = selection.first, let (task, listID) = listAndTask(id) else { return }
        window.showBesideList(task, listID: listID)
    }

    /// False when nothing was selected.
    @discardableResult
    func clearSelection() -> Bool {
        guard !selection.isEmpty else { return false }
        selection = []
        active.select([])
        completed.select([])
        showSelection()
        return true
    }

    /// Not from a text field, which selects its own text by the same key.
    func selectAll() {
        guard !isTyping else { return }
        selection = Set(active.taskIDs + completed.taskIDs)
        active.select(selection)
        completed.select(selection)
        showSelection()
        window.selectionChanged(in: self)
    }

    func focusTasks() { _ = active.focusFirstRow() || completed.focusFirstRow() }

    var containsFocus: Bool { widget.containsFocus }

    private var isTyping: Bool {
        guard let root = gtk_widget_get_root(widget.widgetPointer), let focus = gtk_root_get_focus(root) else { return false }
        let instance = UnsafeMutableRawPointer(focus).assumingMemoryBound(to: GTypeInstance.self)
        return g_type_check_instance_is_a(instance, gtk_text_get_type()) != 0
            || g_type_check_instance_is_a(instance, gtk_text_view_get_type()) != 0
    }

    private func openSelectionMenu(from parent: Widget, x: Int? = nil, y: Int? = nil) {
        let tasks = selectedTasks
        let menu = MenuPopover()
        menu.item(tasks.allSatisfy(\.isCompleted) ? "Mark as Not Done" : "Mark as Done") { [weak self] in
            self?.toggleSelection()
        }
        menu.separator()
        for choice in DueDateChoice.allCases {
            menu.item("Schedule \(choice.title)") { [weak self] in self?.schedule(tasks, on: choice.date()) }
        }
        menu.item("No Scheduled Date") { [weak self] in self?.schedule(tasks, on: nil) }
        let lists = state.bulkMoveDestinations(for: tasks, in: pane)
        if !lists.isEmpty {
            menu.separator()
            menu.item("Move to List…") { [weak self, weak parent] in
                guard let self, let parent else { return }
                openMoveMenu(tasks, lists: lists, from: parent, x: x, y: y)
            }
        }
        menu.separator()
        menu.item("Delete…") { [weak self] in self?.askToDelete(tasks) }
        menu.open(from: parent, x: x, y: y)
    }

    private func toggleSelection() { toggle(selectedIDs) }

    // MARK: - Tasks

    private func listAndTask(_ id: String) -> (task: TaskItem, listID: String)? {
        let current = state.syncedTaskIDs[id] ?? id
        guard let selected = state.listID(ofTaskID: current, in: pane) else { return nil }
        let (task, listID) = state.locateTask(id, lastListID: selected)
        return task.map { ($0, listID) }
    }

    /// Everything in the lists of `tasks`, also the subtasks a view leaves out.
    private func siblings(of tasks: [TaskItem]) -> [TaskItem] {
        guard pane.selectedViewID != nil else { return pane.tasks }
        return Set(tasks.compactMap { state.listID(ofTaskID: $0.id, in: pane) }).flatMap(state.tasks(in:))
    }

    private func withTask(_ id: String, _ action: @escaping @MainActor (AppState, TaskItem, TaskListPane) async -> Void) {
        guard let (task, _) = listAndTask(id) else { return }
        window.saveOpenTask()
        Task { await action(state, listAndTask(id)?.task ?? task, pane) }
    }

    /// Runs `action` on tasks as they are once an open one is saved.
    private func withTasks(_ tasks: [TaskItem], _ action: @escaping @MainActor (AppState, [TaskItem], TaskListPane) async -> Void) {
        window.saveOpenTask()
        let current = tasks.compactMap { listAndTask($0.id)?.task }
        guard !current.isEmpty else { return }
        Task { await action(state, current, pane) }
    }

    /// Done, or not done when all of them are.
    private func toggle(_ ids: [String]) {
        window.saveOpenTask()
        let tasks = ids.compactMap { listAndTask($0)?.task }
        guard let first = tasks.first else { return }
        let rows = TaskRows(state: state, pane: pane)
        let shown = TaskHold.Shown(state: state, pane: pane)
        if tasks.count == 1 {
            for task in hold.click(first, among: siblings(of: tasks), rows: rows, for: shown) {
                Task { [state, pane] in await state.toggleTask(task, in: pane) }
            }
        } else {
            let isDone = !tasks.map(hold.task).allSatisfy(\.isCompleted)
            hold.begin(tasks, completed: isDone, among: siblings(of: tasks), rows: rows, for: shown)
            // In turn: undoing them waits until all of them were done.
            sending = Task { [state, pane, hold, sending] in
                await sending?.value
                _ = await state.setTasksCompleted(isDone, tasks, in: pane)
                hold.sent()
            }
        }
        show()
    }

    private func clicked(_ id: String) {
        // Beside the list the selection has opened it.
        guard !window.hasEditorPane else { return }
        // Once the list has given the row the focus, which returns to it.
        Task { open(id) }
    }

    private func open(_ id: String) {
        guard let (task, listID) = listAndTask(id) else { return }
        // Its editor has a field for subtasks of its own.
        if !window.hasEditorPane {
            saveTypedSubtask()
            closeSubtaskField()
        }
        window.open(task, listID: listID, in: self)
    }

    private func fold(_ id: String) {
        guard let (task, _) = listAndTask(id) else { return }
        pane.toggleCollapsed(task.id)
    }

    private func completedRowID(of parentID: String) -> String { "completed:" + state.firstID(ofTask: parentID) }

    private func toggleCompletedSubtasks(_ rowID: String) {
        openCompletedRows.formSymmetricDifference([rowID])
        show()
    }

    private func pressed(_ key: TaskSectionView.RowKey, on id: String) -> Bool {
        // The keys act on the selection when the row is part of it.
        let ids = hasSelection && selection.contains(id) ? selectedIDs : [id]
        switch key {
        case .toggle: toggle(ids)
        case .delete: askToDelete(ids.compactMap { listAndTask($0)?.task })
        case .menu:
            guard let row = active.widget(of: id) ?? completed.widget(of: id) else { return false }
            openRowMenu(id, from: row, x: 40, y: row.height / 2)
        case .moveUp: return move(id, .up)
        case .moveDown: return move(id, .down)
        case .moveToTop: return move(id, .top)
        case .moveToBottom: return move(id, .bottom)
        case .indent: return move(id, .makeSubtask)
        case .outdent: return move(id, .moveOutOfParent)
        }
        return true
    }

    private func canMove(_ task: TaskItem, _ command: TaskMoveCommand) -> Bool {
        state.canReorderTasks(in: pane) && pane.selectedViewID == nil && !pane.isSearching
            && taskMoveDestination(for: command, taskID: task.id, in: pane.tasks, rootsReversed: pane.isSortReversed) != nil
    }

    private func move(_ id: String, _ command: TaskMoveCommand) -> Bool {
        guard let (task, _) = listAndTask(id), canMove(task, command) else { return false }
        withTask(id) { state, task, pane in await state.moveTask(task, by: command, in: pane) }
        return true
    }

    func startNewTask() {
        guard canAddTasks else { return }
        clearSelection()
        isNewTaskOpen = true
        showSelection()
        newTask.focus()
    }

    private func askToDelete(_ tasks: [TaskItem]) {
        guard let first = tasks.first else { return }
        Task {
            if tasks.count == 1 {
                let count = siblings(of: tasks).count { $0.parent == first.id }
                guard await Questions.confirmDelete(title: first.title, subtaskCount: count, over: window.window)
                else { return }
                withTask(first.id) { state, task, pane in await state.deleteTask(task, in: pane) }
            } else {
                let ids = Set(tasks.map(\.id))
                let count = siblings(of: tasks).count { !ids.contains($0.id) && $0.parent.map(ids.contains) ?? false }
                let subtasks = switch count {
                case 0: ""
                case 1: "Their subtask will be deleted too. "
                default: "Their \(count) subtasks will be deleted too. "
                }
                guard await Questions.confirm(
                    "Delete \(tasks.count) tasks?", detail: subtasks + "This can't be undone.",
                    button: "Delete", over: window.window
                ) else { return }
                withTasks(tasks) { state, tasks, pane in _ = await state.deleteTasks(tasks, in: pane) }
            }
        }
    }

    private func openRowMenu(_ id: String, from row: Widget, x: Int, y: Int) {
        if hasSelection, selection.contains(id) {
            openSelectionMenu(from: row, x: x, y: y)
            return
        }
        guard let (task, _) = listAndTask(id) else { return }
        let menu = MenuPopover()
        menu.item("Edit…") { [weak self] in self?.open(id) }
        if canAddSubtasks, task.parent == nil, !task.isCompleted {
            menu.item("Add Subtask") { [weak self] in self?.openSubtaskField(under: id) }
        }
        if !task.isCompleted {
            menu.separator()
            for choice in DueDateChoice.allCases {
                menu.item("Schedule \(choice.title)") { [weak self] in self?.schedule([task], on: choice.date()) }
            }
            if task.dueDate != nil {
                menu.item("No Scheduled Date") { [weak self] in self?.schedule([task], on: nil) }
            }
        }
        let commands = TaskMoveCommand.allCases.filter { canMove(task, $0) }
        if !commands.isEmpty { menu.separator() }
        for command in commands {
            menu.item(command.title) { [weak self] in _ = self?.move(id, command) }
        }
        let lists = task.parent == nil ? state.moveDestinationLists(for: task, in: pane) : []
        if !lists.isEmpty {
            menu.separator()
            menu.item("Move to List…") { [weak self, weak row] in
                guard let self, let row else { return }
                openMoveMenu([task], lists: lists, from: row, x: x, y: y)
            }
        }
        menu.separator()
        menu.item("Delete…") { [weak self] in self?.askToDelete([task]) }
        menu.open(from: row, x: x, y: y)
    }

    private func openMoveMenu(_ tasks: [TaskItem], lists: [TaskList], from parent: Widget, x: Int?, y: Int?) {
        let menu = MenuPopover()
        menu.header("Move to")
        for list in lists {
            menu.item(list.title) { [weak self] in self?.move(tasks, to: list.id) }
        }
        menu.open(from: parent, x: x, y: y)
    }

    private func move(_ tasks: [TaskItem], to listID: String) {
        withTasks(tasks) { state, tasks, pane in _ = await state.moveTasks(tasks, toList: listID, from: pane) }
    }

    private func schedule(_ tasks: [TaskItem], on date: Date?) {
        withTasks(tasks) { state, tasks, pane in
            for var task in tasks where !task.isCompleted {
                task.dueDate = date
                await state.updateTask(task, in: pane)
            }
        }
    }

    // MARK: - New subtasks

    private func openSubtaskField(under id: String) {
        guard let (task, listID) = listAndTask(id) else { return }
        if newSubtaskRow != state.firstID(ofTask: task.id) { saveTypedSubtask() }
        closeSearch()
        pane.searchText = ""
        pane.expandTask(task.id)
        newSubtaskRow = state.firstID(ofTask: task.id)
        newSubtaskListID = listID
        show()
        // A menu that closes gives the focus back first.
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            active.focusSubtaskField()
        }
    }

    /// Before its field goes some other way than by Escape.
    func saveTypedSubtask() {
        guard let newSubtaskRow else { return }
        let title = typedSubtask.trimmingCharacters(in: .whitespacesAndNewlines)
        typedSubtask = ""
        guard !title.isEmpty else { return }
        let (parent, listID) = state.locateTask(newSubtaskRow, lastListID: newSubtaskListID)
        // The settings list may just have been hidden, its tasks with it.
        guard parent != nil || state.isHiddenSettingsList(listID) else { return }
        state.saveNewTask(title: title, parentID: parent?.id ?? newSubtaskRow, listID: listID, isLast: true)
    }

    /// Typed for a task that is not added yet.
    var hasNewTask: Bool { !newTask.isEmpty }

    private func closeSubtaskField() {
        guard newSubtaskRow != nil else { return }
        newSubtaskRow = nil
        typedSubtask = ""
        show()
    }

    private func addSubtask(_ title: String) async -> Bool {
        guard let newSubtaskRow, let (parent, _) = listAndTask(newSubtaskRow),
              let task = await state.addSubtask(title: title, parentId: parent.id, in: pane)
        else { return false }
        flash(task.id)
        return true
    }

    /// Lights a new task's row up, once it is there.
    private func flash(_ taskID: String) {
        newRows.insert(state.firstID(ofTask: taskID))
        flashNewRows()
    }

    private func flashNewRows() {
        for id in newRows.intersection(active.taskIDs) {
            newRows.remove(id)
            active.flash(id)
        }
    }

    /// Under the task with the focus, or the only one selected.
    func startNewSubtask() {
        guard selection.count == 1, let id = selection.first, let (task, _) = listAndTask(id),
              canAddSubtasks, task.parent == nil, !task.isCompleted
        else { return }
        openSubtaskField(under: id)
    }

    // MARK: - Dragging

    private func dragBegan(_ id: String) {
        let ids = hasSelection && selection.contains(id) ? selectedIDs : [id]
        Self.drag = Drag(source: self, ids: ids)
    }

    /// Where the pointer is, in the list of open tasks.
    private var dragY: Double = 0

    private func dragged(toX _: Double, y: Double) -> Bool {
        let adjustment = scroll.verticalAdjustment
        // Near an edge the list scrolls on.
        if y < 32 { adjustment.value -= 12 } else if y > Double(scroll.height) - 32 { adjustment.value += 12 }
        dragY = y - active.list.offset(in: scroll).y
        guard let drag = Self.drag, let source = drag.source else { return false }
        if source === self {
            let place = place(of: drag)
            let canMove = place.flatMap { reorderDestination(drag, at: $0) } != nil
            showDrop(canMove ? place : nil)
            return canMove
        }
        let canMove = listToMove(drag, from: source) != nil
        content.setClass("drop-list", canMove)
        return canMove
    }

    private func showDrop(_ place: TaskRowDrop?) {
        active.markDrop(place)
        if place == nil { content.removeCSSClass("drop-list") }
    }

    private func dropped() -> Bool {
        showDrop(nil)
        guard let drag = Self.drag, let source = drag.source else { return false }
        if source === self {
            guard let destination = place(of: drag).flatMap({ reorderDestination(drag, at: $0) }) else { return false }
            withTask(drag.ids[0]) { state, task, pane in
                await state.moveTask(task, toParent: destination.parentID, after: destination.previousTaskID, in: pane)
            }
        } else {
            guard let listID = listToMove(drag, from: source) else { return false }
            source.move(drag.ids.compactMap { source.listAndTask($0)?.task }, to: listID)
        }
        return true
    }

    private func place(of drag: Drag) -> TaskRowDrop? {
        guard drag.ids.count == 1, state.canReorderTasks(in: pane), !pane.isSearching else { return nil }
        return active.drop(atY: dragY) { reorderDestination(drag, at: .onto(row: $0)) != nil }
    }

    private func reorderDestination(_ drag: Drag, at place: TaskRowDrop) -> TaskMoveDestination? {
        guard let (task, _) = listAndTask(drag.ids[0]), activeRows.count == active.shownIDs.count else { return nil }
        return place.destination(
            of: task, in: activeRows, entries: activeEntries,
            hasSubtasks: siblings(of: [task]).contains { $0.parent == task.id },
            // That of the pane's lists says nothing about a view.
            reversed: pane.selectedViewID == nil && pane.isSortReversed,
            listIDs: pane.selectedViewID == nil ? nil : pane.viewListIDByTaskID
        )
    }

    /// The list of this pane, if the dragged tasks can go there.
    private func listToMove(_ drag: Drag, from source: ListPaneView) -> String? {
        guard pane.selectedViewID == nil, let listID = pane.selectedListId else { return nil }
        let tasks = drag.ids.compactMap { source.listAndTask($0)?.task }
        guard tasks.contains(where: { $0.parent == nil }) else { return nil }
        return state.bulkMoveDestinations(for: tasks, in: source.pane).contains { $0.id == listID } ? listID : nil
    }

    // MARK: - Lists

    func openPicker() {
        let menu = MenuPopover()
        let entries = TaskListPicker.entries(
            taskLists: state.taskLists, accounts: state.accounts, savedViews: state.savedViews
        )
        for entry in entries {
            switch entry {
            case let .header(title, toolTip, colorHex, iconName):
                let badge = colorHex.map { AccountBadge(iconName: iconName, colorHex: $0) }
                menu.header(title, badge: badge, tooltip: toolTip)
            case let .list(id, title):
                let isShown = pane.selectedViewID == nil && id == pane.selectedListId
                menu.item(
                    title, isChecked: isShown, count: state.openTaskCount(ofListID: id),
                    isPending: state.isPending(listID: id),
                    iconName: state.settingsSync.isSettingsList(id) ? "emblem-system-symbolic" : nil
                ) { [weak self] in
                    self?.select(id)
                }
            case .fixedView(let fixed):
                let view = state.view(fixed)
                menu.item(
                    view.name, isChecked: fixed.id == pane.selectedViewID,
                    // None on Completed, whose number only grows.
                    count: view.show == .completed ? nil : state.openTaskCount(of: view), iconName: fixed.iconName
                ) { [weak self] in self?.select(viewID: fixed.id) }
            case let .view(id, title):
                let view = state.savedViews.first { $0.id == id }
                menu.item(
                    title, isChecked: id == pane.selectedViewID, count: view.flatMap(state.openTaskCount(of:))
                ) { [weak self] in self?.select(viewID: id) }
            case .separator: menu.separator()
            case let .newList(accountID, title):
                // Named only with two or more accounts.
                let account = state.accounts.first { $0.id == accountID }
                menu.item(title, badge: account.map { AccountBadge($0) }) { [weak self] in
                    self?.askForNewList(accountID: accountID)
                }
            case let .newView(title):
                menu.item(title) { [weak self] in self?.editView(nil) }
            }
        }
        addShownItems(to: menu)
        menu.open(from: picker)
    }

    /// Edit and Delete for the view shown, or Rename and Delete for the list.
    private func addShownItems(to menu: MenuPopover) {
        if canSort, let view = state.savedView(in: pane) {
            menu.separator()
            menu.item(SavedViewPresentation.editMenuTitle) { [weak self] in self?.editView(view) }
            menu.item(SavedViewPresentation.deleteMenuTitle) { [weak self] in self?.delete(view) }
            return
        }
        guard pane.selectedViewID == nil, let list = state.selectedList(in: pane) else { return }
        menu.separator()
        menu.item(
            TaskListManagementPresentation.renameMenuTitle, isEnabled: state.canManageTaskList(list.id)
        ) { [weak self] in self?.rename(list) }
        menu.item(
            TaskListManagementPresentation.deleteMenuTitle, isEnabled: state.canDeleteTaskList(list.id),
            note: state.isDefaultTaskList(list.id) ? TaskListManagementPresentation.defaultListDeleteNote : nil
        ) { [weak self] in self?.delete(list) }
    }

    private func select(_ listID: String) {
        nameField.leave { [self] in
            closeSearch()
            clearSelection()
            Task { await state.selectList(listID, in: pane) }
        }
    }

    private func select(viewID: UUID) {
        nameField.leave { [self] in
            closeSearch()
            clearSelection()
            Task { await state.selectView(viewID, in: pane) }
        }
    }

    private func editView(_ view: SavedView?) {
        let dialog = ViewEditorDialog(state: state, view: view) { [weak self] saved in
            if view == nil { self?.select(viewID: saved.id) }
        }
        dialog.present(over: window.window)
    }

    private func delete(_ view: SavedView) {
        Task {
            guard await Questions.confirm(
                SavedViewPresentation.deleteTitle(view), detail: SavedViewPresentation.deleteDetail,
                button: "Delete View", over: window.window
            ) else { return }
            state.deleteView(view.id)
        }
    }

    private func askForNewList(accountID: String?) {
        nameField.open(renaming: nil) { [weak self] title in
            guard let self else { return }
            closeSearch()
            clearSelection()
            newTask.focus()
            Task { await state.createTaskList(title: title, in: pane, accountID: accountID) }
        }
    }

    /// The same in every pane, in the Mac's order. First come the things that a
    /// small window here has no buttons or fields for.
    private func openMenu() {
        let menu = MenuPopover()
        if !room.hasHeaderButtons {
            if room.isCramped, canAddTasks { menu.item("New Task", keys: "<Control>n") { [weak self] in self?.startNewTask() } }
            if !showsSearch { menu.item("Search", keys: "<Control>f") { [weak self] in self?.toggleSearch() } }
            menu.item("Refresh", keys: "<Control>r") { [weak self] in self?.window.refresh() }
            if canSort { menu.submenu("Sort by") { addSortItems(to: $0) } }
            menu.separator()
        }
        window.addItems(for: window.panes.id(of: self), to: menu)
        menu.open(from: menuButton)
    }

    private func openSortMenu(from button: Widget) {
        let menu = MenuPopover()
        addSortItems(to: menu)
        menu.open(from: button)
    }

    private func addSortItems(to menu: MenuPopover) {
        if let view = state.savedView(in: pane) {
            for sort in SavedViewSort.allCases {
                menu.item(sort.displayName, isChecked: view.sort == sort) { [state, pane] in
                    state.setViewSort(sort, in: pane)
                }
            }
            menu.separator()
            menu.item("Reverse order", isChecked: view.isSortReversed) { [state, pane] in
                state.setViewSortReversed(!view.isSortReversed, in: pane)
            }
            menu.item("Show Completed Tasks", isChecked: view.showsCompleted) { [weak self] in self?.toggleShowsCompleted() }
        } else {
            for order in TaskSortOrder.allCases {
                menu.item(order.displayName, isChecked: pane.sortOrder == order) { [state, pane] in
                    state.setSortOrder(order, in: pane)
                }
            }
            menu.separator()
            menu.item("Reverse order", isChecked: pane.isSortReversed) { [state, pane] in
                state.setSortReversed(!pane.isSortReversed, in: pane)
            }
        }
    }

    private func rename(_ list: TaskList) {
        nameField.open(renaming: list.title) { [weak self] title in
            guard let self else { return }
            focusTasks()
            Task { _ = await state.renameTaskList(list.id, to: title) }
        }
    }

    private func delete(_ list: TaskList) {
        Task {
            // Google is asked first how much would be deleted.
            guard let summary = await state.deletionSummary(forList: list.id),
                  await Questions.ask(TaskListManagementPresentation.deleteAlert(for: summary), over: window.window)?.role == .destructive
            else { return }
            _ = await state.deleteTaskList(summary.listID)
        }
    }

    // MARK: - Search

    /// Goes to the field; where that only shows for a search, a second time
    /// closes it.
    func toggleSearch() {
        if isSearchOpen, !showsSearch {
            closeSearch()
        } else {
            isSearchOpen = true
            show()
            _ = searchField.grabFocus()
        }
    }

    private func closeSearch() {
        guard isSearchOpen || !searchField.text.isEmpty else { return }
        isSearchOpen = false
        shownSearch = ""
        searchField.text = ""
        pane.searchText = ""
        show()
    }
}

extension FixedView {
    /// As on the other devices, among the desktop's own icons.
    var iconName: String {
        switch self {
        case .today: "x-office-calendar-symbolic"
        case .scheduled: "alarm-symbolic"
        case .all: "folder-symbolic"
        case .completed: "checkbox-checked-symbolic"
        }
    }
}
