import Adwaita
import CAdwaita
import Foundation
import Security

/// The one window: the sign-in page, or tasks. With room for it, a second
/// list and the open task are beside the first. In a small window the rows
/// are one line each, and below that the fields around them go too.
/// The task panel under the top bar's icon is a second one, with its own size.
@MainActor
final class MainWindow {
    private enum DefaultsKey {
        static let width = "ubuntuWindowWidth"
        static let height = "ubuntuWindowHeight"
        static let panelWidth = "ubuntuPanelWidth"
        static let panelHeight = "ubuntuPanelHeight"
        static let showsCompleted = "ubuntuShowsCompleted"
        /// How much of the width is left of the open task.
        static let listsShare = "ubuntuListsShare"
        static let twoListsShare = "ubuntuTwoListsShare"
        /// How much of the lists' width the first one has.
        static let firstListShare = "ubuntuFirstListShare"
    }

    /// What is side by side.
    private struct Layout: Equatable {
        var hasTwoLists = false
        var hasEditor = false
    }

    /// The narrowest a pane gets by dragging the line beside it.
    private static let narrowestPane = 230

    let window: ApplicationWindow
    private let state: AppState
    private let desktop: DesktopPresence
    /// Both need the add-on for GNOME.
    var onTop: WindowOnTop?
    var shortcut: DesktopShortcut?
    /// Closes when something else is clicked, and is never the only window.
    private let isPanel: Bool
    private let userDefaults: UserDefaults
    private let quit: @MainActor () -> Void
    private let pages = Stack()
    private let signInPage: SignInPage

    private let lists = Paned()
    private let columns = Paned()
    private var first: ListPaneView!
    private var second: ListPaneView!
    /// The lists with the editors over them, and the column for the open task.
    private var firstPages: EditorPages!
    private var secondPages: EditorPages!
    private var columnPages: EditorPages!
    private weak var lastUsed: ListPaneView?
    private let editorColumn = ToolbarView()
    private let noTask = StatusPage()
    private let statusLine = Box(orientation: .horizontal, spacing: 8)
    private let statusText = Label("").cssClass(.caption).halign(.start).hexpand()
    private let statusButton = Button(label: "").cssClass(.flat)
    private let statusMarks = StatusMarks()

    private var observations: [Observing] = []
    private var accounts: AccountsDialog?
    private var settings: SettingsDialog?
    private var syncQuestions: SettingsSyncQuestions?
    private(set) var tier: TaskLayoutTier = .compact
    /// Too small for more than the list's name and its tasks.
    private(set) var isCramped = false
    /// Too narrow for the number of tasks beside the list's name.
    private(set) var isNarrow = false
    private var layout = Layout()
    private var shownTextScale: String?
    var showsCompleted: Bool {
        didSet {
            userDefaults.set(showsCompleted, forKey: DefaultsKey.showsCompleted)
            showLists()
        }
    }
    private var lastRefresh = Date.distantPast
    private var isClosing = false
    /// Tells a line that was dragged from one that moved with the window.
    private var resizeCount = 0
    /// The lists get their widths once their column has its own.
    private var isPlacingLists = false

    init(
        application: Application, state: AppState, options: LaunchOptions, desktop: DesktopPresence,
        isPanel: Bool = false, quit: @escaping @MainActor () -> Void
    ) {
        self.state = state
        self.desktop = desktop
        self.isPanel = isPanel
        self.quit = quit
        userDefaults = options.isTesting ? UserDefaults(suiteName: "TaskMenu.TestingWindow") ?? .standard : SavingUserDefaults.app
        showsCompleted = userDefaults.bool(forKey: DefaultsKey.showsCompleted)
        let savedWidth = userDefaults.integer(forKey: isPanel ? DefaultsKey.panelWidth : DefaultsKey.width)
        let savedHeight = userDefaults.integer(forKey: isPanel ? DefaultsKey.panelHeight : DefaultsKey.height)
        window = ApplicationWindow(
            application: application,
            title: "TaskMenu",
            width: savedWidth > 0 ? savedWidth : isPanel ? 380 : options.size?.width ?? 500,
            height: savedHeight > 0 ? savedHeight : isPanel ? 520 : options.size?.height ?? 620
        )
        // As on the Mac.
        window.setSizeRequest(width: 160, height: 120)
        signInPage = SignInPage(state: state)
        first = ListPaneView(pane: state.primaryPane, state: state, window: self)
        second = ListPaneView(pane: state.secondaryPane, state: state, window: self)
        let makePages = { [weak self] (root: Widget, isColumn: Bool) in
            EditorPages(root: root, isColumn: isColumn, state: state) { self?.scale($0) }
        }
        (firstPages, secondPages) = (makePages(first.widget, false), makePages(second.widget, false))
        columnPages = makePages(editorColumn, true)
        makePage()
        // Else the window could not get narrower than the page for signing in.
        gtk_stack_set_hhomogeneous(pages.opaquePointer, 0)
        gtk_stack_set_vhomogeneous(pages.opaquePointer, 0)
        pages.addNamed(signInPage.widget, name: "sign-in")
        pages.addNamed(columns, name: "tasks")
        window.setContent(pages)
        addShortcuts()

        columns.onSizeAllocate { [weak self] width, height in self?.resized(width: width, height: height) }
        window.onCloseRequest { [weak self] in
            self?.close()
            return true
        }
        window.onNotify(.custom("is-active")) { [weak self] in
            guard let self else { return }
            if window.isActive {
                refreshIfStale()
            } else if isPanel {
                closeUnlessActive()
            }
        }
        if !isPanel { syncQuestions = SettingsSyncQuestions(state: state, window: window) }
        observations = [
            Observing { [weak self] in self?.show() },
            Observing { [weak self] in self?.showList(self?.first) },
            Observing { [weak self] in
                guard let self, state.sideBySideListsEnabled else { return }
                showList(second)
            },
        ]
    }

    /// Under Wayland a window comes to the front only with a token from the
    /// desktop, for a click outside the app; without one GNOME says "TaskMenu
    /// is ready" instead.
    func present(token: String? = nil) {
        if let token, !token.isEmpty {
            let pointer = UnsafeMutableRawPointer(window.widgetPointer).assumingMemoryBound(to: CAdwaita.GtkWindow.self)
            gtk_window_set_startup_id(pointer, token)
        }
        window.present()
    }

    /// The panel, by a click on its icon.
    func toggle() {
        if window.visible { close() } else { present() }
    }

    /// The panel, by a click on the dock, the top bar or the empty desktop.
    func dismiss() {
        if window.visible { close() }
    }

    /// Hides the window in use, else shows it, as on the Mac.
    func toggleByShortcut(token: String?) {
        guard window.visible, window.isActive else { return present(token: token) }
        if desktop.isIconShown { close() } else { window.minimize() }
    }

    /// The panel goes once another app is used, but not for a question or
    /// dialog of its own.
    private func closeUnlessActive() {
        Task {
            try? await Task.sleep(for: .milliseconds(150))
            guard window.visible, !hasFocus else { return }
            close()
        }
    }

    /// Whether this window or one opened over it has the focus.
    private var hasFocus: Bool {
        let own = UnsafeMutableRawPointer(window.widgetPointer).assumingMemoryBound(to: CAdwaita.GtkWindow.self)
        var next = gtk_application_get_windows(gtk_window_get_application(own))
        while let entry = next {
            var active = entry.pointee.data?.assumingMemoryBound(to: CAdwaita.GtkWindow.self)
            if let window = active, gtk_window_is_active(window) == 0 { active = nil }
            while let window = active {
                if window == own { return true }
                active = gtk_window_get_transient_for(window)
            }
            next = entry.pointee.next
        }
        return false
    }

    // MARK: - Building

    private func makePage() {
        statusText.ellipsize = .end
        statusLine.marginStart = 12
        statusLine.marginEnd = 6
        statusLine.appendAll([statusMarks.icon, statusText, statusMarks.progress, statusButton])
        statusButton.onClicked { [weak self] in self?.statusAction() }
        first.addStatus(statusLine)

        editorColumn.addTopBar(HeaderBar(title: "Task"))
        noTask.title = "No task selected"
        noTask.addCSSClass(.compact)
        editorColumn.setContent(noTask)

        lists.startChild = firstPages.widget
        columns.startChild = lists
        for paned in [lists, columns] {
            // The window may get narrower than its columns, and then has fewer.
            paned.shrinkStartChild = true
            paned.shrinkEndChild = true
            paned.onPositionChanged { [weak self, weak paned] in
                guard let paned, paned.endChild != nil, paned.width > 2 * Self.narrowestPane else { return }
                let range = Self.narrowestPane...(paned.width - Self.narrowestPane)
                let position = min(max(paned.position, range.lowerBound), range.upperBound)
                if position != paned.position { paned.position = position }
                self?.sharesMayHaveChanged()
            }
        }
    }

    private static let shortcuts: [(keys: [String], title: String, action: @MainActor (MainWindow) -> Void)] = [
        (["<Control>n"], "New task", { $0.uncoveredList.startNewTask() }),
        (["<Control><Shift>n"], "New subtask of the selected task", { $0.uncoveredList.startNewSubtask() }),
        (["<Control>f"], "Search", { $0.uncoveredList.toggleSearch() }),
        (["<Control>l"], "Choose a list or view", { $0.uncoveredList.openPicker() }),
        (["<Control>r", "F5"], "Refresh", { $0.refresh() }),
        (["<Control>d"], "Two lists", { $0.toggleTwoLists() }),
        (["F6"], "Go to the next column", { $0.focusNextColumn() }),
        (["<Control>plus", "<Control>equal", "<Control>KP_Add"], "Bigger text", { $0.state.increaseWindowTextSize() }),
        (["<Control>minus", "<Control>KP_Subtract"], "Smaller text", { $0.state.decreaseWindowTextSize() }),
        (["<Control>0", "<Control>KP_0"], "Normal text size", { $0.state.resetWindowTextSize() }),
        (["<Control>comma"], "Settings", { $0.openSettings() }),
        (["<Control>question", "<Control>slash"], "Keyboard shortcuts", { $0.openShortcuts() }),
        (["<Control>w"], "Close the window", { $0.close() }),
        (["<Control>q"], "Quit", { $0.quitApp() }),
    ]

    private func addShortcuts() {
        for shortcut in Self.shortcuts {
            for keys in shortcut.keys {
                window.addKeyboardShortcut(keys) { [weak self] in
                    guard let self, state.isSignedIn || keys == "<Control>q" || keys == "<Control>w" else { return false }
                    shortcut.action(self)
                    return true
                }
            }
        }
        // Text fields have their own use for these.
        for list in [first!, second!] {
            list.widget.addKeyboardShortcut("<Control>a") { [weak list] in
                list?.selectAll()
                return list != nil
            }
            list.widget.addKeyboardShortcut("Escape") { [weak self, weak list] in
                if list?.clearSelection() ?? false { return true }
                guard let self, isPanel else { return false }
                close()
                return true
            }
        }
    }

    // MARK: - Columns

    private func resized(width: Int, height: Int) {
        resizeCount += 1
        let size = CGSize(width: width, height: height)
        var tier = TaskLayoutTier.tier(for: size, previous: tier)
        // The panel shows dates and notes at any size, like the Mac's.
        if isPanel, tier.isTiny { tier = .compact }
        let isCramped = width < 300 || height < 260
        let isNarrow = width < 200
        guard tier != self.tier || isCramped != self.isCramped || isNarrow != self.isNarrow else { return }
        // Not inside GTK's layout pass.
        Task { @MainActor in
            self.tier = tier
            self.isCramped = isCramped
            self.isNarrow = isNarrow
            self.show()
            self.showLists()
        }
    }

    var hasEditorPane: Bool { layout.hasEditor }

    /// Whether the window is wide enough for a second list.
    private var hasRoomForTwoLists: Bool { tier == .wide || tier == .twoLists }

    private func layOut() {
        let hasTwoLists = state.sideBySideListsEnabled && hasRoomForTwoLists
        let new = Layout(hasTwoLists: hasTwoLists, hasEditor: tier == .twoLists || tier == .wide && !hasTwoLists)
        guard new != layout else { return }
        let (hadEditor, layoutHadTwoLists) = (layout.hasEditor, layout.hasTwoLists)
        layout = new
        if hadEditor, !new.hasEditor { columnPages.close() }
        if !hadEditor, new.hasEditor {
            // Goes on in the column.
            for list in [firstPages!, secondPages!] {
                guard let (task, listID) = list.openTask else { continue }
                list.close()
                if let task = state.locateTask(task.id, lastListID: listID).task { showBesideList(task, listID: listID) }
            }
        }
        if layoutHadTwoLists, !new.hasTwoLists { secondPages.close() }
        lists.endChild = new.hasTwoLists ? secondPages.widget : nil
        columns.endChild = new.hasEditor ? columnPages.widget : nil
        for (list, pages, start, end) in [
            (first!, firstPages!, true, !new.hasTwoLists && !new.hasEditor), (second!, secondPages!, false, !new.hasEditor),
        ] {
            list.showWindowButtons(start: start, end: end)
            pages.showWindowButtons(start: start, end: end)
        }
        resizeCount += 1
        if new.hasEditor {
            let share = new.hasTwoLists
                ? share(DefaultsKey.twoListsShare, default: 0.64) : share(DefaultsKey.listsShare, default: 0.5)
            columns.position = Int(Double(columns.width) * share)
        }
        guard new.hasTwoLists else { return }
        isPlacingLists = true
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            lists.position = Int(Double(lists.width) * share(DefaultsKey.firstListShare, default: 0.5))
            isPlacingLists = false
        }
    }

    private func sharesMayHaveChanged() {
        guard !isPlacingLists else { return }
        let count = resizeCount
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            if count == resizeCount { saveShares() }
        }
    }

    private func share(_ key: String, default normal: Double) -> Double {
        let saved = userDefaults.double(forKey: key)
        return saved > 0.1 && saved < 0.9 ? saved : normal
    }

    private func saveShares() {
        if layout.hasEditor, columns.width > 0 {
            userDefaults.set(
                Double(columns.position) / Double(columns.width),
                forKey: layout.hasTwoLists ? DefaultsKey.twoListsShare : DefaultsKey.listsShare
            )
        }
        if layout.hasTwoLists, lists.width > 0 {
            userDefaults.set(Double(lists.position) / Double(lists.width), forKey: DefaultsKey.firstListShare)
        }
    }

    private func toggleTwoLists() {
        guard hasRoomForTwoLists else { return }
        state.sideBySideListsEnabled.toggle()
    }

    /// The list with the focus, else the one last used.
    private var focusedList: ListPaneView {
        guard layout.hasTwoLists else { return first }
        if secondPages.widget.containsFocus { return second }
        return firstPages.widget.containsFocus ? first : lastUsed ?? first
    }

    private func pages(of list: ListPaneView) -> EditorPages { list === second ? secondPages : firstPages }

    /// The list with the focus, without an editor over it.
    private var uncoveredList: ListPaneView {
        let list = focusedList
        pages(of: list).close()
        return list
    }

    private func focusNextColumn() {
        if columnPages.widget.containsFocus { return first.focusTasks() }
        if layout.hasTwoLists, first.containsFocus { return second.focusTasks() }
        if columnPages.hasEditor { return columnPages.focusTitle() }
        first.focusTasks()
    }

    // MARK: - Showing

    /// The window around the lists. Reads everything it shows from `state`,
    /// so it runs again when any of that changes.
    private func show() {
        guard state.isSignedIn else {
            columnPages.close()
            firstPages.close()
            secondPages.close()
            pages.visibleChildName = "sign-in"
            return
        }
        pages.visibleChildName = "tasks"
        layOut()
        showStatus()
        showTextScale()
    }

    private func showList(_ list: ListPaneView?) {
        guard state.isSignedIn, let list else { return }
        list.show()
    }

    private func showLists() {
        showList(first)
        if layout.hasTwoLists { showList(second) }
    }

    /// The steps of the text size, as style classes.
    static let textScaleStyles = WindowTextScale.steps.map {
        ".\(textScaleClass($0)) { font-size: \(Int(($0 * 100).rounded()))%; }"
    }.joined(separator: "\n") + """

        .scaled .caption { font-size: 82%; }
        .scaled .title-3 { font-size: 125%; }
        .scaled .title-4 { font-size: 115%; }
        .scaled .heading { font-size: 100%; }
        """

    private static func textScaleClass(_ scale: Double) -> String { "text-\(Int((scale * 100).rounded()))" }

    private func showTextScale() {
        let style = Self.textScaleClass(WindowTextScale.snapped(state.windowTextScale))
        guard style != shownTextScale else { return }
        for widget in scaledWidgets {
            if let shownTextScale { widget.removeCSSClass(shownTextScale) }
            widget.addCSSClass(style)
            widget.addCSSClass("scaled")
        }
        shownTextScale = style
    }

    private var scaledWidgets: [Widget] {
        first.scaledWidgets + second.scaledWidgets + firstPages.scaledWidgets + secondPages.scaledWidgets
            + columnPages.scaledWidgets
    }

    /// An editor over a list comes with the text size of the moment.
    private func scale(_ content: Widget) {
        guard let shownTextScale else { return }
        content.addCSSClass(shownTextScale)
        content.addCSSClass("scaled")
    }

    /// An error, changes waiting to sync, or being offline.
    private func showStatus() {
        if let error = state.errorMessage {
            statusText.text = error
            statusText.tooltipText = error
            statusText.addCSSClass(.error)
            statusMarks.show(.problem)
            statusButton.label = "Dismiss"
            statusButton.visible = true
        } else if let line = state.statusLine(compact: isCramped) {
            statusText.text = line.text
            statusText.tooltipText = line.text
            statusText.removeCSSClass(.error)
            statusMarks.show(.line(line.kind))
            statusButton.visible = line.action != nil
            statusButton.label = line.action != .cancelSignOut ? "Review" : isCramped ? "Cancel" : "Cancel Sign Out"
        } else if let failure = SecretStore.saveFailure {
            statusText.text = "Sign-in not saved: the password store refused"
            statusMarks.show(.problem)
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

    // MARK: - The open task

    /// A list's selection changed: only one list has one.
    func selectionChanged(in list: ListPaneView) {
        lastUsed = list
        for other in [first!, second!] where other !== list { other.clearSelection() }
    }

    /// Shows a selected task in the column for it, if there is one.
    func showBesideList(_ task: TaskItem, listID: String) {
        if layout.hasEditor { columnPages.show(task, listID: listID) }
    }

    /// Opens a task to edit it: beside the list, or else over it.
    func open(_ task: TaskItem, listID: String, in list: ListPaneView) {
        if layout.hasEditor {
            showBesideList(task, listID: listID)
            columnPages.focusTitle()
        } else {
            pages(of: list).show(task, listID: listID)
        }
    }

    /// Before its task is moved, deleted or ticked.
    func saveOpenTask() {
        columnPages.save()
        firstPages.save()
        secondPages.save()
    }

    // MARK: - From the desktop

    func presentNewTask(token: String? = nil) {
        present(token: token)
        if state.isSignedIn { first.startNewTask() }
    }

    func presentSettings(token: String?) {
        present(token: token)
        openSettings()
    }

    /// A clicked reminder: its list, and the task open.
    func openReminder(_ identifier: String) {
        present()
        guard state.isSignedIn, let target = DueDateNotificationService.target(ofIdentifier: identifier) else { return }
        Task {
            // In a view that shows it the view stays.
            if state.listID(ofTaskID: target.taskID, in: first.pane) != target.listID {
                await state.selectList(target.listID, in: first.pane)
            }
            if let task = state.locateTask(target.taskID, lastListID: target.listID).task {
                open(task, listID: target.listID, in: first)
            }
        }
    }

    // MARK: - Menu

    /// The end of every list's menu: what is not about the list.
    func addItems(to menu: MenuPopover) {
        menu.separator()
        menu.item("Two Lists", isChecked: state.sideBySideListsEnabled, isEnabled: hasRoomForTwoLists) { [weak self] in
            self?.toggleTwoLists()
        }
        menu.item(
            "Bigger Text (\(WindowTextScale.percentLabel(state.windowTextScale)))", isEnabled: state.canIncreaseWindowTextSize
        ) { [state] in state.increaseWindowTextSize() }
        menu.item("Smaller Text", isEnabled: state.canDecreaseWindowTextSize) { [state] in state.decreaseWindowTextSize() }
        if !state.isWindowTextSizeDefault {
            menu.item("Normal Text Size") { [state] in state.resetWindowTextSize() }
        }
        menu.separator()
        if isPanel {
            menu.item("Open in Window") { [desktop] in desktop.open(nil) }
        } else if onTop?.isPossible ?? false {
            menu.item("Keep on Top", isChecked: state.windowKeepsOnTop) { [state] in state.windowKeepsOnTop.toggle() }
        }
        menu.item("Accounts…") { [weak self] in self?.openAccounts() }
        menu.item("Settings…") { [weak self] in self?.openSettings() }
        menu.item("Keyboard Shortcuts…") { [weak self] in self?.openShortcuts() }
        menu.item("Quit") { [weak self] in self?.quitApp() }
    }

    private func openAccounts() {
        guard accounts == nil else { return }
        let dialog = AccountsDialog(state: state)
        accounts = dialog
        dialog.present(over: window) { [weak self] in self?.accounts = nil }
    }

    private func openSettings() {
        guard settings == nil else { return }
        let dialog = SettingsDialog(state: state, desktop: desktop, shortcut: shortcut)
        settings = dialog
        dialog.present(over: window) { [weak self] in self?.settings = nil }
    }

    private func openShortcuts() {
        ShortcutsDialog.present(windowKeys: Self.shortcuts.map { ($0.keys[0], $0.title) }, over: window)
    }

    // MARK: - Sync

    func refresh() {
        saveOpenTask()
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

    /// With its icon in the top bar the app goes on without the window.
    private func close() {
        guard isPanel || desktop.isIconShown else { return quitApp() }
        saveOpenTask()
        rememberSize()
        window.visible = false
    }

    /// Ends the app, once what is typed is saved.
    func quitApp() {
        guard !isClosing else { return }
        isClosing = true
        saveOpenTask()
        rememberSize()
        window.visible = false
        // The window ends the app, and saves what is typed there.
        guard !isPanel else { return quit() }
        Task {
            await state.waitForTaskCacheSave()
            userDefaults.synchronize()
            quit()
        }
    }

    private func rememberSize() {
        guard !window.isMaximized else { return }
        userDefaults.set(window.width, forKey: isPanel ? DefaultsKey.panelWidth : DefaultsKey.width)
        userDefaults.set(window.height, forKey: isPanel ? DefaultsKey.panelHeight : DefaultsKey.height)
    }
}
