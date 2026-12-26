import Adwaita
import Foundation
import Security

/// The one window: the sign-in page, or a list's tasks. In a small window the
/// rows are one line each, and below that the fields around them go too.
@MainActor
final class MainWindow {
    private enum DefaultsKey {
        static let width = "ubuntuWindowWidth"
        static let height = "ubuntuWindowHeight"
        static let showsCompleted = "ubuntuShowsCompleted"
    }

    let window: ApplicationWindow
    private let state: AppState
    private let userDefaults: UserDefaults
    private let quit: @MainActor () -> Void
    private let pages = Stack()
    private let signInPage: SignInPage

    private let header = HeaderBar()
    private let toolbar = ToolbarView()
    private let picker = Button().cssClass(.flat)
    private let pickerBadge = AccountBadge(iconName: nil, colorHex: nil)
    private let pickerTitle = Label("").cssClass(.heading)
    private let count = Label("").cssClass(.dimLabel)
    private let menuButton = Button(icon: .viewMore).cssClass(.flat)
    private let searchButton = Button(icon: .editFind).cssClass(.flat)
    private let searchField = SearchEntry()
    private let newTask = Entry(placeholder: "Add a task")
    private let empty = StatusPage()
    private let retry = Button(label: "Try Again").cssClass(.pill).halign(.center)
    private let completedToggle = Button(label: "").cssClass(.flat).halign(.center)
    private let statusLine = Box(orientation: .horizontal, spacing: 8)
    private let statusText = Label("").cssClass(.caption).halign(.start).hexpand()
    private let statusButton = Button(label: "").cssClass(.flat)
    private var active: TaskSectionView?
    private var completed: TaskSectionView?

    private var observing: Observing?
    private var editor: TaskEditorView?
    private var accounts: AccountsDialog?
    private var tier: TaskLayoutTier = .compact
    /// Too small for more than the list's name and its tasks.
    private var isCramped = false
    private var isSearchOpen = false
    /// Opened from the menu or by key where there is no room for it.
    private var isNewTaskOpen = false
    private var showsCompleted: Bool {
        didSet { userDefaults.set(showsCompleted, forKey: DefaultsKey.showsCompleted) }
    }
    private var lastRefresh = Date.distantPast
    private var isClosing = false

    private var pane: TaskListPane { state.primaryPane }

    init(application: Application, state: AppState, options: LaunchOptions, quit: @escaping @MainActor () -> Void) {
        self.state = state
        self.quit = quit
        userDefaults = options.isTesting ? UserDefaults(suiteName: "TaskMenu.TestingWindow") ?? .standard : .standard
        showsCompleted = userDefaults.bool(forKey: DefaultsKey.showsCompleted)
        let savedWidth = userDefaults.integer(forKey: DefaultsKey.width)
        let savedHeight = userDefaults.integer(forKey: DefaultsKey.height)
        window = ApplicationWindow(
            application: application,
            title: "TaskMenu",
            width: options.size?.width ?? (savedWidth > 0 ? savedWidth : 500),
            height: options.size?.height ?? (savedHeight > 0 ? savedHeight : 620)
        )
        window.setSizeRequest(width: 200, height: 120)
        signInPage = SignInPage(state: state)
        makePage()
        pages.addNamed(signInPage.widget, name: "sign-in")
        pages.addNamed(toolbar, name: "tasks")
        window.setContent(pages)
        addShortcuts()

        toolbar.onSizeAllocate { [weak self] width, height in self?.resized(width: width, height: height) }
        window.onCloseRequest { [weak self] in
            self?.close()
            return true
        }
        window.onNotify(.custom("is-active")) { [weak self] in
            guard let self, window.isActive else { return }
            refreshIfStale()
        }
        observing = Observing { [weak self] in self?.show() }
    }

    func present() { window.present() }

    // MARK: - Building

    private func makePage() {
        pickerTitle.ellipsize = .end
        let pickerContent = Box(orientation: .horizontal, spacing: 4)
        pickerContent.appendAll([pickerBadge.widget, pickerTitle, Image(icon: .custom("pan-down-symbolic"))])
        picker.child = pickerContent
        picker.onClicked { [weak self] in self?.openPicker() }
        menuButton.setAccessibleLabel("Main Menu")
        menuButton.onClicked { [weak self] in self?.openMenu() }
        searchButton.setAccessibleLabel("Search")
        searchButton.onClicked { [weak self] in self?.toggleSearch() }
        header.titleWidget = Label("")
        header.packStart(picker)
        header.packEnd(menuButton)
        header.packEnd(searchButton)
        header.packEnd(count)

        searchField.placeholderText = "Search"
        searchField.setMargins(6)
        searchField.onSearchChanged { [weak self] in
            guard let self else { return }
            pane.searchText = searchField.text
        }
        searchField.onStopSearch { [weak self] in self?.closeSearch() }

        let actions = TaskSectionView.Actions(
            open: { [weak self] in self?.open($0) },
            toggle: { [weak self] id in self?.withTask(id) { state, task in await state.toggleTask(task) } },
            fold: { [weak self] in self?.fold($0) },
            menu: { [weak self] in self?.openRowMenu($0, from: $1, x: $2, y: $3) },
            delete: { [weak self] in self?.askToDelete($0) }
        )
        let active = TaskSectionView(actions: actions)
        let completed = TaskSectionView(actions: actions)
        self.active = active
        self.completed = completed
        completedToggle.setMargins(6)
        completedToggle.onClicked { [weak self] in
            guard let self else { return }
            showsCompleted.toggle()
            show()
        }
        retry.onClicked { [weak self] in self?.refresh() }
        empty.child = retry
        empty.addCSSClass(.compact)
        let content = Box(orientation: .vertical)
        content.appendAll([active.list, empty, completedToggle, completed.list])
        let scroll = ScrolledWindow(child: content).vexpand()
        scroll.setPolicy(horizontal: .never, vertical: .automatic)

        newTask.setMargins(12)
        newTask.onActivate { [weak self] in self?.addTask() }
        statusText.ellipsize = .end
        statusLine.marginStart = 12
        statusLine.marginEnd = 6
        statusLine.appendAll([statusText, statusButton])
        statusButton.onClicked { [weak self] in self?.statusAction() }

        toolbar.addTopBar(header)
        toolbar.addTopBar(searchField)
        toolbar.setContent(scroll)
        // Above the field, which stays in place when the line comes and goes.
        toolbar.addBottomBar(statusLine)
        toolbar.addBottomBar(newTask)
    }

    private func addShortcuts() {
        let shortcuts: [(String, @MainActor (MainWindow) -> Void)] = [
            ("<Control>n", { $0.startNewTask() }),
            ("<Control>f", { $0.toggleSearch() }),
            ("<Control>r", { $0.refresh() }),
            ("<Control>l", { $0.openPicker() }),
            ("<Control>q", { $0.close() }),
            ("<Control>w", { $0.close() }),
        ]
        for (keys, action) in shortcuts {
            window.addKeyboardShortcut(keys) { [weak self] in
                guard let self else { return false }
                action(self)
                return true
            }
        }
    }

    private func resized(width: Int, height: Int) {
        let size = CGSize(width: width, height: height)
        let tier = TaskLayoutTier.tier(for: size, previous: tier)
        let isCramped = width < 300 || height < 260
        guard tier != self.tier || isCramped != self.isCramped else { return }
        // Not inside GTK's layout pass.
        Task { @MainActor in
            self.tier = tier
            self.isCramped = isCramped
            self.show()
        }
    }

    // MARK: - Showing

    /// Reads everything it shows from `state`, so it runs again when any of
    /// that changes.
    private func show() {
        guard state.isSignedIn else {
            pages.visibleChildName = "sign-in"
            return
        }
        pages.visibleChildName = "tasks"
        pickerTitle.text = state.selectedList(in: pane)?.title ?? "TaskMenu"
        let account = state.paneAccount(pane)
        picker.tooltipText = account.map { $0.shortName == nil ? $0.displayName : "\($0.displayName) · \($0.email ?? "")" }
        pickerBadge.widget.visible = account != nil
        pickerBadge.show(iconName: account?.iconName, colorHex: account?.colorHex)

        let isFiltering = pane.isSearching
        let rows = TaskRows(state: state, pane: pane)
        let parents = rows.parentIDs
        let folded = isFiltering ? [] : pane.collapsedTaskIDs
        let model: @MainActor (TaskListTaskEntry) -> TaskRowModel = { [state, pane, tier] entry in
            TaskRowModel(
                entry: entry, state: state, pane: pane,
                isParent: !isFiltering && parents.contains(entry.task.id),
                showsNotes: !tier.isTiny
            )
        }
        active?.show(rows.active(folding: folded).map(model), isTiny: tier.isTiny)
        let showsDone = showsCompleted || isFiltering
        completed?.show(showsDone ? rows.completed.map(model) : [], isTiny: tier.isTiny)
        completedToggle.visible = !rows.completed.isEmpty && !isFiltering && !isCramped
        completedToggle.label = showsCompleted ? "Hide Completed" : "Show \(rows.completed.count) Completed"

        count.text = isFiltering
            ? searchResultCountText(state.searchMatchCount(in: pane))
            : "\(rows.active.filter { !$0.task.isCompleted }.count)"
        showEmpty(rows.active.isEmpty && !(showsDone && !rows.completed.isEmpty))
        showStatus()

        searchButton.visible = !isCramped
        searchField.visible = isSearchOpen
        newTask.visible = !isCramped || isNewTaskOpen
        // Without room for all three buttons, Close stays.
        header.decorationLayout = isCramped ? ":close" : nil
    }

    private func showEmpty(_ isEmpty: Bool) {
        empty.visible = isEmpty
        guard isEmpty else { return }
        retry.visible = false
        empty.description = nil
        switch EmptyTaskList.reason(in: state, pane: pane) {
        case .loading: empty.title = "Loading…"
        case .noSearchResults: empty.title = "No results"
        case .noTasks: empty.title = "No open tasks"
        case .notLoaded, .noLists, .signInAgain:
            empty.title = state.isLoading ? "Loading…" : "Tasks not loaded"
            retry.visible = !state.isLoading
        }
    }

    /// An error, changes waiting to sync, or being offline.
    private func showStatus() {
        if let error = state.errorMessage {
            statusText.text = error
            statusText.tooltipText = error
            statusText.addCSSClass(.error)
            statusButton.label = "Dismiss"
            statusButton.visible = true
        } else if let line = state.statusLine(compact: isCramped) {
            statusText.text = line.text
            statusText.tooltipText = line.text
            statusText.removeCSSClass(.error)
            statusButton.visible = line.action != nil
            statusButton.label = line.action == .cancelSignOut ? "Cancel" : "Review"
        } else if let failure = SecretStore.saveFailure {
            statusText.text = "Sign-in not saved: the password store refused"
            statusText.tooltipText = "\(failure)\nYou will have to sign in again next time."
            statusText.removeCSSClass(.error)
            statusButton.visible = false
        } else {
            statusLine.visible = false
            return
        }
        statusLine.visible = true
    }

    private func statusAction() {
        if state.errorMessage != nil {
            state.errorMessage = nil
        } else if state.statusLine()?.action == .cancelSignOut {
            state.cancelPendingSignOut()
        } else {
            Task { await reviewConflicts() }
        }
    }

    // MARK: - Tasks

    private func listAndTask(_ id: String) -> (task: TaskItem, listID: String)? {
        guard let selected = pane.selectedListId else { return nil }
        let (task, listID) = state.locateTask(id, lastListID: selected)
        return task.map { ($0, listID) }
    }

    private func withTask(_ id: String, _ action: @escaping @MainActor (AppState, TaskItem) async -> Void) {
        guard let (task, _) = listAndTask(id) else { return }
        editor?.save()
        Task { await action(state, task) }
    }

    private func open(_ id: String) {
        guard editor == nil, let (task, listID) = listAndTask(id) else { return }
        let editor = TaskEditorView(task: task, listID: listID, state: state) { [weak self] in self?.editor = nil }
        self.editor = editor
        editor.present(over: window, inOwnWindow: isCramped)
    }

    private func fold(_ id: String) {
        guard let (task, _) = listAndTask(id) else { return }
        pane.toggleCollapsed(task.id)
    }

    private func addTask() {
        let title = newTask.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            isNewTaskOpen = false
            show()
            return
        }
        newTask.text = ""
        Task {
            // Google refused it: the title is still there to try again.
            if await state.addTask(title: title, in: pane) == nil, newTask.text.isEmpty { newTask.text = title }
        }
    }

    private func startNewTask() {
        guard state.isSignedIn else { return }
        isNewTaskOpen = true
        show()
        _ = newTask.grabFocus()
    }

    private func askToDelete(_ id: String) {
        guard let (task, _) = listAndTask(id) else { return }
        Task {
            guard await Questions.confirmDelete(title: task.title, over: window) else { return }
            withTask(id) { state, task in await state.deleteTask(task) }
        }
    }

    private func openRowMenu(_ id: String, from row: Widget, x: Int, y: Int) {
        guard let (task, _) = listAndTask(id) else { return }
        let menu = MenuPopover()
        menu.item("Edit…") { [weak self] in self?.open(id) }
        if task.parent == nil, !task.isCompleted {
            menu.item("Add Subtask…") { [weak self] in self?.askForSubtask(of: id) }
        }
        if !task.isCompleted {
            menu.separator()
            for choice in DueDateChoice.allCases {
                menu.item("Schedule \(choice.title)") { [weak self] in self?.schedule(id, on: choice.date()) }
            }
            if task.dueDate != nil {
                menu.item("No Scheduled Date") { [weak self] in self?.schedule(id, on: nil) }
            }
        }
        if state.canReorderTasks(in: pane), !pane.isSearching {
            let commands = TaskMoveCommand.allCases.filter {
                taskMoveDestination(for: $0, taskID: task.id, in: pane.tasks, rootsReversed: pane.isSortReversed) != nil
            }
            if !commands.isEmpty { menu.separator() }
            for command in commands {
                menu.item(command.title) { [weak self] in
                    self?.withTask(id) { state, task in await state.moveTask(task, by: command) }
                }
            }
        }
        let lists = task.parent == nil ? state.moveDestinationLists(for: task, in: pane) : []
        if !lists.isEmpty {
            menu.separator()
            menu.item("Move to List…") { [weak self, weak row] in
                guard let row else { return }
                self?.openMoveMenu(id, lists: lists, from: row, x: x, y: y)
            }
        }
        menu.separator()
        menu.item("Delete…") { [weak self] in self?.askToDelete(id) }
        menu.open(from: row, x: x, y: y)
    }

    private func openMoveMenu(_ id: String, lists: [TaskList], from row: Widget, x: Int, y: Int) {
        let menu = MenuPopover()
        menu.header("Move to")
        for list in lists {
            menu.item(list.title) { [weak self] in
                self?.withTask(id) { state, task in await state.moveTask(task, toList: list.id) }
            }
        }
        menu.open(from: row, x: x, y: y)
    }

    private func schedule(_ id: String, on date: Date?) {
        withTask(id) { state, task in
            var task = task
            task.dueDate = date
            await state.updateTask(task)
        }
    }

    private func askForSubtask(of id: String) {
        Task {
            guard let title = await Questions.text("New Subtask", button: "Add", over: window),
                  let (task, _) = listAndTask(id)
            else { return }
            _ = await state.addSubtask(title: title, parentId: task.id, in: pane)
        }
    }

    // MARK: - Lists

    private func openPicker() {
        guard state.isSignedIn else { return }
        let menu = MenuPopover()
        for entry in TaskListPicker.entries(taskLists: state.taskLists, accounts: state.accounts) {
            switch entry {
            case let .header(title, toolTip, colorHex, iconName):
                let badge = colorHex.map { AccountBadge(iconName: iconName, colorHex: $0) }
                menu.header(title, badge: badge, tooltip: toolTip)
            case let .list(id, title):
                let count = state.openTaskCount(ofListID: id)
                menu.item(title, isChecked: id == pane.selectedListId, count: count) { [weak self] in self?.select(id) }
            case .separator: menu.separator()
            case let .newList(accountID, title):
                menu.item(title) { [weak self] in self?.askForNewList(accountID: accountID) }
            case .view, .newView: break
            }
        }
        menu.open(from: picker)
    }

    private func select(_ listID: String) {
        closeSearch()
        Task { await state.selectList(listID, in: pane) }
    }

    private func askForNewList(accountID: String?) {
        Task {
            guard let title = await Questions.text("New List", button: "Create", over: window) else { return }
            await state.createTaskList(title: title, in: pane, accountID: accountID)
        }
    }

    private func openMenu() {
        let menu = MenuPopover()
        menu.item("New Task") { [weak self] in self?.startNewTask() }
        menu.item("Search") { [weak self] in self?.toggleSearch() }
        menu.item("Refresh") { [weak self] in self?.refresh() }
        menu.separator()
        menu.header("Sort by")
        for order in TaskSortOrder.allCases {
            menu.item(order.displayName, isChecked: pane.sortOrder == order) { [state, pane] in
                state.setSortOrder(order, in: pane)
            }
        }
        menu.item("Reverse order", isChecked: pane.isSortReversed) { [state, pane] in
            state.setSortReversed(!pane.isSortReversed, in: pane)
        }
        menu.separator()
        menu.item("Show completed", isChecked: showsCompleted) { [weak self] in
            self?.showsCompleted.toggle()
            self?.show()
        }
        menu.item("Show notes", isChecked: state.notesPreviewEnabled) { [state] in state.notesPreviewEnabled.toggle() }
        menu.item("Format notes", isChecked: state.markdownNotesEnabled) { [state] in state.markdownNotesEnabled.toggle() }
        if let list = state.selectedList(in: pane) {
            menu.separator()
            menu.item("Rename List…", isEnabled: state.canManageTaskList(list.id)) { [weak self] in self?.rename(list) }
            menu.item("Delete List…", isEnabled: state.canDeleteTaskList(list.id)) { [weak self] in self?.delete(list) }
        }
        menu.separator()
        menu.item("Accounts…") { [weak self] in self?.openAccounts() }
        menu.item("Quit") { [weak self] in self?.close() }
        menu.open(from: menuButton)
    }

    private func rename(_ list: TaskList) {
        Task {
            guard let title = await Questions.text("Rename List", initial: list.title, button: "Rename", over: window)
            else { return }
            _ = await state.renameTaskList(list.id, to: title)
        }
    }

    private func delete(_ list: TaskList) {
        Task {
            // Google is asked first how much would be deleted.
            guard let summary = await state.deletionSummary(forList: list.id),
                  await Questions.confirm(
                      TaskListManagementPresentation.deleteConfirmationTitle(for: summary),
                      detail: TaskListManagementPresentation.deleteConfirmationDetail(for: summary),
                      button: "Delete",
                      over: window
                  )
            else { return }
            _ = await state.deleteTaskList(summary.listID)
        }
    }

    private func openAccounts() {
        guard accounts == nil else { return }
        let dialog = AccountsDialog(state: state)
        accounts = dialog
        dialog.present(over: window) { [weak self] in self?.accounts = nil }
    }

    // MARK: - Search

    private func toggleSearch() {
        guard state.isSignedIn else { return }
        if isSearchOpen {
            closeSearch()
        } else {
            isSearchOpen = true
            show()
            _ = searchField.grabFocus()
        }
    }

    private func closeSearch() {
        guard isSearchOpen else { return }
        isSearchOpen = false
        searchField.text = ""
        pane.searchText = ""
        show()
    }

    // MARK: - Sync

    private func refresh() {
        editor?.save()
        lastRefresh = Date()
        Task { await state.refreshEverything() }
    }

    /// On return to the window, unless it has just been done.
    private func refreshIfStale() {
        guard state.isSignedIn, Date().timeIntervalSince(lastRefresh) > 30 else { return }
        refresh()
    }

    /// Goes through the changes that clash with one made elsewhere.
    private func reviewConflicts() async {
        var last: UUID?
        // Still first when keeping it failed: don't ask the same again.
        while let conflict = state.pendingEditConflicts.first, conflict.id != last {
            last = conflict.id
            let question = PendingEditPresentation.conflictAlert(
                for: conflict, accountEmail: state.accountEmail(for: conflict)
            )
            var choices = [Questions.Choice(id: "googles", title: question.keepGooglesTitle)]
            if let keepMine = question.keepMineTitle {
                choices.append(.init(id: "mine", title: keepMine, appearance: .suggested))
            }
            let answer = await Questions.ask(
                question.messageText, detail: question.informativeText,
                choices: choices, cancelTitle: question.laterTitle, over: window
            )
            guard answer != Questions.cancel else { return }
            await state.resolveConflict(conflict.id, keepingMine: answer == "mine")
        }
    }

    // MARK: - Closing

    /// Closing the window ends the app, once what is typed is saved.
    private func close() {
        guard !isClosing else { return }
        isClosing = true
        editor?.save()
        if !window.isMaximized {
            userDefaults.set(window.width, forKey: DefaultsKey.width)
            userDefaults.set(window.height, forKey: DefaultsKey.height)
        }
        window.visible = false
        Task {
            await state.waitForTaskCacheSave()
            quit()
        }
    }
}
