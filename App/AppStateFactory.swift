import Foundation

/// Builds the one `AppState` of a launch.
@MainActor
enum AppStateFactory {
    static func make(
        _ options: LaunchOptions, reminders: ReminderSchedule, shortcut: any GlobalHotKeyRegistering = UnavailableGlobalHotKeys()
    ) -> AppState {
        options.isTesting
            ? testing(options, reminders: reminders, shortcut: shortcut) : live(reminders: reminders, shortcut: shortcut)
    }

    /// The desktop's password store and Google. The lists, and changes that
    /// have not reached Google, are saved in the home folder.
    private static func live(reminders: ReminderSchedule, shortcut: any GlobalHotKeyRegistering) -> AppState {
        let userDefaults = SavingUserDefaults.app
        joinSettingsSync(userDefaults)
        useUpdates(UbuntuUpdateChecker(), defaults: userDefaults)
        // An iPhone-type client, without a secret, answers by link scheme.
        let browser = SharedConstants.googleClientSecret == nil ? nil : LoopbackWebAuthenticator()
        let state = AppState(
            authService: GoogleAuthService(webAuthenticator: browser),
            userDefaults: userDefaults,
            dueDateNotificationService: DueDateNotificationService(center: reminders, defaults: userDefaults),
            widgetSnapshotPublisher: TaskWidgetSnapshotPublisher(store: TaskWidgetSnapshotStore(directoryURL: nil)),
            taskCacheStore: FileTaskCacheStore(),
            pendingEditStore: FilePendingEditStore(),
            networkMonitor: SystemNetworkPathMonitor(),
            accountProvider: KeychainGoogleAccountProvider(webAuthenticator: browser),
            currentAppVersion: InstalledVersion.shared.version ?? "dev",
            currentBuildCommit: InstalledVersion.shared.commit,
            globalHotKeys: shortcut
        )
        loadEveryList(in: state)
        return state
    }

    /// Before `AppState`, which may take the setting from another device.
    private static func useUpdates(_ checker: any UpdateChecking, defaults: UserDefaults) {
        SoftwareUpdateService.shared = SoftwareUpdateService(
            checker: checker, defaults: defaults, currentVersion: InstalledVersion.shared.version ?? "dev"
        )
    }

    /// The first versions saved no settings, so an install of theirs has no
    /// answer about the settings sync and counts as a new device: it joins the
    /// sync, or asks. Without this, being signed in would mean "stay off", as
    /// on a Mac that had TaskMenu before the sync.
    static func joinSettingsSync(_ defaults: UserDefaults) {
        guard defaults.object(forKey: Constants.UserDefaults.settingsSyncDecidedKey) == nil else { return }
        defaults.set(false, forKey: Constants.UserDefaults.settingsSyncDecidedKey)
    }

    /// For the counts in the list menu, and reminders for every list.
    private static func loadEveryList(in state: AppState) {
        state.remindsAboutEveryList = true
        state.menuBarCounterMode = .openTasks
    }

    /// Seeded fake lists, all in memory: no password store, no Google.
    private static func testing(
        _ options: LaunchOptions, reminders: ReminderSchedule, shortcut: any GlobalHotKeyRegistering
    ) -> AppState {
        let suiteName = "TaskMenu.TestingWindow"
        let userDefaults = UserDefaults(suiteName: suiteName) ?? .standard
        userDefaults.removePersistentDomain(forName: suiteName)
        if options.showsSupportCard {
            userDefaults.set(Date.distantPast, forKey: Constants.UserDefaults.supportCardFirstUseKey)
            userDefaults.set(SupportCard.requiredCompletions, forKey: Constants.UserDefaults.supportCardCompletionsKey)
        }
        useUpdates(options.hasUpdate ? TestingUpdateChecker() : DisabledUpdateChecker(), defaults: userDefaults)
        let queueAPI = options.hasConflict ? QueueTestingWindowTasksAPI() : nil
        let api: any TasksAPIProtocol = if let queueAPI {
            queueAPI
        } else if options.isOffline {
            OfflineTestingWindowTasksAPI()
        } else {
            TestingWindowTasksAPI(syncedSettings: options.syncsSettings)
        }
        let taskCacheStore = FileTaskCacheStore(
            directoryURL: FileManager.default.temporaryDirectory
                .appendingPathComponent("TaskMenu.TestingWindow.TaskCache.\(UUID().uuidString)")
        )
        let state = AppState(
            authService: GoogleAuthService(keychain: TestingWindowKeychainService(), legacyKeychain: nil),
            api: api,
            userDefaults: userDefaults,
            dueDateNotificationService: options.hasReminders
                ? DueDateNotificationService(center: reminders, defaults: userDefaults) as any DueDateNotificationServicing
                : NoOpDueDateNotificationService(),
            widgetSnapshotPublisher: TaskWidgetSnapshotPublisher(store: TaskWidgetSnapshotStore(directoryURL: nil)),
            taskCacheStore: taskCacheStore,
            accountProvider: options.hasTwoAccounts ? TestingWindowAccountProvider() : nil,
            accountSessions: options.hasTwoAccounts
                ? [
                    GoogleAccountSession(
                        accountID: TestingWindowAccountProvider.firstAccountID,
                        email: "testing-window@example.com",
                        api: api
                    ),
                    GoogleAccountSession(
                        accountID: TestingWindowAccountProvider.secondAccountID,
                        email: "work@example.com",
                        api: TestingWindowTasksAPI(secondAccount: true)
                    ),
                ]
                : [GoogleAccountSession(accountID: nil, email: "testing-window@example.com", api: api)],
            currentAppVersion: InstalledVersion.shared.version ?? "dev",
            currentBuildCommit: InstalledVersion.shared.commit,
            globalHotKeys: shortcut
        )
        if options.asksAboutSync { state.settingsSync.forgetDecision() }
        loadEveryList(in: state)
        // The session list above marks the app signed in.
        state.isSignedIn = false
        if options.isSignedOut { return state }
        if options.isDemo {
            state.enterDemoMode()
            return state
        }
        state.isSignedIn = true
        state.googleAccountProfile = GoogleAccountProfile(email: "testing-window@example.com")
        if options.isOffline {
            taskCacheStore.save(TaskCacheSnapshot(
                accountEmail: nil,
                savedAt: Date().addingTimeInterval(-25 * 60),
                taskLists: TestingWindowTasksAPI.seededLists,
                tasksByListID: TestingWindowTasksAPI.seededTasksByListID()
            ))
            state.restoreSavedTasks()
        }
        state.sideBySideListsEnabled = options.showsTwoLists
        state.windowPaneLayout = paneLayout(options)
        state.popoverShowsPanes = options.panelShowsPanes
        if options.showsView { state.saveView(TestingWindowAccountProvider.seededView) }
        if options.syncsSettings {
            if options.hasViewClash { state.saveView(TestingWindowAccountProvider.clashingView) }
            state.settingsSync.turnOn(accountID: TestingWindowAccountProvider.firstAccountID)
            state.settingsSync.showsList = options.showsSettingsList
        }
        if let queueAPI {
            Task { await makeConflict(in: state, api: queueAPI) }
        }
        return state
    }

    private static func paneLayout(_ options: LaunchOptions) -> WindowPaneLayout {
        let lists = [TaskListPaneID.primary, .secondary].map { WindowPaneNode.leaf(WindowPaneLeaf(paneID: $0, role: .list)) }
        func split(_ axis: WindowPaneAxis, _ children: [WindowPaneNode]) -> WindowPaneNode {
            .split(WindowPaneSplit(axis: axis, children: children, fractions: [0.5, 0.5]))
        }
        switch options.panes {
        case "column":
            let editor = WindowPaneNode.leaf(WindowPaneLeaf(paneID: WindowPaneLayout.editorPaneID, role: .editor))
            return WindowPaneLayout(root: split(.horizontal, [split(.vertical, lists), editor]))
        case "lists":
            return WindowPaneLayout(root: split(.horizontal, lists))
        default:
            return .initial(sideBySide: options.showsTwoLists)
        }
    }

    private static func makeConflict(in state: AppState, api: QueueTestingWindowTasksAPI) async {
        await state.loadTaskLists()
        let taskID = "active-standalone"
        guard var task = state.tasks.first(where: { $0.id == taskID }), let listID = state.selectedListId else { return }
        await api.setOffline(true)
        task.title = "Edited offline"
        await state.updateTask(task)
        await api.editElsewhere(taskID: taskID, in: listID, title: "Edited on another device")
        await api.setOffline(false)
        await state.syncPendingEdits()
    }
}

extension AppState {
    /// The lists, the list on screen and the counts.
    func refreshEverything() async {
        guard isSignedIn, !isLoading else { return }
        errorMessage = nil
        await loadTaskLists()
        // The email lookup can fail at sign-in. Add Account waits for it.
        await refreshGoogleAccountProfileIfNeeded()
    }
}
