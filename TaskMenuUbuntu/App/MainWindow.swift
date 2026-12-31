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
        /// The panel's before it got wider for two lists; 0 while it has one.
        static let oneListWidth = "ubuntuPanelOneListWidth"
        static let showsCompleted = "ubuntuShowsCompleted"
    }

    let window: ApplicationWindow
    private let application: Application
    private let state: AppState
    private let desktop: DesktopPresence
    /// Both need the add-on for GNOME.
    var onTop: WindowOnTop?
    var shortcut: DesktopShortcut?
    /// Closes when something else is clicked, and is never the only window.
    let isPanel: Bool
    /// Puts the panel under its icon again once it has the size `resize` gives.
    var placeAgain: @MainActor (_ resize: @escaping @MainActor () -> Void) -> Void = { $0() }
    private let userDefaults: UserDefaults
    private let quit: @MainActor () -> Void
    private let pages = Stack()
    private let signInPage: SignInPage

    private var panes: TaskPanes!
    private let page = Box(orientation: .vertical)
    private let statusLine = Box(orientation: .horizontal, spacing: 8)
    private let statusText = Label("").cssClass(.caption).halign(.start).hexpand()
    private let statusButton = Button(label: "").cssClass(.flat)
    private let statusMarks = StatusMarks()

    private var observations: [Observing] = []
    private var settings: SettingsWindow?
    private var syncQuestions: SettingsSyncQuestions?
    private var otherAccountQuestion: OtherAccountQuestion?
    private(set) var tier: TaskLayoutTier = .compact
    /// Too small for more than the list's name and its tasks.
    private(set) var isCramped = false
    var showsCompleted: Bool {
        didSet {
            userDefaults.set(showsCompleted, forKey: DefaultsKey.showsCompleted)
            panes.showLists()
        }
    }
    private var lastRefresh = Date.distantPast
    private var isClosing = false
    /// While the panel is dragged to another size.
    private var isDragged = false

    init(
        application: Application, state: AppState, options: LaunchOptions, desktop: DesktopPresence,
        isPanel: Bool = false, quit: @escaping @MainActor () -> Void
    ) {
        self.application = application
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
        panes = TaskPanes(state: state, window: self)
        makePage()
        // Else the window could not get narrower than the page for signing in.
        gtk_stack_set_hhomogeneous(pages.opaquePointer, 0)
        gtk_stack_set_vhomogeneous(pages.opaquePointer, 0)
        pages.addNamed(signInPage.widget, name: "sign-in")
        pages.addNamed(page, name: "tasks")
        window.setContent(isPanel ? PanelGrips.around(pages, of: window) { [weak self] in self?.dragBegan() } : pages)
        addShortcuts()

        page.onSizeAllocate { [weak self] width, height in self?.resized(width: width, height: height) }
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
        if !isPanel {
            syncQuestions = SettingsSyncQuestions(state: state, window: window)
            otherAccountQuestion = OtherAccountQuestion(state: state, window: window)
        }
        observations = [Observing { [weak self] in self?.show() }]
    }

    /// Under Wayland a window comes to the front only with a token from the
    /// desktop, for a click outside the app; without one GNOME says "TaskMenu
    /// is ready" instead.
    func present(token: String? = nil) {
        window.present(token: token)
    }

    /// The panel, by a click on its icon.
    func toggle() {
        if window.visible { close() } else { present() }
    }

    /// The panel, which GNOME places only as it opens.
    func reopen() {
        window.visible = false
        present()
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
            guard window.visible, !hasFocus, !isDragged else { return }
            close()
        }
    }

    /// The focus is gone until the mouse button is up, which must not close
    /// the panel.
    private func dragBegan() {
        guard !isDragged else { return }
        isDragged = true
        Task {
            repeat {
                try? await Task.sleep(for: .milliseconds(150))
            } while window.visible && !hasFocus
            isDragged = false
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
        page.appendAll([panes.widget.vexpand(), statusLine])
    }

    private static let shortcuts: [(keys: [String], title: String, action: @MainActor (MainWindow) -> Void)] = [
        (["<Control>n"], "New task", { $0.panes.uncovered.startNewTask() }),
        (["<Control><Shift>n"], "New subtask of the selected task", { $0.panes.uncovered.startNewSubtask() }),
        (["<Control>f"], "Search", { $0.panes.uncovered.toggleSearch() }),
        (["<Control>l"], "Choose a list or view", { $0.panes.uncovered.openPicker() }),
        (["<Control>r", "F5"], "Refresh", { $0.refresh() }),
        (["<Control>d"], "Split right (in the panel: two lists)", { $0.splitRight() }),
        (["<Control><Shift>d"], "Split down", { $0.panes.splitFocused(toward: .down) }),
        (["<Control><Alt>w"], "Close the pane", { $0.panes.closeFocused() }),
        (["F6"], "Go to the next pane", { $0.panes.focusNextPane() }),
        (["<Alt><Shift>Left"], "Go to the pane on the left", { $0.panes.focusPane(toward: .left) }),
        (["<Alt><Shift>Right"], "Go to the pane on the right", { $0.panes.focusPane(toward: .right) }),
        (["<Alt><Shift>Up"], "Go to the pane above", { $0.panes.focusPane(toward: .up) }),
        (["<Alt><Shift>Down"], "Go to the pane below", { $0.panes.focusPane(toward: .down) }),
        (["<Control>plus", "<Control>equal", "<Control>KP_Add"], "Bigger text", { $0.changeTextSize { $0.increaseWindowTextSize() } }),
        (["<Control>minus", "<Control>KP_Subtract"], "Smaller text", { $0.changeTextSize { $0.decreaseWindowTextSize() } }),
        (["<Control>0", "<Control>KP_0"], "Default text size", { $0.changeTextSize { $0.resetWindowTextSize() } }),
        (["<Control>comma"], "Settings", { $0.openSettings() }),
        (["<Control>question", "<Control>slash"], "Keyboard shortcuts", { $0.openShortcuts(over: $0.window) }),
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
    }

    /// Escape in one of its lists.
    func closePanel() -> Bool {
        guard isPanel else { return false }
        close()
        return true
    }

    // MARK: - Panes

    private func resized(width: Int, height: Int) {
        let size = CGSize(width: width, height: height)
        var tier = TaskLayoutTier.tier(for: size, previous: tier)
        // The panel shows dates and notes at any size, like the Mac's.
        if isPanel, tier.isTiny { tier = .compact }
        let isCramped = width < 300 || height < 260
        // Not inside GTK's layout pass.
        Task { @MainActor in
            self.tier = tier
            self.isCramped = isCramped
            if self.state.isSignedIn { self.panes.layOut() }
        }
    }

    var hasEditorPane: Bool { panes.hasEditor }

    /// Whether the panel is wide enough for a second list.
    var hasRoomForTwoLists: Bool { tier == .wide || tier == .twoLists }

    private func splitRight() {
        if isPanel { state.sideBySideListsEnabled.toggle() } else { panes.splitFocused(toward: .right) }
    }

    /// The panel gets twice as wide for a second list, as on the Mac, and goes
    /// back to its width before when that goes.
    private func fitTwoLists() {
        let oneListWidth = userDefaults.integer(forKey: DefaultsKey.oneListWidth)
        guard state.sideBySideListsEnabled != (oneListWidth > 0) else { return }
        let size = window.visible ? (window.width, window.height) : defaultSize
        let width: Int
        if state.sideBySideListsEnabled {
            width = Self.twoListsWidth(from: size.0)
            userDefaults.set(size.0, forKey: DefaultsKey.oneListWidth)
        } else {
            width = oneListWidth
            userDefaults.set(0, forKey: DefaultsKey.oneListWidth)
        }
        guard width != size.0 else { return }
        guard window.visible else { return window.setDefaultSize(width: width, height: size.1) }
        placeAgain { [weak self] in self?.window.setDefaultSize(width: width, height: size.1) }
    }

    private var defaultSize: (Int, Int) {
        let pointer = UnsafeMutableRawPointer(window.widgetPointer).assumingMemoryBound(to: CAdwaita.GtkWindow.self)
        var (width, height): (CInt, CInt) = (0, 0)
        gtk_window_get_default_size(pointer, &width, &height)
        return (Int(width), Int(height))
    }

    /// Wide enough already, it stays.
    static func twoListsWidth(from width: Int) -> Int { width >= 640 ? width : max(2 * width + 1, 600) }

    /// Only the window has a size for its text, as on the Mac.
    private func changeTextSize(_ change: (AppState) -> Void) {
        if !isPanel { change(state) }
    }

    // MARK: - Showing

    /// The window around the lists. Reads everything it shows from `state`,
    /// so it runs again when any of that changes.
    private func show() {
        guard state.isSignedIn else {
            panes.closeEditors()
            pages.visibleChildName = "sign-in"
            return
        }
        pages.visibleChildName = "tasks"
        if isPanel { fitTwoLists() }
        panes.layOut()
        showStatus()
        let scale = isPanel ? WindowTextScale.defaultScale : state.windowTextScale
        panes.setTextScale(Self.textScaleClass(WindowTextScale.snapped(scale)))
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

    /// An error, changes waiting to sync, or being offline.
    private func showStatus() {
        if let error = state.errorMessage {
            statusText.text = error
            statusText.tooltipText = error
            statusText.addCSSClass(.error)
            statusMarks.show(.problem)
            statusButton.label = "Dismiss"
            statusButton.visible = true
        } else if let line = state.statusLine() {
            statusText.text = isCramped ? shortText(of: line) : line.text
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

    /// What fits in a tiny window; pointing at it shows all of it.
    private func shortText(of line: PendingEditPresentation.StatusLine) -> String {
        let count = state.pendingEdits.count
        switch line.kind {
        case .offline: return count > 0 ? "Offline · \(count) waiting" : "Offline"
        case .waiting: return count > 0 ? "\(count) waiting" : line.text
        case .conflicts:
            let conflicts = state.pendingEditConflicts.count
            return conflicts == 1 ? "1 conflict" : "\(conflicts) conflicts"
        case .synced: return "Synced"
        case .syncing: return line.text
        }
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

    func selectionChanged(in list: ListPaneView) { panes.selectionChanged(in: list) }

    func showBesideList(_ task: TaskItem, listID: String) { panes.showBesideList(task, listID: listID) }

    func open(_ task: TaskItem, listID: String, in list: ListPaneView) { panes.open(task, listID: listID, in: list) }

    /// Before its task is moved, deleted or ticked.
    func saveOpenTask() { panes.saveOpenTask() }

    // MARK: - From the desktop

    func presentNewTask(token: String? = nil) {
        present(token: token)
        if state.isSignedIn { panes.uncovered.startNewTask() }
    }


    /// A clicked reminder: its list, and the task open.
    func openReminder(_ identifier: String) {
        present()
        guard state.isSignedIn, let target = DueDateNotificationService.target(ofIdentifier: identifier) else { return }
        let list = panes.active
        Task {
            // In a view that shows it the view stays.
            if state.listID(ofTaskID: target.taskID, in: list.pane) != target.listID {
                await state.selectList(target.listID, in: list.pane)
            }
            if let task = state.locateTask(target.taskID, lastListID: target.listID).task {
                open(task, listID: target.listID, in: list)
            }
        }
    }

    // MARK: - Menu

    /// What is about the window or panel, in every list's menu.
    func addWindowItems(for list: ListPaneView, to menu: MenuPopover) {
        guard !isPanel else {
            menu.item("Open in Window") { [desktop] in desktop.open(nil) }
            return
        }
        let canStay = onTop?.isPossible ?? false
        menu.item(
            "Keep on Top", isChecked: canStay && state.windowKeepsOnTop, isEnabled: canStay,
            note: canStay ? nil : "This needs TaskMenu's add-on for GNOME"
        ) { [state] in state.windowKeepsOnTop.toggle() }
        addTextSizeItem(to: menu)
        panes.addItems(for: list, to: menu)
    }

    func addTextSizeItem(to menu: MenuPopover) {
        menu.submenu("Text Size") { [state] submenu in
            submenu.item("Bigger", isEnabled: state.canIncreaseWindowTextSize, keys: "<Control>plus") {
                state.increaseWindowTextSize()
            }
            submenu.item("Smaller", isEnabled: state.canDecreaseWindowTextSize, keys: "<Control>minus") {
                state.decreaseWindowTextSize()
            }
            submenu.item("Default Size", isEnabled: !state.isWindowTextSizeDefault, keys: "<Control>0") {
                state.resetWindowTextSize()
            }
            submenu.separator()
            submenu.item("Now \(WindowTextScale.percentLabel(state.windowTextScale))", isEnabled: false) {}
        }
    }

    func addLastItems(to menu: MenuPopover) {
        menu.item(state.isDemoMode ? "Exit demo" : "Sign out") { [weak self] in
            guard let self else { return }
            if state.isDemoMode { return state.exitDemoMode() }
            Task { await SignOutQuestion.ask(self.state, disconnecting: false, over: self.window) }
        }
        menu.item("Quit", keys: "<Control>q") { [weak self] in self?.quitApp() }
    }

    /// The panel closes for them, as on the Mac.
    func openSettings(token: String? = nil) {
        guard !isPanel else {
            close()
            return desktop.openSettings(nil)
        }
        if let settings { return settings.window.present(token: token) }
        guard state.isSignedIn else { return present(token: token) }
        let settings = SettingsWindow(application: application, state: state, desktop: desktop, shortcut: shortcut) { [weak self] in
            self?.openShortcuts(over: $0)
        }
        self.settings = settings
        settings.present(over: window.visible ? window : nil, token: token) { [weak self] in self?.settings = nil }
    }

    private func openShortcuts(over parent: Widget) {
        ShortcutsDialog.present(windowKeys: Self.shortcuts.map { ($0.keys[0], $0.title) }, over: parent)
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

extension ApplicationWindow {
    /// With the desktop's leave to come to the front, if it gave one.
    func present(token: String?) {
        if let token, !token.isEmpty {
            let pointer = UnsafeMutableRawPointer(widgetPointer).assumingMemoryBound(to: CAdwaita.GtkWindow.self)
            gtk_window_set_startup_id(pointer, token)
        }
        present()
    }
}
