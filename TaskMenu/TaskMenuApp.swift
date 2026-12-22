import AppKit
import CoreServices
import ServiceManagement

enum TaskMenuUIMode: Equatable {
    case menuBar
    case testingWindow
}

/// User response to the update-available alert. "Later" only defers until the
/// next due automatic check (nothing is persisted); "Download" and
/// "Skip This Version" persist the version so it is not alerted again.
enum UpdateAlertChoice: Equatable, Sendable {
    case download
    case later
    case skipThisVersion

    init(modalResponse: NSApplication.ModalResponse) {
        switch modalResponse {
        case .alertFirstButtonReturn:
            self = .download
        case .alertThirdButtonReturn:
            self = .skipThisVersion
        default:
            self = .later
        }
    }

    var persistsAlertedVersion: Bool {
        self != .later
    }

    var opensReleasePage: Bool {
        self == .download
    }
}

@MainActor
enum TaskMenuApp {
    static let isUnitTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    static var currentUIMode: TaskMenuUIMode {
        uiMode(arguments: CommandLine.arguments)
    }

    /// Screen a `--testing-window --demo` launch opens on its own, so App
    /// Store preview sources can be recaptured identically each release
    /// instead of being clicked through by hand.
    enum CaptureScreen: String {
        case list
        case task
        case settings
    }

    static var captureScreen: CaptureScreen? {
        captureScreen(arguments: CommandLine.arguments)
    }

    /// Prints the identity `AppStorePreviews/capture_sources.py` needs to grab
    /// exactly this window: `screencapture -l<number>` plus the title-bar
    /// height to crop off, in backing pixels.
    /// Moves a capture window onto the sharpest attached display. Without
    /// this the shot follows whichever screen the window happened to open on,
    /// and a 1x display silently yields half-resolution screenshots.
    static func centerOnSharpestScreen(_ window: NSWindow) {
        guard let screen = NSScreen.screens.max(by: { $0.backingScaleFactor < $1.backingScaleFactor })
        else {
            return
        }

        let visible = screen.visibleFrame
        let frame = window.frame
        window.setFrameOrigin(
            NSPoint(
                x: visible.midX - frame.width / 2,
                y: visible.midY - frame.height / 2
            )
        )
    }

    static func printCaptureWindowDescriptor(for window: NSWindow) {
        let scale = window.backingScaleFactor
        let titleBarPoints = window.frame.height - window.contentLayoutRect.height
        print(
            "CAPTURE window=\(window.windowNumber)"
                + " titlebar=\(Int((titleBarPoints * scale).rounded()))"
                + " scale=\(Int(scale))"
                + " width=\(Int(window.frame.width))"
        )
        fflush(stdout)
    }

    /// `--window-size WxH`: open the resizable window at that content size.
    static func windowSize(arguments: [String]) -> NSSize? {
        guard let flagIndex = arguments.firstIndex(of: "--window-size"),
              arguments.indices.contains(flagIndex + 1)
        else {
            return nil
        }
        let parts = arguments[flagIndex + 1].split(separator: "x", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let width = Double(parts[0]), let height = Double(parts[1]),
              width > 0, height > 0
        else {
            return nil
        }
        return NSSize(width: width, height: height)
    }

    /// `--select <n>`: start with the first n open tasks selected.
    static func initialSelectionCount(arguments: [String]) -> Int? {
        guard let flagIndex = arguments.firstIndex(of: "--select"),
              arguments.indices.contains(flagIndex + 1),
              let count = Int(arguments[flagIndex + 1]),
              count > 0
        else {
            return nil
        }
        return count
    }

    static func captureScreen(arguments: [String]) -> CaptureScreen? {
        guard let flagIndex = arguments.firstIndex(of: "--capture"),
              arguments.indices.contains(flagIndex + 1)
        else {
            return nil
        }

        return CaptureScreen(rawValue: arguments[flagIndex + 1])
    }

    /// `--accounts <n>` in the testing window: how many fake Google
    /// accounts to seed (1 or 2).
    static func testingAccountCount(arguments: [String]) -> Int {
        guard let flagIndex = arguments.firstIndex(of: "--accounts"),
              arguments.indices.contains(flagIndex + 1),
              let count = Int(arguments[flagIndex + 1]), count > 0
        else { return 1 }
        return min(count, 2)
    }

    static func uiMode(arguments: [String]) -> TaskMenuUIMode {
        if arguments.contains("--testing-window") {
            return .testingWindow
        }

        return .menuBar
    }
}

@main
@MainActor
enum TaskMenuApplication {
    private(set) static var installedDelegate: TaskMenuAppDelegate?

    static func main() {
        // `--export-settings` / `--import-settings [--yes]` run and exit here,
        // before NSApplication, the status item, or AppState (and with them
        // any network or Keychain work) exist.
        if let command = SettingsCommandLine.command(arguments: CommandLine.arguments) {
            exit(SettingsCommandLine.runLive(command))
        }

        let application = NSApplication.shared
        let delegate = TaskMenuAppDelegate()
        installedDelegate = delegate
        application.delegate = delegate
        application.run()
    }
}

@MainActor
final class TaskMenuAppDelegate: NSObject, NSApplicationDelegate {
    lazy var appState: AppState = {
        if TaskMenuApp.currentUIMode == .testingWindow {
            return Self.makeTestingWindowAppState()
        }
        return Self.makeLiveAppState()
    }()

    /// The `AppState` of a normal launch, on the real stores and services.
    static func makeLiveAppState(userDefaults: UserDefaults = .standard) -> AppState {
        let state = AppState(
            userDefaults: userDefaults,
            taskCacheStore: FileTaskCacheStore(),
            pendingEditStore: FilePendingEditStore(),
            networkMonitor: SystemNetworkPathMonitor(),
            accountProvider: KeychainGoogleAccountProvider(),
            globalHotKeys: CarbonGlobalHotKeyService(),
            systemShortcuts: CarbonSystemShortcuts()
        )
        #if DEBUG
        // Before the first load, so no request reaches Google.
        if AppState.forcesOfflineAtLaunch(arguments: CommandLine.arguments) {
            state.forcesOffline = true
        }
        #endif
        return state
    }

    /// Builds a fully in-memory `AppState` for `--testing-window` launches:
    /// fake seeded tasks, no Keychain access, no Google credentials, no
    /// notifications, no update checks, and throwaway UserDefaults.
    ///
    /// Adding `--signed-out` starts on the sign-in screen instead, which is
    /// how the demo-mode entry point gets exercised without credentials.
    /// Adding `--demo` skips straight into demo mode.
    /// Adding `--sort-due-date` (or `--sort-last-modified`) starts with the
    /// list sorted by due date (or last modified), `--sort-reversed` starts
    /// with the sort reversed, and `--list <id>` opens on that seeded list
    /// instead of the first one.
    /// Adding `--side-by-side` starts with the two-pane layout on (the second
    /// pane picks the list after the first pane's once the lists load), and
    /// `--secondary-list <id>` puts that seeded list in the second pane
    /// instead, so both panes on one list needs no clicking either.
    /// Adding `--capture` renders the App Store preview states: the same
    /// realistic sample data, but signed in, so no demo banner or demo account
    /// row appears in the marketing screenshots.
    static func makeTestingWindowAppState(arguments: [String] = CommandLine.arguments) -> AppState {
        let suiteName = "TaskMenu.TestingWindow"
        let userDefaults = UserDefaults(suiteName: suiteName) ?? .standard
        userDefaults.removePersistentDomain(forName: suiteName)

        let isCapture = TaskMenuApp.captureScreen(arguments: arguments) != nil
        // `--offline` opens on the seeded lists as a saved task cache from 25
        // minutes ago, with every Google call failing as if there were no
        // connection, so the offline launch can be seen and captured.
        let isOffline = !isCapture && arguments.contains("--offline")
        // `--offline-queue` loads the seeded lists, then cuts the fake network
        // and makes three edits, so the queued-changes strip shows; the
        // window's Go Online button replays them with a visible delay.
        // Adding `--conflict` also changes one of them "on another device".
        let isOfflineQueue = !isCapture && !isOffline && arguments.contains("--offline-queue")
        let queueAPI = isOfflineQueue ? QueueTestingWindowTasksAPI() : nil
        let queueNetwork = isOfflineQueue ? TestingWindowNetworkMonitor() : nil
        let taskCacheStore = FileTaskCacheStore(
            directoryURL: FileManager.default.temporaryDirectory
                .appendingPathComponent("TaskMenu.TestingWindow.TaskCache.\(UUID().uuidString)")
        )
        if isOffline {
            taskCacheStore.save(TaskCacheSnapshot(
                accountEmail: nil,
                savedAt: Date().addingTimeInterval(-25 * 60),
                taskLists: TestingWindowTasksAPI.seededLists,
                tasksByListID: TestingWindowTasksAPI.seededTasksByListID()
            ))
        }
        // A fresh temp directory per launch, never the production App Group:
        // `--testing-window` runs fully in memory (seeded fake tasks, no
        // Keychain, no network), and its widget snapshot must stay just as
        // disposable. Real `TaskWidgetSnapshotStore` behavior (coordinated
        // reads/writes, stale-write protection) still runs against it, so
        // load/mutation/sign-out snapshots are provable end to end without
        // ever touching the real container.
        let widgetSnapshotDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TaskMenu.TestingWindow.WidgetSnapshot.\(UUID().uuidString)")
        let legacyKeychain = InMemoryKeychainService()
        let api: any TasksAPIProtocol = isCapture
            ? DemoTasksAPI()
            : (queueAPI ?? (isOffline ? OfflineTestingWindowTasksAPI() as any TasksAPIProtocol : TestingWindowTasksAPI()))
        // `--accounts 2`: two fake signed-in accounts with lists of their own.
        // `--view` seeds a saved view across both fake accounts, so it
        // brings the second account with it.
        let seedsView = arguments.contains("--view")
        let seedsTwoAccounts = (TaskMenuApp.testingAccountCount(arguments: arguments) == 2 || seedsView)
            && !isCapture
            && !arguments.contains("--signed-out")
            && !arguments.contains("--demo")
        let accountProvider = seedsTwoAccounts ? TestingWindowAccountProvider() : nil
        let state = AppState(
            authService: GoogleAuthService(
                keychain: InMemoryKeychainService(),
                legacyKeychain: legacyKeychain,
                migration: KeychainMigration(legacyKeychain: legacyKeychain, sharedKeychain: nil)
            ),
            api: api,
            userDefaults: userDefaults,
            dueDateNotificationService: NoOpDueDateNotificationService(),
            updateChecker: DisabledUpdateChecker(),
            widgetSnapshotPublisher: TaskWidgetSnapshotPublisher(
                store: TaskWidgetSnapshotStore(directoryURL: widgetSnapshotDirectory)
            ),
            taskCacheStore: taskCacheStore,
            pendingEditStore: FilePendingEditStore(
                directoryURL: FileManager.default.temporaryDirectory
                    .appendingPathComponent("TaskMenu.TestingWindow.PendingEdits.\(UUID().uuidString)")
            ),
            networkMonitor: queueNetwork,
            accountProvider: accountProvider,
            // `--offline` restores the saved copy at launch, which skips an
            // account that needs to sign in; the in-memory auth service never
            // is signed in, so the one fake account is given as signed in.
            accountSessions: isOffline && accountProvider == nil
                ? [GoogleAccountSession(accountID: nil, email: "testing-window@example.com", api: api)]
                : accountProvider.map { _ in
                [
                    GoogleAccountSession(
                        accountID: TestingWindowAccountProvider.firstAccountID,
                        email: "testing-window@example.com",
                        api: api
                    ),
                    GoogleAccountSession(
                        accountID: TestingWindowAccountProvider.secondAccountID,
                        email: "work@example.com",
                        api: TestingWindowTasksAPI(secondAccount: true)
                    )
                ]
            },
            globalHotKeys: CarbonGlobalHotKeyService(),
            systemShortcuts: CarbonSystemShortcuts()
        )
        if let queueAPI, let queueNetwork {
            testingWindowNetworkToggle = TestingWindowNetworkToggle(api: queueAPI, monitor: queueNetwork)
        }
        if arguments.contains("--sort-due-date") {
            state.taskSortOrder = .dueDate
        }
        if arguments.contains("--sort-last-modified") {
            state.taskSortOrder = .lastModified
        }
        if arguments.contains("--sort-reversed") {
            state.isTaskSortReversed = true
        }
        // Not signed in yet, so this only records the preference; the signed-in
        // bootstrap (or demo entry) below picks the second pane's list.
        if arguments.contains("--side-by-side") {
            state.sideBySideListsEnabled = true
            // The window's panes too: two lists, then the editor.
            state.windowPaneLayout = .initial(sideBySide: true)
        }
        // `--panes column` starts the window with two lists stacked beside
        // the editor, `--panes lists` with two lists and no editor pane.
        if let flagIndex = arguments.firstIndex(of: "--panes"),
           arguments.indices.contains(flagIndex + 1) {
            let first = WindowPaneNode.leaf(WindowPaneLeaf(paneID: .primary, role: .list))
            let second = WindowPaneNode.leaf(WindowPaneLeaf(paneID: .secondary, role: .list))
            let editor = WindowPaneNode.leaf(WindowPaneLeaf(paneID: WindowPaneLayout.editorPaneID, role: .editor))
            switch arguments[flagIndex + 1] {
            case "column":
                let column = WindowPaneNode.split(WindowPaneSplit(axis: .vertical, children: [first, second], fractions: [0.5, 0.5]))
                state.windowPaneLayout = WindowPaneLayout(root: .split(WindowPaneSplit(
                    axis: .horizontal, children: [column, editor], fractions: [0.45, 0.55]
                )))
            case "lists":
                state.windowPaneLayout = WindowPaneLayout(root: .split(WindowPaneSplit(
                    axis: .horizontal, children: [first, second], fractions: [0.5, 0.5]
                )))
            default:
                break
            }
        }
        // `--text-size <percent>` (e.g. 150) starts the window at that text
        // size, snapped to the nearest step, for screenshots.
        if let flagIndex = arguments.firstIndex(of: "--text-size"),
           arguments.indices.contains(flagIndex + 1),
           let percent = Double(arguments[flagIndex + 1]) {
            state.windowTextScale = WindowTextScale.snapped(percent / 100)
        }
        // `--list <id>` switches to that seeded list (e.g. `seeded-due-dates`)
        // once the first load lands, so screenshots need no clicking, and
        // `--secondary-list <id>` does the same for the second pane. The
        // bootstrap only runs while nothing is selected, so this cannot preset
        // the selection up front. The wait is bounded so a `--signed-out`
        // launch, which never loads, does not poll forever.
        let paneListFlags: [(flag: String, pane: TaskListPane)] = [
            ("--list", state.primaryPane),
            ("--secondary-list", state.secondaryPane)
        ]
        for (flag, pane) in paneListFlags {
            guard let flagIndex = arguments.firstIndex(of: flag),
                  arguments.indices.contains(flagIndex + 1)
            else { continue }
            let listID = arguments[flagIndex + 1]
            Task { @MainActor in
                var remainingPolls = 200
                while !state.hasCompletedInitialTaskLoad, remainingPolls > 0 {
                    remainingPolls -= 1
                    try? await Task.sleep(for: .milliseconds(50))
                }
                guard state.hasCompletedInitialTaskLoad else { return }
                guard state.taskLists.contains(where: { $0.id == listID }) else { return }
                await state.selectList(listID, in: pane)
            }
        }
        if seedsTwoAccounts && seedsView {
            // "Due today and work": one list of the first account and the
            // whole second account, shown in the first pane once loaded.
            let view = SavedView(
                id: UUID(),
                name: "Due Dates and Work",
                members: [
                    SavedViewAccountMember(
                        accountID: TestingWindowAccountProvider.firstAccountID,
                        includesAllLists: false,
                        listIDs: ["seeded-due-dates"]
                    ),
                    SavedViewAccountMember(
                        accountID: TestingWindowAccountProvider.secondAccountID,
                        includesAllLists: true,
                        listIDs: []
                    )
                ],
                searchText: "",
                showsCompleted: true,
                sort: .byList,
                defaultListID: "seeded-due-dates"
            )
            state.saveView(view)
            Task { @MainActor in
                var remainingPolls = 200
                while !state.hasCompletedInitialTaskLoad, remainingPolls > 0 {
                    remainingPolls -= 1
                    try? await Task.sleep(for: .milliseconds(50))
                }
                await state.selectView(view.id)
            }
        }
        guard !arguments.contains("--signed-out") else { return state }

        if !isCapture, arguments.contains("--demo") {
            state.enterDemoMode()
            return state
        }

        state.isSignedIn = true
        state.googleAccountProfile = GoogleAccountProfile(
            email: isCapture ? "you@example.com" : "testing-window@example.com"
        )
        if isOffline {
            // `init` restores only for a session that was already signed in.
            state.restoreSavedTasks()
        }
        if let queueAPI, let queueNetwork {
            let withConflict = arguments.contains("--conflict")
            Task { @MainActor in
                var remainingPolls = 200
                while !state.hasCompletedInitialTaskLoad, remainingPolls > 0 {
                    remainingPolls -= 1
                    try? await Task.sleep(for: .milliseconds(50))
                }
                await queueAPI.setOffline(true)
                queueNetwork.send(false)
                if let target = state.tasks.first(where: { $0.id == "delete-target" }) {
                    await state.toggleTask(target)
                }
                if var edited = state.tasks.first(where: { $0.id == "active-standalone" }) {
                    edited.title = "Edited while offline"
                    await state.updateTask(edited)
                }
                _ = await state.addTask(title: "Added while offline")
                if withConflict {
                    await queueAPI.editElsewhere(taskID: "active-standalone", in: "seeded-list", title: "Edited on another device")
                }
            }
        }
        return state
    }

    /// Set by `--offline-queue`: the fake network the window's button flips.
    private static var testingWindowNetworkToggle: TestingWindowNetworkToggle?

    private var statusBarController: StatusBarController?
    private var testingWindowController: TestingWindowController?
    /// The resizable window, created the first time it is opened.
    private var taskWindowController: TaskWindowController?
    private var settingsWindowController: SettingsWindowController?
    #if !APP_STORE_BUILD
    private var automaticUpdateCheckTask: Task<Void, Never>?
    #endif
    private let metricKitService = MetricKitService()

    /// Buffers a widget deep link that arrives before `statusBarController`
    /// exists (including one that cold-launched the process) until
    /// `flushBufferedDeepLink()` runs.
    private let deepLinkBuffer = DeepLinkColdStartBuffer()
    private let widgetChangeSignal = TaskWidgetChangeSignal()
    private var widgetChangeSignalToken: TaskWidgetChangeSignalToken?
    /// Debounces a burst of widget-originated Darwin notifications (e.g. a
    /// parent completion cascading through several open children) into one
    /// refresh instead of one per notification.
    private var widgetChangeCoalesceTask: Task<Void, Never>?

    /// Registers for "Get URL" Apple Events as early as possible so a link
    /// that cold-launches the app (delivered before
    /// `applicationDidFinishLaunching` finishes standing up the status item)
    /// is not missed. Gated the same way `configureUserInterface` is so
    /// `--testing-window` (no `StatusBarController` to route into) and unit
    /// test runs of `TaskMenuAppTests` (which run the real `NSApplication`
    /// lifecycle in-process but never call `configureUserInterface`) never
    /// register a handler.
    func applicationWillFinishLaunching(_ notification: Notification) {
        guard TaskMenuApp.currentUIMode == .menuBar, !TaskMenuApp.isUnitTesting else { return }

        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleGetURLEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
    }

    @objc private func handleGetURLEvent(_ event: NSAppleEventDescriptor, withReplyEvent replyEvent: NSAppleEventDescriptor) {
        guard let urlString = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let url = URL(string: urlString)
        else { return }

        if let urlToRoute = deepLinkBuffer.receive(url) {
            routeDeepLink(urlToRoute)
        }
    }

    /// Flushes exactly one buffered deep link (if any arrived before this
    /// point) and marks the buffer ready so every later link routes
    /// immediately. Call once `statusBarController` exists.
    private func flushBufferedDeepLink() {
        guard let url = deepLinkBuffer.markReady() else { return }
        routeDeepLink(url)
    }

    private func routeDeepLink(_ url: URL) {
        guard let statusBarController else { return }
        let appState = appState
        Task { @MainActor in
            await TaskWidgetDeepLinkRouter.route(
                url: url,
                activate: { NSApp.activate(ignoringOtherApps: true) },
                appState: appState,
                popover: statusBarController
            )
        }
    }

    /// Observes the widget's Darwin notification (posted after
    /// `CompleteTaskIntent` commits) and refreshes the visible list(s) so a
    /// running TaskMenu reflects a completion made from the widget. Chosen
    /// over reading a coalescing hint from the App Group because it needs no
    /// new shared file/format: `AppState.refreshTasks()` already refreshes
    /// every visible pane's list through the same per-request-start-time
    /// stale-write-protected path the rest of the app uses, so this is both
    /// cheaper (no extra I/O to design or parse) and race-safe by
    /// construction. Never presents an error alert — a failed refresh here
    /// is exactly like any other failed background refresh and only sets
    /// `AppState.errorMessage`.
    private func startObservingWidgetChangeSignal() {
        widgetChangeSignalToken = widgetChangeSignal.startObserving { [weak self] in
            Task { @MainActor in
                self?.handleWidgetChangeSignal()
            }
        }
    }

    private func handleWidgetChangeSignal() {
        widgetChangeCoalesceTask?.cancel()
        widgetChangeCoalesceTask = Task { [weak self] in
            // Coalesce a burst (e.g. a parent-plus-children cascade posting
            // several times in quick succession) into one refresh.
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            guard self.appState.isSignedIn else { return }
            await self.appState.refreshTasks()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Install before any UI. The main menu is what routes Cut/Copy/Paste/
        // Select All/Undo to the first responder, and every UI mode needs it:
        // popover text fields, the Settings window, and --testing-window.
        TaskMenuMainMenu.install(into: NSApplication.shared)

        if TaskMenuApp.currentUIMode == .testingWindow || !TaskMenuApp.isUnitTesting {
            configureUserInterface(for: TaskMenuApp.currentUIMode)
        }

        Task {
            await appState.bootstrapSignedInState()
        }
    }

    private func configureUserInterface(for uiMode: TaskMenuUIMode) {
        switch uiMode {
        case .menuBar:
            metricKitService.start()
            statusBarController = StatusBarController(appState: appState) { [weak self] in
                self?.showTaskWindow()
            }
            appState.activateGlobalShortcut { [weak self] in
                self?.toggleTaskWindow()
            }
            #if !APP_STORE_BUILD
            startAutomaticUpdateCheck()
            #endif
            flushBufferedDeepLink()
            startObservingWidgetChangeSignal()
        case .testingWindow:
            _ = NSApp.setActivationPolicy(.regular)
            if let size = TaskMenuApp.windowSize(arguments: CommandLine.arguments) {
                // Only the resizable window, at the requested size; closing
                // it quits, as closing the testing window does.
                let controller = makeTaskWindowController(contentSize: size)
                controller.onClose = { NSApplication.shared.terminate(nil) }
                controller.show()
                return
            }
            testingWindowController = TestingWindowController(
                appState: appState,
                networkToggle: Self.testingWindowNetworkToggle
            ) { [weak self] in
                self?.showTaskWindow()
            }
            testingWindowController?.showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
            // `--settings` opens Settings beside the window, so its states
            // can be screenshotted without clicking.
            if TaskMenuApp.captureScreen == .settings || CommandLine.arguments.contains("--settings") {
                showSettingsWindow(nil)
            }
            // `--open-list-picker` opens the first pane's list picker once
            // the lists have loaded (the grouped picker of `--accounts 2`).
            if CommandLine.arguments.contains("--open-list-picker") {
                openTestingListPickerAfterLoad()
            }
            if TaskMenuApp.captureScreen != nil {
                let captureWindow = TaskMenuApp.captureScreen == .settings
                    ? settingsWindowController?.window
                    : testingWindowController?.window
                if let captureWindow {
                    TaskMenuApp.centerOnSharpestScreen(captureWindow)
                    TaskMenuApp.printCaptureWindowDescriptor(for: captureWindow)
                }
            }
        }
    }

    private func openTestingListPickerAfterLoad() {
        Task { @MainActor [weak self] in
            var remainingPolls = 200
            while self?.appState.hasCompletedInitialTaskLoad == false, remainingPolls > 0 {
                remainingPolls -= 1
                try? await Task.sleep(for: .milliseconds(50))
            }
            try? await Task.sleep(for: .milliseconds(300))
            guard let contentView = self?.testingWindowController?.window?.contentView,
                  let picker = Self.firstListPicker(in: contentView)
            else { return }
            picker.performClick(nil)
        }
    }

    private static func firstListPicker(in view: NSView) -> NSPopUpButton? {
        if let popUp = view as? NSPopUpButton, !popUp.pullsDown, !popUp.isHidden {
            return popUp
        }
        for subview in view.subviews {
            if let found = firstListPicker(in: subview) { return found }
        }
        return nil
    }

    // Guideline 2.4.5(vii): no update loop in Mac App Store builds.
    #if !APP_STORE_BUILD
    private func startAutomaticUpdateCheck() {
        let interval = appState.updateCheckInterval
        automaticUpdateCheckTask = Task { [weak self] in
            await TaskMenuAppDelegate.runAutomaticUpdateChecks(
                checkForUpdates: { [weak self] in
                    guard let self else { return nil }
                    return await self.appState.checkForUpdatesIfNeeded()
                },
                presentAlert: { [weak self] release in
                    self?.presentUpdateAlert(for: release)
                },
                sleepBetweenChecks: {
                    try await Task.sleep(for: .seconds(interval))
                }
            )
        }
    }

    /// Long-lived automatic check loop for the resident menu-bar app: check at
    /// launch, then re-check each time the sleep interval elapses.
    /// `checkForUpdatesIfNeeded` already gates on the user preference and the
    /// 24-hour due window, so the loop can unconditionally call it. The loop
    /// ends when its `Task` is cancelled or the sleep throws.
    static func runAutomaticUpdateChecks(
        checkForUpdates: @MainActor () async -> AppUpdateRelease?,
        presentAlert: @MainActor (AppUpdateRelease) -> Void,
        sleepBetweenChecks: @MainActor () async throws -> Void
    ) async {
        while !Task.isCancelled {
            if let release = await checkForUpdates() {
                presentAlert(release)
            }

            do {
                try await sleepBetweenChecks()
            } catch {
                return
            }
        }
    }

    private func presentUpdateAlert(for release: AppUpdateRelease) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "TaskMenu \(release.version) is available"
        alert.informativeText = "You are using TaskMenu \(appState.currentAppVersion). Download the latest release from GitHub?"
        alert.addButton(withTitle: "Download")
        alert.addButton(withTitle: "Later")
        alert.addButton(withTitle: "Skip This Version")

        NSApplication.shared.activate(ignoringOtherApps: true)
        let choice = UpdateAlertChoice(modalResponse: alert.runModal())

        // "Later" leaves the version eligible so the next due automatic check
        // re-alerts; the other choices persist it as seen.
        if choice.persistsAlertedVersion {
            appState.markUpdateAlertShown(for: release)
        }

        if choice.opensReleasePage {
            NSWorkspace.shared.open(release.releaseURL)
        }
    }
    #endif

    /// "…" > Open in Window in the popover.
    func showTaskWindow() {
        (taskWindowController ?? makeTaskWindowController(contentSize: nil)).show()
    }

    /// The global shortcut.
    func toggleTaskWindow() {
        (taskWindowController ?? makeTaskWindowController(contentSize: nil)).toggleVisibility()
    }

    /// `--testing-window` keeps the frame out of user defaults, like the
    /// rest of its state.
    private func makeTaskWindowController(contentSize: NSSize?) -> TaskWindowController {
        let controller = TaskWindowController(
            appState: appState,
            frameAutosaveName: TaskMenuApp.currentUIMode == .testingWindow
                ? nil
                : TaskWindowController.defaultFrameAutosaveName,
            contentSize: contentSize,
            // The menu bar app joins the Dock while the window is up;
            // `--testing-window` is a regular app throughout.
            activationPolicy: TaskMenuApp.currentUIMode == .menuBar ? NSApp : nil,
            frontWindowProvider: SystemFrontAppWindowProvider()
        )
        taskWindowController = controller
        return controller
    }

    @objc func showSettingsWindow(_ sender: Any?) {
        if settingsWindowController == nil {
            // The testing window must not register the temporary build as a
            // real login item.
            settingsWindowController = TaskMenuApp.currentUIMode == .testingWindow
                ? SettingsWindowController(
                    appState: appState,
                    launchAtLoginService: TestingWindowLaunchAtLoginService()
                )
                : SettingsWindowController(appState: appState)
        }

        settingsWindowController?.showSettings()
    }
}

/// Login-item stand-in for testing-window launches: the Settings switch flips
/// an in-memory status instead of registering the build with
/// `SMAppService`, and nothing survives a relaunch.
@MainActor
private final class TestingWindowLaunchAtLoginService: LaunchAtLoginServicing {
    private(set) var status: SMAppService.Status = .notRegistered

    func register() throws {
        status = .enabled
    }

    func unregister() throws {
        status = .notRegistered
    }

    func openSystemSettingsLoginItems() {}
}

/// Keychain stand-in for testing-window launches; data lives and dies with the process.
private final class InMemoryKeychainService: KeychainServiceProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Data] = [:]

    func save(key: String, data: Data) throws {
        lock.lock()
        defer { lock.unlock() }
        storage[key] = data
    }

    func save(key: String, string: String) throws {
        try save(key: key, data: Data(string.utf8))
    }

    func read(key: String) throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return storage[key]
    }

    func readString(key: String) throws -> String? {
        guard let data = try read(key: key) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func delete(key: String) throws {
        lock.lock()
        defer { lock.unlock() }
        storage[key] = nil
    }

    func deleteAll() throws {
        lock.lock()
        defer { lock.unlock() }
        storage = [:]
    }
}

/// Accounts for `--testing-window --accounts 2`: order and default in
/// memory, and Add Account adds a third fake account instead of opening
/// Google.
@MainActor
private final class TestingWindowAccountProvider: GoogleAccountProviding {
    static let firstAccountID = "testing-account-1"
    static let secondAccountID = "testing-account-2"
    static let thirdAccountID = "testing-account-3"

    var accountOrder = [firstAccountID, secondAccountID]
    var defaultAccountID: String? = firstAccountID

    func storedSessions(excluding accountID: String?) -> [GoogleAccountSession] { [] }

    func signInAccount() async throws -> GoogleAccountSession {
        if !accountOrder.contains(Self.thirdAccountID) {
            accountOrder.append(Self.thirdAccountID)
        }
        return GoogleAccountSession(
            accountID: Self.thirdAccountID,
            email: "personal@example.com",
            api: TestingWindowTasksAPI(thirdAccount: true)
        )
    }

    func removeAccount(_ session: GoogleAccountSession) async -> Bool {
        accountOrder.removeAll { $0 == session.accountID }
        if defaultAccountID == session.accountID {
            defaultAccountID = accountOrder.first
        }
        return true
    }

    func saveOrder(_ accountIDs: [String]) {
        accountOrder = accountIDs
    }

    func setDefaultAccount(_ accountID: String) {
        defaultAccountID = accountID
    }
}

private struct NoOpDueDateNotificationService: DueDateNotificationServicing {
    func syncNotifications(for tasks: [TaskItem], in list: TaskList, accountName: String?) async {}
    func removeNotifications(forTaskIDs taskIDs: [String], inListID listID: String) async {}
    func removeNotifications(forListID listID: String) async {}
    func removeAllNotifications() async {}
}

private actor TestingWindowTasksAPI: TasksAPIProtocol {
    static let seededLists = [
        TaskList(id: "seeded-list", title: "Seeded Tasks", selfLink: nil, updated: nil),
        TaskList(id: "seeded-due-dates", title: "Due Dates", selfLink: nil, updated: nil),
        TaskList(id: "seeded-long-subtasks", title: "Long Subtasks", selfLink: nil, updated: nil),
        TaskList(id: "seeded-empty", title: "Empty List", selfLink: nil, updated: nil)
    ]
    private var lists = TestingWindowTasksAPI.seededLists
    private var tasksByListID: [String: [TaskItem]]

    /// `secondAccount` seeds the other fake account of `--accounts 2`
    /// instead, with list IDs of its own; `thirdAccount` the one Add Account
    /// adds there.
    init(secondAccount: Bool = false, thirdAccount: Bool = false) {
        if thirdAccount {
            lists = [TaskList(id: "personal-home", title: "Home", selfLink: nil, updated: nil)]
        } else if secondAccount {
            lists = [
                TaskList(id: "work-projects", title: "Work Projects", selfLink: nil, updated: nil),
                TaskList(id: "work-team", title: "Team", selfLink: nil, updated: nil)
            ]
        }
        tasksByListID = Self.seededTasksByListID(secondAccount: secondAccount, thirdAccount: thirdAccount)
    }

    /// The seeded tasks, also used by `--offline` to fill the saved task cache.
    static func seededTasksByListID(secondAccount: Bool = false, thirdAccount: Bool = false) -> [String: [TaskItem]] {
        func dueString(daysFromToday offset: Int) -> String? {
            guard let date = Calendar.current.date(byAdding: .day, value: offset, to: Date()) else { return nil }
            return DateFormatting.formatGoogleTaskDueDate(date)
        }

        func task(
            _ id: String,
            _ title: String,
            notes: String? = nil,
            status: TaskItem.TaskStatus = .needsAction,
            dueInDays: Int? = nil,
            parent: String? = nil,
            position: Int,
            updatedHoursAgo: Int? = nil
        ) -> TaskItem {
            TaskItem(
                id: id,
                title: title,
                notes: notes,
                status: status,
                due: dueInDays.flatMap { dueString(daysFromToday: $0) },
                selfLink: nil,
                parent: parent,
                position: String(format: "%020d", position),
                updated: updatedHoursAgo.map { hours in
                    DateFormatting.formatRFC3339Timestamp(Date().addingTimeInterval(-Double(hours) * 3600))
                }
            )
        }

        let longSubtasks = (1...12).map { index in
            task(
                String(format: "long-child-%02d", index),
                String(format: "Long edit subtask %02d", index),
                status: index >= 9 ? .completed : .needsAction,
                parent: "long-parent",
                position: index - 1
            )
        }

        if thirdAccount {
            return [
                "personal-home": [
                    task("home-plants", "Water the plants", dueInDays: 1, position: 0),
                    task("home-library", "Return library books", position: 1)
                ]
            ]
        } else if secondAccount {
            return [
                "work-projects": [
                    task("work-launch", "Prepare the launch review", dueInDays: 0, position: 0),
                    task("work-launch-notes", "Collect notes from design", parent: "work-launch", position: 0),
                    task("work-budget", "Send the budget draft", dueInDays: 2, position: 1),
                    task("work-done", "Book the meeting room", status: .completed, position: 2)
                ],
                "work-team": [
                    task("team-lunch", "Plan the team lunch", dueInDays: 5, position: 0),
                    task("team-onboarding", "Update the onboarding guide", position: 1)
                ]
            ]
        }

        return [
            "seeded-list": [
                task("active-parent", "Active parent with subtasks", notes: "Notes preview: line breaks\ncollapse into spaces.", position: 0),
                task("active-child", "Active subtask aligned left", notes: "Subtask notes line up with the subtask title.", parent: "active-parent", position: 0),
                task("delete-target", "Right click delete target", position: 1),
                task("active-standalone", "Another active task", position: 2),
                task(
                    "link-task",
                    "Read https://developers.google.com/tasks before the sync",
                    notes: "Reference: https://developers.google.com/tasks/reference/rest\nQuestions to support@example.com",
                    position: 3
                ),
                task(
                    "markdown-task",
                    "Prepare launch review",
                    notes: """
                    # Agenda
                    **Owner:** Sam, due _Friday_
                    - [x] Draft the release notes
                    - [ ] Check `v1.8` build
                    - [ ] Ask design for screenshots
                    Spec: [launch doc](https://example.com/launch)
                    > Keep it under 30 minutes
                    """,
                    position: 4
                ),
                task("completed-root", "Completed root task", notes: "Completed notes are dimmed.", status: .completed, position: 5),
                task("completed-child", "Completed subtask aligned left", status: .completed, parent: "active-parent", position: 1)
            ],
            "seeded-due-dates": [
                task("due-parent", "Parent due tomorrow with dated subtasks", dueInDays: 1, position: 0, updatedHoursAgo: 30),
                task("due-child-today", "Subtask due today", dueInDays: 0, parent: "due-parent", position: 0),
                task("due-child-overdue", "Subtask overdue by two days", dueInDays: -2, parent: "due-parent", position: 1),
                task("due-child-completed", "Completed subtask due yesterday", status: .completed, dueInDays: -1, parent: "due-parent", position: 2),
                task("due-overdue", "Standalone overdue by a week", dueInDays: -7, position: 1, updatedHoursAgo: 200),
                task("due-future", "Standalone due in two weeks", dueInDays: 14, position: 2, updatedHoursAgo: 2),
                task("due-today", "Standalone due today", notes: "A long note that runs past the edge of the row, so the preview ends with an ellipsis in the popover and wraps onto more lines in a wide window.", dueInDays: 0, position: 3, updatedHoursAgo: 72),
                task("due-none", "Standalone without a due date", position: 4, updatedHoursAgo: 9),
                task("due-completed-root", "Completed root due last week", status: .completed, dueInDays: -7, position: 5, updatedHoursAgo: 400)
            ],
            "seeded-long-subtasks": [
                task("long-parent", "Parent with 12 subtasks", position: 0)
            ] + longSubtasks,
            "seeded-empty": []
        ]
    }

    func listTaskLists() async throws -> [TaskList] {
        lists
    }

    func createTaskList(title: String) async throws -> TaskList {
        let list = TaskList(id: "seeded-list-\(UUID().uuidString)", title: title, selfLink: nil, updated: nil)
        lists.append(list)
        tasksByListID[list.id] = []
        return list
    }

    func renameTaskList(listId: String, title: String) async throws -> TaskList {
        guard let index = lists.firstIndex(where: { $0.id == listId }) else {
            throw APIError.serverError(404, "List not found")
        }
        lists[index].title = title
        return lists[index]
    }

    /// Refuses the first list the way Google refuses the default one.
    func deleteTaskList(listId: String) async throws {
        guard lists.first?.id != listId else {
            throw APIError.serverError(400, "The default list can't be deleted")
        }
        guard lists.contains(where: { $0.id == listId }) else {
            throw APIError.serverError(404, "List not found")
        }
        lists.removeAll { $0.id == listId }
        tasksByListID[listId] = nil
    }

    func listTasks(listId: String, showCompleted: Bool, showHidden: Bool) async throws -> [TaskItem] {
        let tasks = tasksByListID[listId] ?? []
        return showCompleted ? tasks : tasks.filter { !$0.isCompleted }
    }

    func createTask(listId: String, title: String, notes: String?, due: String?, parentId: String?) async throws -> TaskItem {
        let task = TaskItem(
            id: UUID().uuidString,
            title: title,
            notes: notes,
            status: .needsAction,
            due: due,
            selfLink: nil,
            parent: parentId,
            position: nil,
            updated: DateFormatting.formatRFC3339Timestamp(Date())
        )
        // Mirror the Tasks API: a task inserted without `previous` becomes the
        // first sibling and the group is renumbered, so the position handed
        // back collides with the one a client still holds for the former
        // first sibling.
        let tasks = tasksWithCreatedTask(task, in: tasksByListID[listId] ?? [])
        tasksByListID[listId] = tasks
        return tasks.first { $0.id == task.id } ?? task
    }

    func updateTask(listId: String, taskId: String, task: TaskItem) async throws -> TaskItem {
        // Mirror the Tasks API, which stamps `updated` on every change, so the
        // Last modified sort moves an edited task to the top.
        let updated = TaskItem(
            id: task.id,
            title: task.title,
            notes: task.notes,
            status: task.status,
            due: task.due,
            selfLink: task.selfLink,
            parent: task.parent,
            position: task.position,
            updated: DateFormatting.formatRFC3339Timestamp(Date())
        )
        if let index = tasksByListID[listId]?.firstIndex(where: { $0.id == taskId }) {
            tasksByListID[listId]?[index] = updated
        }
        return updated
    }

    func deleteTask(listId: String, taskId: String) async throws {
        let tasks = tasksByListID[listId] ?? []
        let childIDs = tasks.filter { $0.parent == taskId }.map(\.id)
        let removedIDs = Set([taskId] + childIDs)
        tasksByListID[listId]?.removeAll { removedIDs.contains($0.id) }
    }

    func moveTask(
        listId: String,
        taskId: String,
        parentId: String?,
        previousTaskId: String?,
        destinationListId: String?
    ) async throws -> TaskItem {
        if let destinationListId, destinationListId != listId {
            // Cross-list move: the task tree lands first among the destination's roots.
            guard let moved = tasksMovingTaskTree(
                taskId,
                from: tasksByListID[listId] ?? [],
                to: tasksByListID[destinationListId] ?? [],
                parentId: parentId,
                previousTaskId: previousTaskId
            ) else {
                throw APIError.serverError(400, "Invalid move")
            }
            tasksByListID[listId] = moved.source
            tasksByListID[destinationListId] = moved.destination
            return moved.movedTask
        }
        guard let tasks = tasksByListID[listId],
              let reordered = tasksReorderedAfterMove(
                tasks,
                movedTaskID: taskId,
                newParentID: parentId,
                previousTaskID: previousTaskId
              ),
              let movedTask = reordered.first(where: { $0.id == taskId })
        else {
            throw APIError.serverError(400, "Invalid move")
        }
        tasksByListID[listId] = reordered
        return movedTask
    }
}

/// `--testing-window --offline-queue`: the seeded fake behind a network
/// switch. Writes take a moment so the sync progress bar can be seen, and
/// every task carries an `updated` stamp so a change "on another device"
/// is caught as a conflict.
private actor QueueTestingWindowTasksAPI: TasksAPIProtocol {
    private let inner = TestingWindowTasksAPI()
    private var isOffline = false
    private var stamps: [String: String] = [:]
    private var writeCount = 0
    private static let seededStamp = "2026-01-01T00:00:00.000Z"

    func setOffline(_ offline: Bool) {
        isOffline = offline
    }

    func editElsewhere(taskID: String, in listID: String, title: String) async {
        guard var task = try? await inner.listTasks(listId: listID, showCompleted: true, showHidden: true)
            .first(where: { $0.id == taskID })
        else { return }
        task.title = title
        _ = try? await inner.updateTask(listId: listID, taskId: taskID, task: task)
        stamps[taskID] = "2026-01-02T00:00:00.000Z"
    }

    private func checkOnline() throws {
        if isOffline { throw APIError.networkError(URLError(.notConnectedToInternet)) }
    }

    private func write() async throws {
        try checkOnline()
        try? await Task.sleep(for: .milliseconds(700))
        try checkOnline()
        writeCount += 1
    }

    private func stamped(_ task: TaskItem) -> TaskItem {
        task.with(updated: .some(stamps[task.id] ?? Self.seededStamp))
    }

    private func restamp(_ task: TaskItem) -> TaskItem {
        stamps[task.id] = String(format: "2026-01-03T00:00:%02d.000Z", writeCount % 60)
        return stamped(task)
    }

    func listTaskLists() async throws -> [TaskList] {
        try checkOnline()
        return try await inner.listTaskLists()
    }

    func createTaskList(title: String) async throws -> TaskList {
        try await write()
        return try await inner.createTaskList(title: title)
    }

    func renameTaskList(listId: String, title: String) async throws -> TaskList {
        try await write()
        return try await inner.renameTaskList(listId: listId, title: title)
    }

    func deleteTaskList(listId: String) async throws {
        try await write()
        try await inner.deleteTaskList(listId: listId)
    }

    func listTasks(listId: String, showCompleted: Bool, showHidden: Bool) async throws -> [TaskItem] {
        try checkOnline()
        return try await inner.listTasks(listId: listId, showCompleted: showCompleted, showHidden: showHidden).map(stamped)
    }

    func createTask(listId: String, title: String, notes: String?, due: String?, parentId: String?) async throws -> TaskItem {
        try await write()
        return restamp(try await inner.createTask(listId: listId, title: title, notes: notes, due: due, parentId: parentId))
    }

    func updateTask(listId: String, taskId: String, task: TaskItem) async throws -> TaskItem {
        try await write()
        return restamp(try await inner.updateTask(listId: listId, taskId: taskId, task: task))
    }

    func deleteTask(listId: String, taskId: String) async throws {
        try await write()
        try await inner.deleteTask(listId: listId, taskId: taskId)
    }

    func moveTask(
        listId: String,
        taskId: String,
        parentId: String?,
        previousTaskId: String?,
        destinationListId: String?
    ) async throws -> TaskItem {
        try await write()
        return restamp(try await inner.moveTask(
            listId: listId,
            taskId: taskId,
            parentId: parentId,
            previousTaskId: previousTaskId,
            destinationListId: destinationListId
        ))
    }
}

/// `--offline-queue`'s network path, flipped by the testing window's button.
@MainActor
final class TestingWindowNetworkMonitor: NetworkPathMonitoring {
    private var onChange: (@MainActor (Bool) -> Void)?
    private(set) var isSatisfied = true
    /// Lets the window's button follow flips it did not make.
    var onSend: (@MainActor () -> Void)?

    func start(onChange: @escaping @MainActor (Bool) -> Void) {
        self.onChange = onChange
        onChange(isSatisfied)
    }

    func stop() {
        onChange = nil
    }

    func send(_ satisfied: Bool) {
        isSatisfied = satisfied
        onChange?(satisfied)
        onSend?()
    }
}

/// Connects the testing window's Go Online / Go Offline button to the fake
/// API and network path of `--offline-queue`.
@MainActor
final class TestingWindowNetworkToggle {
    private let api: QueueTestingWindowTasksAPI
    private let monitor: TestingWindowNetworkMonitor

    fileprivate init(api: QueueTestingWindowTasksAPI, monitor: TestingWindowNetworkMonitor) {
        self.api = api
        self.monitor = monitor
    }

    var isOnline: Bool { monitor.isSatisfied }

    var onChange: (@MainActor () -> Void)? {
        get { monitor.onSend }
        set { monitor.onSend = newValue }
    }

    func setOnline(_ online: Bool) async {
        await api.setOffline(!online)
        monitor.send(online)
    }
}

/// `--testing-window --offline`: every call fails the way `GoogleTasksAPI`
/// does with no connection.
private actor OfflineTestingWindowTasksAPI: TasksAPIProtocol {
    private func offline() -> APIError {
        .networkError(URLError(.notConnectedToInternet))
    }

    func listTaskLists() async throws -> [TaskList] { throw offline() }
    func createTaskList(title: String) async throws -> TaskList { throw offline() }
    func renameTaskList(listId: String, title: String) async throws -> TaskList { throw offline() }
    func deleteTaskList(listId: String) async throws { throw offline() }
    func listTasks(listId: String, showCompleted: Bool, showHidden: Bool) async throws -> [TaskItem] { throw offline() }
    func createTask(listId: String, title: String, notes: String?, due: String?, parentId: String?) async throws -> TaskItem {
        throw offline()
    }
    func updateTask(listId: String, taskId: String, task: TaskItem) async throws -> TaskItem { throw offline() }
    func deleteTask(listId: String, taskId: String) async throws { throw offline() }
    func moveTask(
        listId: String,
        taskId: String,
        parentId: String?,
        previousTaskId: String?,
        destinationListId: String?
    ) async throws -> TaskItem {
        throw offline()
    }
}
