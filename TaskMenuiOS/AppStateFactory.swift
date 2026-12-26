import UIKit

/// Builds the one `AppState` of a launch.
@MainActor
enum AppStateFactory {
    /// The real Keychain and Google. The lists, and changes that have not
    /// reached Google, are saved on the device. iOS asks to allow
    /// notifications once a task with a due date is loaded.
    static func live(userDefaults: UserDefaults = .standard) -> AppState {
        #if DEBUG
        WidgetTestingMode.stop()
        #endif
        let state = AppState(
            userDefaults: userDefaults,
            taskCacheStore: FileTaskCacheStore(),
            pendingEditStore: FilePendingEditStore(),
            widgetPendingCompletions: TaskWidgetPendingCompletionStore(),
            networkMonitor: SystemNetworkPathMonitor(),
            accountProvider: KeychainGoogleAccountProvider()
        )
        loadEveryList(in: state)
        state.keepShownTasksFresh { UIApplication.shared.applicationState == .active }
        return state
    }

    /// A build without Google sign-in values: the demo and nothing else. It
    /// never opens the Keychain and has no widget to feed.
    static func demoOnly(userDefaults: UserDefaults = .standard) -> AppState {
        let state = AppState(
            authService: GoogleAuthService(keychain: TestingWindowKeychainService(), legacyKeychain: nil),
            userDefaults: userDefaults,
            dueDateNotificationService: NoOpDueDateNotificationService(),
            updateChecker: DisabledUpdateChecker(),
            widgetSnapshotPublisher: TaskWidgetSnapshotPublisher(store: TaskWidgetSnapshotStore(directoryURL: nil))
        )
        state.canSignIn = false
        loadEveryList(in: state)
        state.enterDemoMode()
        return state
    }

    /// Seeded fake lists, all in memory: no Keychain, no Google, no network.
    static func testing(_ options: LaunchOptions) -> AppState {
        let suiteName = "TaskMenu.TestingWindow"
        let userDefaults = UserDefaults(suiteName: suiteName) ?? .standard
        userDefaults.removePersistentDomain(forName: suiteName)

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
        let widgetStore = widgetStore(for: options)
        let hasTwoAccounts = options.hasTwoAccounts && !options.isSignedOut && !options.isDemo
        let state = AppState(
            authService: GoogleAuthService(keychain: TestingWindowKeychainService(), legacyKeychain: nil),
            api: api,
            userDefaults: userDefaults,
            dueDateNotificationService: options.hasReminders
                ? DueDateNotificationService(defaults: userDefaults) as any DueDateNotificationServicing
                : NoOpDueDateNotificationService(),
            updateChecker: DisabledUpdateChecker(),
            widgetSnapshotPublisher: TaskWidgetSnapshotPublisher(store: widgetStore),
            taskCacheStore: taskCacheStore,
            widgetPendingCompletions: widgetStore.pendingCompletions,
            accountProvider: hasTwoAccounts ? TestingWindowAccountProvider() : nil,
            accountSessions: hasTwoAccounts
                ? [
                    GoogleAccountSession(
                        accountID: TestingWindowAccountProvider.firstAccountID,
                        email: "testing-window@example.com",
                        api: api
                    ),
                    GoogleAccountSession(
                        accountID: TestingWindowAccountProvider.secondAccountID,
                        email: "work@example.com",
                        api: options.isOffline
                            ? OfflineTestingWindowTasksAPI() as any TasksAPIProtocol
                            : TestingWindowTasksAPI(secondAccount: true)
                    ),
                ]
                : [GoogleAccountSession(accountID: nil, email: "testing-window@example.com", api: api)]
        )
        if options.asksAboutSync { state.settingsSync.forgetDecision() }
        // The session list above marks the app signed in.
        state.isSignedIn = false
        loadEveryList(in: state)
        if options.isSignedOut { return state }
        if options.isDemo {
            state.enterDemoMode()
            return state
        }
        state.isSignedIn = true
        state.googleAccountProfile = GoogleAccountProfile(email: "testing-window@example.com")
        if options.isOffline, !hasTwoAccounts {
            taskCacheStore.save(TaskCacheSnapshot(
                accountEmail: nil,
                savedAt: Date().addingTimeInterval(-25 * 60),
                taskLists: TestingWindowTasksAPI.seededLists,
                tasksByListID: TestingWindowTasksAPI.seededTasksByListID()
            ))
            state.restoreSavedTasks()
        }
        state.sideBySideListsEnabled = options.showsTwoLists
        if options.showsView, hasTwoAccounts { state.saveView(TestingWindowAccountProvider.seededView) }
        if options.syncsSettings, hasTwoAccounts {
            if options.hasViewClash { state.saveView(TestingWindowAccountProvider.clashingView) }
            state.settingsSync.turnOn(accountID: TestingWindowAccountProvider.firstAccountID)
        }
        if let queueAPI {
            Task { await makeConflict(in: state, api: queueAPI) }
        }
        return state
    }

    /// The widget shows the sample tasks too, in Debug builds. Unit tests
    /// leave it alone.
    static func widgetStore(for options: LaunchOptions) -> TaskWidgetSnapshotStore {
        #if DEBUG
        let isUnitTest = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        if !isUnitTest { return WidgetTestingMode.start(isOffline: options.isWidgetOffline) }
        #endif
        return TaskWidgetSnapshotStore(directoryURL: nil)
    }

    static func makeConflict(in state: AppState, api: QueueTestingWindowTasksAPI) async {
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

    /// The lists screen shows each list's open tasks, and every list gets its
    /// reminders. The sweep behind the Mac's menu bar count fetches the lists
    /// that aren't on screen.
    static func loadEveryList(in state: AppState) {
        state.remindsAboutEveryList = true
        state.menuBarCounterMode = .openTasks
    }
}
