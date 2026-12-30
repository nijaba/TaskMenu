import XCTest
@testable import TaskMenu

/// The saved task cache and the offline edit queue with two accounts: each
/// account has its own files (named by account ID, never by email), the old
/// single files move to the account they name, an offline launch shows every
/// account's lists, and queued edits go to their own account.
@MainActor
final class AppStateMultiAccountOfflineTests: XCTestCase {
    private typealias D = AccountTestData
    private typealias T = OfflineEditTestCase

    private var apiA: ServerTasksAPI!
    private var apiB: ServerTasksAPI!
    private var monitor: FakeNetworkMonitor!
    private var cacheStore: AccountTaskCacheStoreDouble!
    private var editStore: AccountPendingEditStoreDouble!
    private var widgetStore: TaskWidgetPendingCompletionStore!
    private var userDefaults: UserDefaults!
    private var userDefaultsSuiteName: String!

    override func setUp() async throws {
        userDefaultsSuiteName = "dev.crazytan.TaskMenu.tests.multiaccountoffline.\(UUID().uuidString)"
        userDefaults = UserDefaults(suiteName: userDefaultsSuiteName)
        userDefaults.removePersistentDomain(forName: userDefaultsSuiteName)
        monitor = FakeNetworkMonitor()
        cacheStore = AccountTaskCacheStoreDouble()
        editStore = AccountPendingEditStoreDouble()
        widgetStore = TaskWidgetPendingCompletionStore(directoryURL: FileManager.default.temporaryDirectory
            .appendingPathComponent("AppStateMultiAccountOfflineTests-\(UUID().uuidString)"))
        apiA = ServerTasksAPI(
            taskLists: [T.list("a1", "Inbox")],
            tasksByListID: ["a1": [T.task("ta1", "Buy milk", position: 0), T.task("ta2", "Call Sam", position: 1)]]
        )
        apiB = ServerTasksAPI(
            taskLists: [T.list("b1", "Work")],
            tasksByListID: ["b1": [T.task("tb1", "Write report", position: 0)]]
        )
    }

    override func tearDown() async throws {
        if let userDefaultsSuiteName {
            userDefaults.removePersistentDomain(forName: userDefaultsSuiteName)
        }
        if let directory = widgetStore?.directoryURL {
            try? FileManager.default.removeItem(at: directory)
        }
        widgetStore = nil
        apiA = nil
        apiB = nil
    }

    // MARK: Helpers

    private func makeState(provider: FakeGoogleAccountProvider? = nil) -> AppState {
        AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService(), legacyKeychain: InMemoryKeychainService()),
            api: apiA,
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService(),
            widgetSnapshotPublisher: NoOpTaskWidgetSnapshotPublisher(),
            taskCacheStore: cacheStore,
            taskCacheSaveDelay: .zero,
            pendingEditStore: editStore,
            widgetPendingCompletions: widgetStore,
            networkMonitor: monitor,
            accountProvider: provider ?? FakeGoogleAccountProvider(
                accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA
            ),
            accountSessions: [
                GoogleAccountSession(accountID: D.accountA, email: D.emailA, api: apiA),
                GoogleAccountSession(accountID: D.accountB, email: D.emailB, api: apiB),
            ]
        )
    }

    /// Both accounts' lists loaded from Google, each list's tasks fetched
    /// once, and the primary pane back on account A's list.
    private func makeOnlineState() async -> AppState {
        let state = makeState()
        await state.loadTaskLists()
        await state.selectList("b1", in: state.primaryPane)
        await state.selectList("a1", in: state.primaryPane)
        return state
    }

    private func makeOfflineState() async -> AppState {
        let state = await makeOnlineState()
        await apiA.setOffline(true)
        await apiB.setOffline(true)
        monitor.send(false)
        return state
    }

    private func goOnline(_ state: AppState) async {
        await apiA.setOffline(false)
        await apiB.setOffline(false)
        monitor.send(true)
        await state.waitForPendingEditSync()
    }

    /// Renames a task of `listID`, shown in the primary pane.
    private func rename(_ taskID: String, in listID: String, to title: String, state: AppState) async throws {
        await state.selectList(listID, in: state.primaryPane)
        var task = try XCTUnwrap(
            state.cachedTasks(forListID: listID)?.first { $0.id == taskID },
            "\(taskID) is shown"
        )
        task.title = title
        await state.updateTask(task, in: state.primaryPane)
    }

    private func savedCache(_ email: String, lists: [TaskList], tasks: [String: [TaskItem]], minutesAgo: Double) -> TaskCacheSnapshot {
        TaskCacheSnapshot(
            accountEmail: email,
            savedAt: Date().addingTimeInterval(-minutesAgo * 60),
            taskLists: lists,
            tasksByListID: tasks
        )
    }

    private func queuedRename(_ taskID: String, in listID: String, from old: String, to new: String) -> PendingEditQueue {
        var queue = PendingEditQueue()
        let before = T.task(taskID, old)
        var after = before
        after.title = new
        queue.enqueue(.update(listID: listID, before: before, after: after))
        return queue
    }

    // MARK: Saved task cache

    func testEachAccountSavesItsOwnTaskCache() async throws {
        let state = await makeOnlineState()
        await state.selectList("b1", in: state.primaryPane)
        await state.waitForTaskCacheSave()

        let savedA = try XCTUnwrap(cacheStore.snapshots[D.accountA], "account A has its own file")
        let savedB = try XCTUnwrap(cacheStore.snapshots[D.accountB], "account B has its own file")
        XCTAssertEqual(savedA.taskLists.map(\.id), ["a1"])
        XCTAssertEqual(savedB.taskLists.map(\.id), ["b1"])
        XCTAssertEqual(savedA.accountEmail, D.emailA)
        XCTAssertEqual(savedB.accountEmail, D.emailB)
        XCTAssertEqual(savedB.tasksByListID["b1"]?.map(\.id), ["tb1"])
        XCTAssertNil(savedA.tasksByListID["b1"], "another account's tasks never land in this file")
        XCTAssertNil(cacheStore.snapshots[nil] ?? nil, "nothing is written to the old single file")
    }

    func testAnOfflineLaunchShowsEveryAccountsSavedLists() async throws {
        await apiA.setOffline(true)
        await apiB.setOffline(true)
        monitor.send(false)
        cacheStore.snapshots[D.accountA] = savedCache(
            D.emailA, lists: [T.list("a1", "Inbox")], tasks: ["a1": [T.task("ta1", "Buy milk")]], minutesAgo: 10
        )
        cacheStore.snapshots[D.accountB] = savedCache(
            D.emailB, lists: [T.list("b1", "Work")], tasks: ["b1": [T.task("tb1", "Write report")]], minutesAgo: 30
        )

        let state = makeState()
        await state.loadTaskLists()

        XCTAssertEqual(state.taskLists.map(\.id), ["a1", "b1"], "both accounts' lists, in account order")
        XCTAssertEqual(state.taskLists.map(\.accountID), [D.accountA, D.accountB])
        XCTAssertEqual(state.cachedTasks(forListID: "b1")?.map(\.id), ["tb1"])
        let savedAt = try XCTUnwrap(state.savedTasksDate)
        XCTAssertLessThan(savedAt, Date().addingTimeInterval(-25 * 60), "the oldest account's save time is shown")
        XCTAssertEqual(state.accountEmail(forListID: "b1"), D.emailB)
    }

    func testTheOldSingleCacheMovesToTheAccountItNames() throws {
        cacheStore.snapshots[nil] = savedCache(
            D.emailB, lists: [T.list("b1", "Work")], tasks: ["b1": [T.task("tb1", "Write report")]], minutesAgo: 5
        )

        let state = makeState()

        XCTAssertNil(cacheStore.snapshots[nil] ?? nil, "the old file is gone")
        let moved = try XCTUnwrap(cacheStore.snapshots[D.accountB])
        XCTAssertEqual(moved.taskLists.map(\.id), ["b1"])
        XCTAssertNil(cacheStore.snapshots[D.accountA], "the other account gets nothing")
        XCTAssertEqual(state.taskLists.first { $0.id == "b1" }?.accountID, D.accountB)
    }

    func testAnOldCacheNamingNoKnownAccountIsDeleted() {
        cacheStore.snapshots[nil] = savedCache(
            "someone.else@example.com", lists: [T.list("x1", "Other")], tasks: [:], minutesAgo: 5
        )

        let state = makeState()

        XCTAssertNil(cacheStore.snapshots[nil] ?? nil)
        XCTAssertTrue(cacheStore.snapshots.isEmpty)
        XCTAssertFalse(state.taskLists.contains { $0.id == "x1" })
    }

    // MARK: Offline edit queue

    func testEachAccountQueuesToItsOwnFile() async throws {
        let state = await makeOfflineState()

        try await rename("ta1", in: "a1", to: "Buy oat milk", state: state)
        try await rename("tb1", in: "b1", to: "Write the report", state: state)
        // Selecting b1 retried the queue; that attempt fails offline.
        await state.waitForPendingEditSync()

        XCTAssertEqual(state.pendingEditCount, 2, "the strip counts every account's changes")
        XCTAssertEqual(state.statusLine()?.text.hasPrefix("Offline · 2 changes waiting"), true)
        let queuedA = try XCTUnwrap(editStore.snapshots[D.accountA])
        let queuedB = try XCTUnwrap(editStore.snapshots[D.accountB])
        XCTAssertEqual(queuedA.queue.edits.map(\.taskID), ["ta1"])
        XCTAssertEqual(queuedB.queue.edits.map(\.taskID), ["tb1"])
        XCTAssertEqual(queuedB.accountEmail, D.emailB)
        XCTAssertNil(editStore.snapshots[nil] ?? nil)
    }

    func testQueuedEditsReplayToTheirOwnAccount() async throws {
        let state = await makeOfflineState()
        try await rename("tb1", in: "b1", to: "Write the report", state: state)
        try await rename("ta1", in: "a1", to: "Buy oat milk", state: state)

        await goOnline(state)

        let writesA = await apiA.writes
        let writesB = await apiB.writes
        XCTAssertEqual(writesA, ["update ta1 Buy oat milk"])
        XCTAssertEqual(writesB, ["update tb1 Write the report"])
        XCTAssertEqual(state.pendingEditCount, 0)
        XCTAssertTrue(editStore.snapshots.isEmpty, "both queue files are deleted once sent")
    }

    func testTheOldQueueMovesToTheAccountItNames() async throws {
        editStore.snapshots[nil] = PendingEditSnapshot(
            accountEmail: D.emailB,
            queue: queuedRename("tb1", in: "b1", from: "Write report", to: "Write the report"),
            conflicts: []
        )
        await apiA.setOffline(true)
        await apiB.setOffline(true)
        monitor.send(false)

        let state = makeState()

        XCTAssertEqual(state.pendingEditCount, 1)
        XCTAssertNil(editStore.snapshots[nil] ?? nil, "the old file is gone")
        let moved = try XCTUnwrap(editStore.snapshots[D.accountB])
        XCTAssertEqual(moved.queue.edits.map(\.accountID), [D.accountB])

        await goOnline(state)
        let writesA = await apiA.writes
        let writesB = await apiB.writes
        XCTAssertTrue(writesA.isEmpty)
        XCTAssertEqual(writesB, ["update tb1 Write the report"])
    }

    func testAnOldQueueNamingNoKnownAccountIsKeptForLater() async {
        editStore.snapshots[nil] = PendingEditSnapshot(
            accountEmail: "third@example.com",
            queue: queuedRename("tc1", in: "c1", from: "Plan trip", to: "Plan the trip"),
            conflicts: []
        )

        let state = makeState()

        XCTAssertEqual(state.pendingEditCount, 0, "no account here owns it")
        XCTAssertNotNil(editStore.snapshots[nil] ?? nil, "unsynced edits are never deleted unread")
    }

    func testAnOldQueueMovesToItsAccountWhenThatAccountIsAdded() async throws {
        let accountC = "100000000000000000033"
        editStore.snapshots[nil] = PendingEditSnapshot(
            accountEmail: "third@example.com",
            queue: queuedRename("tc1", in: "c1", from: "Plan trip", to: "Plan the trip"),
            conflicts: []
        )
        let apiC = ServerTasksAPI(taskLists: [T.list("c1", "Home")], tasksByListID: ["c1": [T.task("tc1", "Plan trip")]])
        await apiA.setOffline(true)
        await apiB.setOffline(true)
        await apiC.setOffline(true)
        monitor.send(false)
        let provider = FakeGoogleAccountProvider(accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA)
        provider.nextSignIn = GoogleAccountSession(accountID: accountC, email: "third@example.com", api: apiC)
        let state = makeState(provider: provider)

        await state.addAccount()

        XCTAssertEqual(state.pendingEditCount, 1)
        XCTAssertNil(editStore.snapshots[nil] ?? nil)
        XCTAssertEqual(editStore.snapshots[accountC]?.queue.edits.map(\.accountID), [accountC])
    }

    func testAnOldQueueJoinsItsAccountsQueueInsteadOfReplacingIt() async throws {
        await apiA.setOffline(true)
        await apiB.setOffline(true)
        monitor.send(false)
        editStore.snapshots[D.accountB] = PendingEditSnapshot(
            accountEmail: D.emailB,
            queue: queuedRename("tb1", in: "b1", from: "Write report", to: "Write the report"),
            conflicts: []
        )
        editStore.snapshots[nil] = PendingEditSnapshot(
            accountEmail: D.emailB,
            queue: queuedRename("tb2", in: "b1", from: "Send invoice", to: "Send the invoice"),
            conflicts: []
        )

        let state = makeState()

        XCTAssertEqual(state.pendingEditCount, 2, "neither queue is lost")
        XCTAssertNil(editStore.snapshots[nil] ?? nil)
        XCTAssertEqual(Set(editStore.snapshots[D.accountB]?.queue.edits.compactMap(\.taskID) ?? []), ["tb1", "tb2"])
    }

    func testAConflictIsCheckedAgainstItsOwnAccount() async throws {
        let state = await makeOfflineState()
        try await rename("tb1", in: "b1", to: "Write the report", state: state)
        await apiB.editElsewhere("tb1", in: "b1", title: "Write the summary")

        await goOnline(state)

        XCTAssertEqual(state.pendingEditConflicts.count, 1)
        let conflict = try XCTUnwrap(state.pendingEditConflicts.first)
        XCTAssertEqual(conflict.reason, .changedElsewhere)
        XCTAssertEqual(state.accountEmail(for: conflict), D.emailB, "the Review list names the account")
        let writesA = await apiA.writes
        XCTAssertTrue(writesA.isEmpty)
        XCTAssertEqual(editStore.snapshots[D.accountB]?.conflicts.count, 1)
        XCTAssertNil(editStore.snapshots[D.accountA])
    }

    func testKeepMineSendsTheChangeToItsOwnAccount() async throws {
        let state = await makeOfflineState()
        try await rename("tb1", in: "b1", to: "Write the report", state: state)
        await apiB.editElsewhere("tb1", in: "b1", title: "Write the summary")
        await goOnline(state)
        let conflict = try XCTUnwrap(state.pendingEditConflicts.first)

        await state.resolveConflict(conflict.id, keepingMine: true)

        let writesA = await apiA.writes
        let writesB = await apiB.writes
        XCTAssertTrue(writesA.isEmpty)
        XCTAssertEqual(writesB, ["update tb1 Write the report"])
        XCTAssertTrue(state.pendingEditConflicts.isEmpty)
    }

    func testAnExpiredAccountKeepsItsChangesWhileTheOthersSync() async throws {
        let state = await makeOfflineState()
        try await rename("tb1", in: "b1", to: "Write the report", state: state)
        try await rename("ta1", in: "a1", to: "Buy oat milk", state: state)
        await apiB.failWrite(startingWith: "update tb1", with: APIError.unauthorized)

        await goOnline(state)

        let writesA = await apiA.writes
        XCTAssertEqual(writesA, ["update ta1 Buy oat milk"], "account A still syncs")
        XCTAssertTrue(state.isSignedIn)
        XCTAssertEqual(state.accounts.first { $0.id == D.accountB }?.needsSignIn, true)
        XCTAssertEqual(state.pendingEditCount, 1, "B's change waits for B to sign in again")
        XCTAssertEqual(editStore.snapshots[D.accountB]?.queue.edits.map(\.taskID), ["tb1"])
        XCTAssertNil(editStore.snapshots[D.accountA])
    }

    func testAMoveAnExpiredAccountRefusedWaitsForItsNextSignIn() async throws {
        let state = await makeOnlineState()
        await apiA.failWrite(startingWith: "move ta2", with: APIError.unauthorized)

        await state.moveTask(T.task("ta2", "Call Sam", position: 1), toParent: nil, after: nil)
        await state.waitForPendingEditSync()

        XCTAssertTrue(state.isSignedIn, "account B still works")
        XCTAssertEqual(state.accounts.first { $0.id == D.accountA }?.needsSignIn, true)
        XCTAssertEqual(editStore.snapshots[D.accountA]?.queue.edits.map(\.taskID), ["ta2"])
        XCTAssertNil(editStore.snapshots[D.accountB])

        // Moves in the working account still go out.
        await state.selectList("b1", in: state.primaryPane)
        await state.addTask(title: "Send report", in: state.primaryPane)
        await state.waitForPendingEditSync()
        let added = try XCTUnwrap(state.primaryPane.tasks.first { $0.title == "Send report" })
        await state.moveTask(added, toParent: nil, after: nil, in: state.primaryPane)
        await state.waitForPendingEditSync()
        let writesB = await apiB.writes
        XCTAssertEqual(writesB.filter { $0.hasPrefix("move") }.count, 1)
    }

    func testSyncAndSignOutDoesNotWaitForAnExpiredAccount() async throws {
        let state = await makeOfflineState()
        try await rename("tb1", in: "b1", to: "Write the report", state: state)
        await apiB.failWrite(startingWith: "update tb1", with: APIError.unauthorized)
        await goOnline(state)

        await state.signOutAfterSync()

        XCTAssertTrue(state.isSignedIn)
        XCTAssertNil(state.pendingSignOut)
        XCTAssertEqual(state.errorMessage, "Not signed out: 1 change waits for its account to sign in again.")
    }

    // MARK: Widget completions made offline

    private func widgetTapsOffline(_ taskID: String, in listID: String, title: String, account: String?) throws {
        try widgetStore.append([
            TaskWidgetPendingCompletion(
                listID: listID,
                task: TaskWidgetTaskSnapshot(id: taskID, title: title, updated: ServerTasksAPI.baseUpdated),
                accountID: account
            ),
        ])
    }

    func testAWidgetTapIsQueuedForAndSentByItsOwnAccount() async throws {
        let state = await makeOfflineState()
        try widgetTapsOffline("ta1", in: "a1", title: "Buy milk", account: D.accountA)
        try widgetTapsOffline("tb1", in: "b1", title: "Write report", account: D.accountB)

        state.importWidgetCompletions()

        XCTAssertEqual(editStore.snapshots[D.accountA]?.queue.edits.map(\.taskID), ["ta1"])
        XCTAssertEqual(editStore.snapshots[D.accountB]?.queue.edits.map(\.taskID), ["tb1"])
        XCTAssertEqual(editStore.snapshots[D.accountA]?.widgetCompletionIDs?.count, 1)
        XCTAssertEqual(editStore.snapshots[D.accountB]?.widgetCompletionIDs?.count, 1)

        await goOnline(state)
        let writesA = await apiA.writes
        let writesB = await apiB.writes
        XCTAssertEqual(writesA, ["update ta1 Buy milk completed"])
        XCTAssertEqual(writesB, ["update tb1 Write report completed"])
        XCTAssertEqual(widgetStore.read(), [])
    }

    func testWidgetTapsTakenByAnEarlierLaunchAreNotTakenTwice() async throws {
        let state = await makeOfflineState()
        try widgetTapsOffline("tb1", in: "b1", title: "Write report", account: D.accountB)
        state.importWidgetCompletions()

        let relaunched = makeState()

        XCTAssertEqual(relaunched.pendingEditCount, 1)
        await goOnline(relaunched)
        let writesB = await apiB.writes
        XCTAssertEqual(writesB.count, 1)
        XCTAssertEqual(widgetStore.read(), [])
    }

    func testAWidgetTapOfAnAccountNotHereWaitsForIt() async throws {
        let state = await makeOfflineState()
        try widgetTapsOffline("tc1", in: "c1", title: "Theirs", account: "account-elsewhere")

        state.importWidgetCompletions()
        await goOnline(state)

        XCTAssertEqual(state.pendingEditCount, 0)
        XCTAssertEqual(widgetStore.read().map(\.task.id), ["tc1"])
    }

    func testRemovingAnAccountDropsOnlyItsWidgetTaps() async throws {
        let state = await makeOfflineState()
        try widgetTapsOffline("ta1", in: "a1", title: "Buy milk", account: D.accountA)
        state.importWidgetCompletions()
        // One taken into the queue, one not yet.
        try widgetTapsOffline("tb1", in: "b1", title: "Write report", account: D.accountB)

        await state.removeAccount(D.accountB)

        XCTAssertEqual(widgetStore.read().map(\.task.id), ["ta1"])
        XCTAssertEqual(state.pendingEditCount, 1)
    }

    func testSigningOutDropsEveryAccountsWidgetTaps() async throws {
        let state = await makeOfflineState()
        try widgetTapsOffline("ta1", in: "a1", title: "Buy milk", account: D.accountA)
        state.importWidgetCompletions()
        try widgetTapsOffline("tb1", in: "b1", title: "Write report", account: D.accountB)

        state.signOut()

        XCTAssertEqual(widgetStore.read(), [])
    }

    func testRemovingAnAccountDropsOnlyItsUnsyncedChanges() async throws {
        let state = await makeOfflineState()
        try await rename("ta1", in: "a1", to: "Buy oat milk", state: state)
        try await rename("tb1", in: "b1", to: "Write the report", state: state)
        await state.waitForTaskCacheSave()
        XCTAssertEqual(state.unsyncedChangeCount(forAccountID: D.accountB), 1)
        XCTAssertEqual(state.unsyncedChangeCount(forAccountID: D.accountA), 1)

        await state.removeAccount(D.accountB)

        XCTAssertEqual(state.pendingEditCount, 1)
        XCTAssertNil(editStore.snapshots[D.accountB])
        XCTAssertNil(cacheStore.snapshots[D.accountB])
        XCTAssertEqual(editStore.snapshots[D.accountA]?.queue.edits.map(\.taskID), ["ta1"])
        XCTAssertNotNil(cacheStore.snapshots[D.accountA])
    }

    // MARK: An account removed during a request

    /// The removed account's server and list, then those of the one that stays.
    private func sides(removing accountID: String) -> (ServerTasksAPI, String, ServerTasksAPI, String) {
        accountID == D.accountB ? (apiB, "b1", apiA, "a1") : (apiA, "a1", apiB, "b1")
    }

    private func startOver() async throws {
        try await tearDown()
        try await setUp()
    }

    private func checkOnlyTheRemovedAccountLeft(_ state: AppState, _ accountID: String, line: UInt) {
        XCTAssertTrue(state.isSignedIn, line: line)
        XCTAssertEqual(state.accounts.map(\.id), [accountID == D.accountB ? D.accountA : D.accountB], line: line)
        XCTAssertEqual(state.taskLists.map(\.id), [sides(removing: accountID).3], line: line)
        XCTAssertEqual(state.pendingEditCount, 0, line: line)
        XCTAssertTrue(state.pendingEditConflicts.isEmpty, line: line)
        XCTAssertNil(state.errorMessage, line: line)
    }

    /// Queues `change` in the account, and a task in the other one behind it,
    /// goes online, and removes the account while the replay waits: for the
    /// fetch of `listID` (the lists when nil), or else for the first write.
    private func removeDuringReplay(
        _ accountID: String,
        fetching listID: String?? = .none,
        before pausing: (ServerTasksAPI) async -> Void = { _ in },
        expecting writes: [String] = [],
        line: UInt = #line,
        change: (AppState, String) async throws -> Void
    ) async throws {
        let (removed, removedList, other, otherList) = sides(removing: accountID)
        let state = await makeOfflineState()
        try await change(state, removedList)
        await state.selectList(otherList, in: state.primaryPane)
        await state.addTask(title: "Behind", in: state.primaryPane)
        await state.waitForPendingEditSync()
        XCTAssertEqual(state.pendingEditCount, 2, line: line)
        if let listID {
            await removed.pauseFetch(ofList: listID)
        } else {
            await removed.pause(beforeWrite: 1)
        }
        await pausing(removed)
        await apiA.setOffline(false)
        await apiB.setOffline(false)
        monitor.send(true)
        try await waitUntilPaused(removed, line: line)

        await remove(accountID, from: state, thenResume: removed, line: line)
        await state.waitForPendingEditSync()

        let toRemoved = await removed.writes
        let toOther = await other.writes
        XCTAssertEqual(toRemoved, writes, line: line)
        XCTAssertEqual(toOther, ["create \(otherList) Behind"], line: line)
        checkOnlyTheRemovedAccountLeft(state, accountID, line: line)
    }

    /// The removal ends with a refresh, which waits for a move on its way.
    private func remove(
        _ accountID: String,
        from state: AppState,
        thenResume api: ServerTasksAPI,
        line: UInt
    ) async {
        let removal = Task { await state.removeAccount(accountID) }
        for _ in 0..<400 where state.accounts.count > 1 {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertEqual(state.accounts.count, 1, line: line)
        await api.resume()
        await removal.value
    }

    private func waitUntilPaused(_ api: ServerTasksAPI, line: UInt) async throws {
        for _ in 0..<400 {
            if await api.isPaused { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("No request was paused", line: line)
        throw CancellationError()
    }

    func testAListOfARemovedAccountIsNotSentAnyMore() async throws {
        for account in [D.accountB, D.accountA] {
            try await startOver()
            try await removeDuringReplay(account, fetching: .some(nil)) { state, _ in
                await state.createTaskList(title: "Ideas", in: state.primaryPane, accountID: account)
            }
        }
    }

    func testATaskOfARemovedAccountIsNotSentAnyMore() async throws {
        for account in [D.accountB, D.accountA] {
            try await startOver()
            let list = sides(removing: account).1
            try await removeDuringReplay(account, fetching: list) { state, list in
                await state.selectList(list, in: state.primaryPane)
                await state.addTask(title: "Book room", in: state.primaryPane)
            }
        }
    }

    func testAConflictOfARemovedAccountIsNotKept() async throws {
        for account in [D.accountB, D.accountA] {
            try await startOver()
            let (_, list, _, _) = sides(removing: account)
            let task = account == D.accountB ? "tb1" : "ta1"
            try await removeDuringReplay(account, fetching: list, before: { api in
                await api.editElsewhere(task, in: list, title: "Changed elsewhere")
            }) { state, list in
                try await rename(task, in: list, to: "Changed here", state: state)
            }
        }
    }

    /// Removing an account revokes its access, so Google may refuse what was
    /// already on its way.
    func testARefusalAfterTheRemovalLeavesTheOtherAccountSignedIn() async throws {
        for account in [D.accountB, D.accountA] {
            try await startOver()
            try await removeDuringReplay(account, before: { api in
                await api.failWrite(startingWith: "createList", with: APIError.unauthorized)
            }) { state, _ in
                await state.createTaskList(title: "Ideas", in: state.primaryPane, accountID: account)
            }
        }
    }

    /// The same for a request sent directly, with nothing queued.
    private func removeDuringRequest(
        _ accountID: String,
        refusing: Bool = true,
        line: UInt = #line,
        request: @escaping @MainActor (AppState, String, String) async -> Void
    ) async throws {
        let (removed, list, other, _) = sides(removing: accountID)
        let state = await makeOnlineState()
        await state.selectList(list, in: state.primaryPane)
        await removed.pause(beforeWrite: 1)
        if refusing { await removed.failWrite(startingWith: "", with: APIError.unauthorized) }
        let sending = Task { await request(state, list, accountID == D.accountB ? "tb1" : "ta1") }
        try await waitUntilPaused(removed, line: line)

        await remove(accountID, from: state, thenResume: removed, line: line)
        await sending.value
        await state.waitForPendingEditSync()

        let toOther = await other.writes
        XCTAssertEqual(toOther, [], line: line)
        checkOnlyTheRemovedAccountLeft(state, accountID, line: line)
    }

    func testADirectRequestRefusedAfterTheRemovalLeavesTheOtherAccountSignedIn() async throws {
        for account in [D.accountB, D.accountA] {
            try await startOver()
            try await removeDuringRequest(account) { state, _, _ in
                await state.addTask(title: "Book room", in: state.primaryPane)
            }
            try await startOver()
            try await removeDuringRequest(account) { state, _, _ in
                await state.createTaskList(title: "Ideas", in: state.primaryPane, accountID: account)
            }
            try await startOver()
            try await removeDuringRequest(account) { state, list, _ in
                await state.renameTaskList(list, to: "Renamed")
            }
            try await startOver()
            try await removeDuringRequest(account) { state, list, task in
                guard let shown = state.cachedTasks(forListID: list)?.first(where: { $0.id == task }) else { return }
                await state.updateTask(shown, in: state.primaryPane)
            }
        }
    }

    func testAMoveRefusedAfterTheRemovalLeavesTheOtherAccountSignedIn() async throws {
        try await removeDuringRequest(D.accountA) { state, _, _ in
            await state.moveTask(T.task("ta2", "Call Sam", position: 1), toParent: nil, after: nil)
            await state.flushPendingMoves()
        }
    }

    func testAListCreatedJustAfterItsAccountIsRemovedIsNotShown() async throws {
        for account in [D.accountB, D.accountA] {
            try await startOver()
            try await removeDuringRequest(account, refusing: false) { state, _, _ in
                await state.createTaskList(title: "Ideas", in: state.primaryPane, accountID: account)
            }
        }
    }

    func testANewListForARemovedAccountIsNotCreated() async throws {
        for (account, isOffline) in [(D.accountB, false), (D.accountA, false), (D.accountB, true), (D.accountA, true)] {
            try await startOver()
            let (_, _, other, otherList) = sides(removing: account)
            let state = isOffline ? await makeOfflineState() : await makeOnlineState()
            await state.removeAccount(account)

            let list = await state.createTaskList(title: "Ideas", in: state.primaryPane, accountID: account)

            XCTAssertNil(list)
            XCTAssertEqual(state.errorMessage, "List not created: its account is signed out.")
            XCTAssertEqual(state.taskLists.map(\.id), [otherList])
            XCTAssertEqual(state.pendingEditCount, 0)
            await goOnline(state)
            let toOther = await other.writes
            XCTAssertEqual(toOther, [])
        }
    }

    /// The iPhone's task screen saves what was typed when it closes.
    func testTextTypedInARemovedAccountsTaskIsNotSavedInAnother() async throws {
        for account in [D.accountB, D.accountA] {
            try await startOver()
            let (removed, list, other, otherList) = sides(removing: account)
            let state = await makeOnlineState()
            let shown = try XCTUnwrap(state.cachedTasks(forListID: list)?.first)
            var typed = shown
            typed.title = "Typed late"
            await state.removeAccount(account)

            state.saveEdit(before: shown, after: typed, listID: list)
            state.saveNewTask(title: "Subtask", parentID: shown.id, listID: list)
            await state.waitForPendingEditSync()

            let writes = await removed.writes + other.writes
            XCTAssertEqual(writes, [])
            XCTAssertEqual(state.pendingEditCount, 0)
            XCTAssertTrue(state.pendingEditConflicts.isEmpty)
            XCTAssertNil(state.cachedTasks(forListID: list))
            XCTAssertEqual(state.taskLists.map(\.id), [otherList])
        }
    }

    func testTextTypedAsASignInExpiresWaitsForThatAccount() async throws {
        for account in [D.accountB, D.accountA] {
            try await startOver()
            let (expired, list, other, otherList) = sides(removing: account)
            let state = await makeOnlineState()
            await state.selectList(list, in: state.primaryPane)
            let shown = try XCTUnwrap(state.cachedTasks(forListID: list)?.first)
            var typed = shown
            typed.title = "Typed late"
            await expired.failWrite(startingWith: "create", with: APIError.unauthorized)
            await state.addTask(title: "Refused", in: state.primaryPane)
            XCTAssertEqual(state.taskLists.map(\.id), [otherList])

            state.saveEdit(before: shown, after: typed, listID: list)
            await state.waitForPendingEditSync()

            let toOther = await other.writes
            XCTAssertEqual(toOther, [])
            XCTAssertEqual(state.unsyncedChangeCount(forAccountID: account), 2)
            XCTAssertTrue(state.pendingEditConflicts.isEmpty)
        }
    }

    func testSyncAndSignOutWaitsForEveryAccount() async throws {
        let state = await makeOfflineState()
        try await rename("ta1", in: "a1", to: "Buy oat milk", state: state)
        try await rename("tb1", in: "b1", to: "Write the report", state: state)

        await state.signOutAfterSync()
        XCTAssertTrue(state.isSignedIn, "waits for the connection")
        await goOnline(state)

        let writesA = await apiA.writes
        let writesB = await apiB.writes
        XCTAssertEqual(writesA, ["update ta1 Buy oat milk"])
        XCTAssertEqual(writesB, ["update tb1 Write the report"])
        XCTAssertFalse(state.isSignedIn)
    }

    func testSigningOutDeletesEveryAccountsSavedData() async throws {
        let state = await makeOfflineState()
        try await rename("ta1", in: "a1", to: "Buy oat milk", state: state)
        try await rename("tb1", in: "b1", to: "Write the report", state: state)
        await state.waitForTaskCacheSave()

        state.signOut()

        XCTAssertTrue(cacheStore.snapshots.isEmpty)
        XCTAssertTrue(editStore.snapshots.isEmpty)
    }

    #if DEBUG
    func testForceOfflineQueuesEditsInEveryAccount() async throws {
        let state = await makeOnlineState()
        state.forcesOffline = true

        try await rename("ta1", in: "a1", to: "Buy oat milk", state: state)
        try await rename("tb1", in: "b1", to: "Write the report", state: state)

        XCTAssertEqual(state.pendingEditCount, 2)
        let writesA = await apiA.writes
        let writesB = await apiB.writes
        XCTAssertTrue(writesA.isEmpty)
        XCTAssertTrue(writesB.isEmpty)
    }
    #endif
}

/// The conflict alert names the account, and removing an account warns about
/// its own unsynced changes.
@MainActor
final class PendingEditAccountPresentationTests: XCTestCase {
    private func conflict() -> PendingEditConflict {
        let before = OfflineEditTestCase.task("t1", "Buy milk")
        var after = before
        after.title = "Buy oat milk"
        return PendingEditConflict(
            edit: PendingEdit(kind: .update(listID: "l1", before: before, after: after)),
            serverTask: nil,
            reason: .changedElsewhere
        )
    }

    func testTheConflictAlertNamesTheAccountWhenGiven() {
        let alert = PendingEditPresentation.conflictAlert(for: conflict(), accountEmail: "second@example.com")
        XCTAssertTrue(alert.informativeText.hasPrefix("Account: second@example.com\n"))
    }

    func testTheConflictAlertIsUnchangedWithoutAnAccount() {
        XCTAssertEqual(
            PendingEditPresentation.conflictAlert(for: conflict(), accountEmail: nil),
            PendingEditPresentation.conflictAlert(for: conflict())
        )
    }

    func testRemovingAnAccountWarnsAboutItsUnsyncedChanges() {
        XCTAssertNil(PendingEditPresentation.removeAccountWarning(unsyncedCount: 0))
        XCTAssertEqual(
            PendingEditPresentation.removeAccountWarning(unsyncedCount: 1),
            "1 change in this account hasn't reached Google Tasks yet and will be deleted from \(PendingEditPresentation.deviceName)."
        )
        XCTAssertEqual(
            PendingEditPresentation.removeAccountWarning(unsyncedCount: 3),
            "3 changes in this account haven't reached Google Tasks yet and will be deleted from \(PendingEditPresentation.deviceName)."
        )
    }
}

/// Per-account task cache files, keyed by account ID; `nil` is the old
/// single file.
final class AccountTaskCacheStoreDouble: TaskCacheStoring, @unchecked Sendable {
    var snapshots: [String?: TaskCacheSnapshot] = [:]

    func load() -> TaskCacheSnapshot? { load(accountID: nil) }
    func save(_ snapshot: TaskCacheSnapshot) { save(snapshot, accountID: nil) }
    func clear() { clear(accountID: nil) }

    func load(accountID: String?) -> TaskCacheSnapshot? { snapshots[accountID] ?? nil }
    func save(_ snapshot: TaskCacheSnapshot, accountID: String?) { snapshots[accountID] = snapshot }
    func clear(accountID: String?) { snapshots.removeValue(forKey: accountID) }
    func clearAll() { snapshots = [:] }
}

/// Per-account queue files, keyed by account ID; `nil` is the old single file.
final class AccountPendingEditStoreDouble: PendingEditStoring, @unchecked Sendable {
    var snapshots: [String?: PendingEditSnapshot] = [:]

    func load() -> PendingEditSnapshot? { load(accountID: nil) }
    func save(_ snapshot: PendingEditSnapshot) { save(snapshot, accountID: nil) }
    func clear() { clear(accountID: nil) }

    func load(accountID: String?) -> PendingEditSnapshot? { snapshots[accountID] ?? nil }
    func save(_ snapshot: PendingEditSnapshot, accountID: String?) { snapshots[accountID] = snapshot }
    func clear(accountID: String?) { snapshots.removeValue(forKey: accountID) }
    func clearAll() { snapshots = [:] }
}
