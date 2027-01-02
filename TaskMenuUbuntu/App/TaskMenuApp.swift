import Adwaita
import AuthenticationServices
import CAdwaita
import Foundation

@main
struct TaskMenuApp {
    /// Also the name of the .desktop file and the icon.
    static let id = "dev.nijaba.TaskMenu"

    @MainActor
    static func main() {
        let options = LaunchOptions(arguments: CommandLine.arguments)
        // The testing window does not hand over to an app already running.
        let application = Application(
            id: options.isTesting ? "\(id).Testing" : id,
            flags: options.isTesting || options.onlyReminds ? [.handlesOpen, .nonUnique] : .handlesOpen
        )
        if options.onlyReminds {
            application.onActivate { DesktopReminders.remind(in: application) }
            exit(Int32(application.run(arguments: options.applicationArguments)))
        }
        let session = Session(application: application, options: options)
        application.onActivate { session.show() }
        // The browser opens Google's answer with the app, which hands it to
        // the one already running.
        application.onOpen { links, _ in
            for link in links { ASWebAuthenticationSession.handleCallback(link) }
            session.show()
        }
        exit(Int32(application.run(arguments: options.applicationArguments)))
    }
}

/// What lives as long as the app runs.
@MainActor
private final class Session {
    private let application: Application
    private let options: LaunchOptions
    private var state: AppState?
    private var window: MainWindow?
    private var panel: MainWindow?
    private var reminders: DesktopReminders?
    private var frosts: [WindowFrost] = []

    init(application: Application, options: LaunchOptions) {
        self.application = application
        self.options = options
    }

    /// The first time it starts the app, without a window at login.
    func show() {
        if let window {
            window.present()
        } else {
            start()
            if options.opensPanel { panel?.present() } else if !options.isInBackground { window?.present() }
        }
    }

    private func start() {
        CSSProvider.loadGlobal("""
            .task-list { background: transparent; }
            .task-list row { border-radius: 6px; min-height: 0; padding: 0; }
            progressbar.horizontal.sync-progress > trough { min-width: 64px; }
            .completed-header { min-height: 20px; padding: 2px 8px 2px 2px; font-weight: normal; }
            .fold { min-width: 14px; min-height: 14px; padding: 2px; }
            \(SlidingRow.styles)
            \(TaskRowWidget.styles)
            \(PanelGrips.styles)
            \(PaneSplit.styles)
            \(PaneFrame.styles)
            \(WindowFrost.styles)
            \(SupportCardView.styles)
            .task-list row:selected { background: alpha(@accent_bg_color, 0.22); color: inherit; }
            row.drop-above { box-shadow: inset 0 2px @accent_bg_color; }
            row.drop-below { box-shadow: inset 0 -2px @accent_bg_color; }
            .task-list row.drop-onto { background: alpha(@accent_bg_color, 0.22); box-shadow: inset 0 0 0 2px @accent_bg_color; }
            .tasks:drop(active) { box-shadow: none; }
            headerbar.cramped > windowhandle > box { padding-left: 0; padding-right: 2px; }
            .drop-list { background: alpha(@accent_bg_color, 0.12); }
            .task-title { font-weight: 500; }
            .task-title.done, .task-title.done text { color: alpha(currentColor, 0.55); }
            \(NotesEditor.styles)
            .menu-item { font-weight: normal; padding: 4px 8px; min-height: 22px; }
            \(MainWindow.textScaleStyles)
            """)
        gtk_window_set_default_icon_name(TaskMenuApp.id)
        ASWebAuthenticationSession.openPage = { page in
            g_app_info_launch_default_for_uri(page.absoluteString, nil, nil) != 0
        }
        LoopbackWebAuthenticator.answered = { [weak self] in self?.show() }
        let defaults = options.isTesting ? UserDefaults(suiteName: "TaskMenu.TestingWindow") ?? .standard : SavingUserDefaults.app
        let reminders = DesktopReminders(
            application: application, defaults: defaults, timer: options.isTesting ? nil : ReminderTimer()
        )
        self.reminders = reminders
        let addOn = GnomeAddOn(application: application)
        let shortcut = DesktopShortcut(addOn: addOn)
        let state = AppStateFactory.make(options, reminders: reminders.schedule, shortcut: shortcut)
        let desktop = DesktopPresence(application: application, state: state, defaults: defaults)
        let window = MainWindow(application: application, state: state, options: options, desktop: desktop) { [application] in
            Task {
                await reminders.schedule.planNow()
                application.quit()
            }
        }
        let panel = MainWindow(
            application: application, state: state, options: options, desktop: desktop, isPanel: true
        ) { [weak window] in window?.endApp() }
        let windows: @MainActor () -> [MainWindow] = { [weak window, weak panel] in [window, panel].compactMap { $0 } }
        (window.windows, panel.windows) = (windows, windows)
        self.state = state
        self.window = window
        self.panel = panel
        let taskPanel = addOn.map { addOn in
            TaskPanel(
                addOn: addOn, window: panel.window, items: desktop.panelItems,
                clicked: { [weak panel] in panel?.toggle() }, dismissed: { [weak panel] in panel?.dismiss() }
            )
        }
        let onTop = WindowOnTop(state: state, addOn: addOn, window: window.window)
        (window.onTop, window.shortcut) = (onTop, shortcut)
        (panel.onTop, panel.shortcut) = (onTop, shortcut)
        // Kept while there is an add-on to talk to, like the windows.
        frosts = [window, panel].map { WindowFrost(desktop: desktop, addOn: addOn, window: $0.window) }
        panel.resizeUnderIcon = { [weak panel] width, height in
            addOn?.call("Resize", .number(width), .number(height)) { answer in
                // An earlier add-on puts it there only as it opens.
                if answer == nil { panel?.reopen() }
            }
        }
        shortcut.pressed = { [weak window, weak panel] in
            if desktop.isPanelShown { panel?.togglePinned(token: $0) } else { window?.toggleByShortcut(token: $0) }
        }
        state.activateGlobalShortcut {}
        desktop.open = { [weak window] in window?.present(token: $0) }
        desktop.newTask = { [weak window] in window?.presentNewTask(token: $0) }
        desktop.openSettings = { [weak window] in window?.openSettings(token: $0) }
        desktop.openSupport = { [weak window] in window?.openSupport(token: $0) }
        desktop.quit = { [weak window] in window?.quitApp() }
        desktop.start(panel: taskPanel)
        reminders.onOpen = { [weak window] in window?.openReminder($0) }
        if !options.isTesting || options.hasReminders { Task { await reminders.schedule.run() } }
        if !options.isTesting || options.hasUpdate {
            Task { [window = window.window] in await UpdateQuestion.run(.shared, window: window) }
        }
        state.keepShownTasksFresh { [weak window, weak panel] in
            window?.window.visible ?? false || panel?.window.visible ?? false
        }
        Task {
            if !options.hasConflict { await state.refreshEverything() }
            if let listID = options.listID { await state.selectList(listID) }
            if options.opensSupport { window.openSupport() }
            if options.opensSettings { window.openSettings(page: options.settingsPage) }
            if options.showsView { await state.selectView(TestingWindowAccountProvider.seededView.id) }
            if let view = options.fixedView { await state.selectView(view.id) }
        }
    }
}
