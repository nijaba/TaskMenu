import Foundation
import XCTest
@testable import TaskMenu

/// The hidden switch that shows the settings list, on every platform. All
/// async, which XCTest on Linux needs for main actor classes.
@MainActor
final class SettingsListTests: XCTestCase {
    private typealias D = AccountTestData
    private let suiteName = "SettingsListTests.\(UUID().uuidString)"
    private var defaults: UserDefaults!
    private var apiA: AccountFakeTasksAPI!
    private var apiB: AccountFakeTasksAPI!
    private var widget: WidgetSpy!
    private var reminders: RemindersSpy!

    override func setUp() async throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        apiA = AccountFakeTasksAPI(
            lists: [D.list("a1", "Work"), D.list("a2", "Errands")],
            tasksByListID: ["a1": [D.task("a1-t1")], "a2": [D.task("a2-t1")]]
        )
        // Not last on Google, and not the first account's.
        apiB = AccountFakeTasksAPI(
            lists: [D.list("b1", "Home"), D.list("b-settings", "TaskMenu settings"), D.list("b2", "Garden")],
            tasksByListID: [
                "b1": [D.task("b1-t1")], "b2": [],
                "b-settings": [D.task("s1", due: "2027-01-01T00:00:00.000Z"), D.task("s2")],
            ]
        )
        widget = WidgetSpy()
        reminders = RemindersSpy()
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    private func makeState(cache: any TaskCacheStoring = NoOpTaskCacheStore()) -> AppState {
        AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService(), legacyKeychain: InMemoryKeychainService()),
            api: apiA,
            userDefaults: defaults,
            dueDateNotificationService: reminders,
            widgetSnapshotPublisher: widget,
            taskCacheStore: cache,
            taskCacheSaveDelay: .zero,
            accountProvider: FakeGoogleAccountProvider(accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA),
            accountSessions: [
                GoogleAccountSession(accountID: D.accountA, email: D.emailA, api: apiA),
                GoogleAccountSession(accountID: D.accountB, email: D.emailB, api: apiB),
            ],
            settingsSync: SettingsSync(userDefaults: defaults, saveDelay: .milliseconds(10), secondLookDelay: .zero)
        )
    }

    private func wait(_ what: String, for condition: () async -> Bool, line: UInt = #line) async {
        for _ in 0..<300 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out: \(what)", line: line)
    }

    private let ordinary = ["a1", "a2", "b1", "b2"]
    private let all = ["a1", "a2", "b1", "b2", "b-settings"]

    func testTheSwitchShowsTheListLastInItsAccountAndHidesItAgain() async {
        let state = makeState()
        await state.loadTaskLists()
        XCTAssertFalse(state.settingsSync.showsList)
        XCTAssertEqual(state.taskLists.map(\.id), ordinary)

        state.settingsSync.showsList = true
        XCTAssertEqual(state.taskLists.map(\.id), all)
        XCTAssertEqual(state.taskLists.last?.accountID, D.accountB)
        XCTAssertEqual(state.ordinaryLists.map(\.id), ordinary)
        await state.loadTaskLists()
        XCTAssertEqual(state.taskLists.map(\.id), all)

        let relaunched = makeState()
        XCTAssertTrue(relaunched.settingsSync.showsList)
        await relaunched.loadTaskLists()
        XCTAssertEqual(relaunched.taskLists.map(\.id), all)

        state.settingsSync.showsList = false
        XCTAssertEqual(state.taskLists.map(\.id), ordinary)
        XCTAssertFalse(makeState().settingsSync.showsList)
    }

    func testAShownListStaysOutOfEverythingElse() async throws {
        let state = makeState()
        state.settingsSync.showsList = true
        state.menuBarCounterMode = .openTasks
        await state.loadTaskLists()
        await state.selectList("b-settings")
        XCTAssertEqual(state.primaryPane.tasks.map(\.id).sorted(), ["s1", "s2"])

        XCTAssertNil(state.openTaskCount(ofListID: "b-settings"))
        await wait("the count") { state.pendingTaskCount(for: .openTasks) == 3 }
        XCTAssertFalse(state.canManageTaskList("b-settings"))
        XCTAssertFalse(state.canDeleteTaskList("b-settings"))
        let task = try XCTUnwrap(state.primaryPane.tasks.first)
        XCTAssertEqual(state.moveDestinationLists(for: task, in: state.primaryPane).map(\.id), ["b1", "b2"])

        await state.selectList("b1")
        await state.waitForNotificationWork()
        let other = try XCTUnwrap(state.primaryPane.tasks.first)
        XCTAssertEqual(state.moveDestinationLists(for: other, in: state.primaryPane).map(\.id), ["b2"])
        XCTAssertEqual(state.bulkMoveDestinations(for: [other], in: state.primaryPane).map(\.id), ["b2"])
        await state.moveTask(other, toList: "b-settings")
        XCTAssertEqual(state.primaryPane.tasks.map(\.id), ["b1-t1"])

        await state.selectView(FixedView.all.id)
        XCTAssertEqual(state.viewResolution(in: state.primaryPane)?.lists.map(\.id), ordinary)
        XCTAssertFalse(state.primaryPane.tasks.contains { $0.id == "s1" })
        state.setNewTaskList("b-settings")
        XCTAssertEqual(state.newTaskList?.id, "a1")

        await state.selectList("b-settings")
        await state.refreshTasks()
        await state.waitForNotificationWork()
        XCTAssertFalse(reminders.listIDs.isEmpty)
        XCTAssertFalse(reminders.listIDs.contains("b-settings"))
        XCTAssertFalse(widget.catalogs.isEmpty)
        XCTAssertFalse(widget.catalogs.contains { $0.contains("b-settings") })
        XCTAssertFalse(widget.listIDs.contains("b-settings"))
        XCTAssertFalse(widget.defaults.contains("b-settings"))
    }

    func testTheSecondPaneNeverOpensOnIt() async {
        let state = makeState()
        state.settingsSync.showsList = true
        await state.loadTaskLists()
        await state.selectList("b2")
        state.sideBySideListsEnabled = true
        await state.loadTaskLists()
        XCTAssertEqual(state.secondaryPane.selectedListId, "a1")
    }

    func testHidingItWhileOpenLosesNothingTypedThere() async throws {
        let state = makeState()
        state.settingsSync.showsList = true
        await state.loadTaskLists()
        await state.selectList("b-settings")
        let task = try XCTUnwrap(state.primaryPane.tasks.first { $0.id == "s2" })

        state.settingsSync.showsList = false
        XCTAssertEqual(state.primaryPane.selectedListId, "a1")
        XCTAssertTrue(state.isHiddenSettingsList("b-settings"))
        var edited = task
        edited.notes = "Typed before"
        state.saveEdit(before: task, after: edited, listID: "b-settings")
        state.saveNewTask(title: "New", listID: "b-settings")
        await wait("the edit") { await self.apiB.recordedCalls().contains("updateTask:b-settings") }
        await wait("the new task") { await self.apiB.recordedCalls().contains("createTask:b-settings") }
        let calls = await apiA.recordedCalls()
        XCTAssertFalse(calls.contains { $0.hasSuffix(":b-settings") })
        let saved = try await apiB.listTasks(listId: "b-settings", showCompleted: true, showHidden: true)
        XCTAssertEqual(saved.first { $0.id == "s2" }?.notes, "Typed before")
        XCTAssertEqual(state.taskLists.map(\.id), ordinary)
    }

    /// The Mac's editor stays open on the task, and saves through its pane.
    func testAnEditorLeftOpenOnAHiddenListSavesToIt() async throws {
        let state = makeState()
        state.settingsSync.showsList = true
        await state.loadTaskLists()
        await state.selectList("b-settings")
        let task = try XCTUnwrap(state.primaryPane.tasks.first { $0.id == "s2" })
        func save(_ notes: String, over opened: TaskItem) async -> TaskItem {
            var edited = opened
            edited.notes = notes
            let outcome = await state.updateTask(edited, openedAs: opened, openedInListID: "b-settings")
            XCTAssertEqual(outcome, .saved)
            return edited
        }

        state.settingsSync.showsList = false
        XCTAssertEqual(state.primaryPane.selectedListId, "a1")
        let saved = await save("Typed while hidden", over: task)
        let subtask = await state.addSubtask(title: "Subtask", parentId: "s2")
        XCTAssertNotNil(subtask)

        // Shown again, with the pane still on another list.
        state.settingsSync.showsList = true
        _ = await save("Typed after", over: saved)

        let calls = await apiA.recordedCalls() + apiB.recordedCalls()
        XCTAssertEqual(calls.filter { $0.hasPrefix("updateTask:") }, ["updateTask:b-settings", "updateTask:b-settings"])
        XCTAssertEqual(calls.filter { $0.hasPrefix("createTask:") }, ["createTask:b-settings"])
        let tasks = try await apiB.listTasks(listId: "b-settings", showCompleted: true, showHidden: true)
        XCTAssertEqual(tasks.first { $0.id == "s2" }?.notes, "Typed after")
        XCTAssertNil(state.errorMessage)
    }

    func testAnEditInTheListTakesEffectHereByItself() async throws {
        let state = makeState()
        // Changed here, so the list holds it: an untouched setting is only in Defaults, which is never read.
        state.notesPreviewEnabled = false
        state.settingsSync.turnOn(accountID: D.accountB)
        await state.settingsSync.sync()
        state.settingsSync.showsList = true
        await state.loadTaskLists()
        await state.settingsSync.sync()
        await state.selectList("b-settings")
        XCTAssertFalse(state.notesPreviewEnabled)
        let page = try XCTUnwrap(state.primaryPane.tasks.first { $0.notes?.contains("Show notes in the task list: off") == true })
        var edited = page
        edited.notes = page.notes?.replacingOccurrences(
            of: "Show notes in the task list: off", with: "Show notes in the task list: on"
        )
        state.saveEdit(before: page, after: edited, listID: "b-settings")
        await wait("the setting") { state.notesPreviewEnabled }

        // And the other way: a setting changed here shows in the open list.
        state.notesPreviewEnabled = false
        await wait("the list") {
            state.primaryPane.tasks.contains { $0.notes?.contains("Show notes in the task list: off") == true }
        }
    }

    func testDeletingTheSyncedSettingsTakesTheListAway() async {
        apiB = AccountFakeTasksAPI(lists: [D.list("b1", "Home")])
        let state = makeState()
        await state.loadTaskLists()
        state.settingsSync.showsList = true
        XCTAssertEqual(state.taskLists.map(\.id), ["a1", "a2", "b1"])
        XCTAssertTrue(SettingsSyncPresentation.showListNote(of: state.settingsSync).hasPrefix("No account has"))

        // The list the sync makes appears at once.
        state.settingsSync.turnOn(accountID: D.accountB)
        await state.settingsSync.sync()
        XCTAssertEqual(state.taskLists.last?.title, "TaskMenu settings")
        XCTAssertFalse(SettingsSyncPresentation.showListNote(of: state.settingsSync).hasPrefix("No account has"))

        let isDeleted = await state.settingsSync.deleteList(accountID: D.accountB)
        XCTAssertTrue(isDeleted)
        XCTAssertEqual(state.taskLists.map(\.id), ["a1", "a2", "b1"])
    }

    func testTheSwitchIsNotOneOfTheSyncedSettings() async {
        let state = makeState()
        let before = state.currentAppSettings
        state.settingsSync.showsList = true
        XCTAssertEqual(state.currentAppSettings, before)
    }

    func testSigningOutClearsTheListWithTheOthers() async {
        let state = makeState()
        state.settingsSync.showsList = true
        await state.loadTaskLists()
        state.signOut()
        XCTAssertEqual(state.taskLists, [])
        XCTAssertTrue(state.settingsSync.showsList)
    }

    func testOnlyFiveClicksInARowCount() async {
        var clicks = VersionClicks()
        let start = Date(timeIntervalSince1970: 0)
        func click(_ second: TimeInterval) -> Bool { clicks.click(at: start + second) }
        XCTAssertEqual([0, 0.3, 0.6, 0.9].map(click), [false, false, false, false])
        // Too late: it is the first of the next five.
        XCTAssertEqual([3, 3.5, 4, 4.5, 5, 5.5].map(click), [false, false, false, false, true, false])
    }
}

private final class WidgetSpy: TaskWidgetSnapshotPublishing, @unchecked Sendable {
    private(set) var catalogs: [[String]] = []
    private(set) var listIDs: [String] = []
    private(set) var defaults: [String?] = []
    func publishCatalog(authentication: TaskWidgetAuthenticationState, lists: [TaskList], defaultListID: String?) {
        catalogs.append(lists.map(\.id))
        defaults.append(defaultListID)
    }
    func publishList(id: String, title: String, tasks: [TaskItem], requestStartedAt: Date) { listIDs.append(id) }
    func setDefaultListID(_ id: String?) { defaults.append(id) }
    func setAccountKey(_ key: String?) {}
    func clear() {}
}

private final class RemindersSpy: DueDateNotificationServicing, @unchecked Sendable {
    private let lock = NSLock()
    private var synced: [String] = []
    var listIDs: [String] { lock.withLock { synced } }
    func syncNotifications(for tasks: [TaskItem], in list: TaskList, accountName: String?) async {
        lock.withLock { synced.append(list.id) }
    }
    func removeNotifications(forTaskIDs taskIDs: [String], inListID listID: String) async {}
    func removeNotifications(forListID listID: String) async {}
    func removeNotifications(forAccountID accountID: String) async {}
    func replaceID(_ temporaryID: String, with id: String) async {}
    func removeAllNotifications() async {}
}
