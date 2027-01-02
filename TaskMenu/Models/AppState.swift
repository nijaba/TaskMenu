import Foundation
import Observation

/// Recomputes local ordering after a drag-and-drop move, mirroring the Google
/// Tasks move API: the moved task lands under `newParentID` (top level when
/// nil) directly after sibling `previousTaskID` (first among siblings when
/// nil). Positions of the destination sibling group are rewritten so
/// `tasksSortedByGooglePosition(_:)` reflects the new order; the source
/// group's relative order is untouched. Returns nil when the move is invalid:
/// unknown task, moving under itself or its own subtree, or a `previousTaskID`
/// that is not a destination sibling.
func tasksReorderedAfterMove(
    _ tasks: [TaskItem],
    movedTaskID: String,
    newParentID: String?,
    previousTaskID: String?
) -> [TaskItem]? {
    guard let movedIndex = tasks.firstIndex(where: { $0.id == movedTaskID }),
          movedTaskID != newParentID,
          movedTaskID != previousTaskID
    else {
        return nil
    }

    if let newParentID {
        guard tasks.contains(where: { $0.id == newParentID }) else { return nil }
        // Walk the destination's ancestor chain to reject moves into the
        // moved task's own subtree (and bail out on malformed parent cycles).
        var visitedIDs: Set<String> = []
        var ancestorID: String? = newParentID
        while let currentID = ancestorID {
            guard currentID != movedTaskID, visitedIDs.insert(currentID).inserted else { return nil }
            ancestorID = tasks.first(where: { $0.id == currentID })?.parent
        }
    }

    var movedTask = tasks[movedIndex]
    movedTask.parent = newParentID

    var siblings = tasksSortedByGooglePosition(
        tasks.filter { $0.parent == newParentID && $0.id != movedTaskID }
    )
    let insertionIndex: Int
    if let previousTaskID {
        guard let previousIndex = siblings.firstIndex(where: { $0.id == previousTaskID }) else { return nil }
        insertionIndex = previousIndex + 1
    } else {
        insertionIndex = 0
    }
    siblings.insert(movedTask, at: insertionIndex)

    var updatedTasksByID: [String: TaskItem] = [:]
    for (index, sibling) in siblings.enumerated() {
        var updated = sibling
        updated.position = String(format: "%020d", index)
        updatedTasksByID[updated.id] = updated
    }
    return tasks.map { updatedTasksByID[$0.id] ?? $0 }
}

/// Adds a task the Tasks API just created to the local list where the API
/// stores a task inserted without `previous`: first among its siblings, at
/// the top level or under `task.parent`. The sibling group's positions are
/// rewritten the way `tasksReorderedAfterMove(_:movedTaskID:newParentID:previousTaskID:)`
/// does after a move, so the order does not hinge on comparing the created
/// task's server position against stale sibling positions the server may
/// have renumbered since. A task whose parent is missing from the list is
/// appended as is.
func tasksWithCreatedTask(_ task: TaskItem, in tasks: [TaskItem]) -> [TaskItem] {
    var updatedTasks = tasks.filter { $0.id != task.id }

    if let parentID = task.parent {
        guard let parentIndex = updatedTasks.firstIndex(where: { $0.id == parentID }) else {
            updatedTasks.append(task)
            return updatedTasks
        }
        // Keep the array grouped as the server lists it: parent, then its
        // subtasks. Sorting is by position, so this only decides tie-breaks.
        let insertIndex = updatedTasks.indices
            .suffix(from: parentIndex + 1)
            .first(where: { updatedTasks[$0].parent != parentID }) ?? updatedTasks.endIndex
        updatedTasks.insert(task, at: insertIndex)
    } else {
        updatedTasks.insert(task, at: 0)
    }

    return tasksReorderedAfterMove(
        updatedTasks,
        movedTaskID: task.id,
        newParentID: task.parent,
        previousTaskID: nil
    ) ?? updatedTasks
}

/// The task's id plus the ids of all of its descendants, walking the parent
/// relation transitively so nested subtasks are included. The task's own id
/// comes first; the rest follow in breadth-first order.
func taskIDsIncludingDescendants(of taskID: String, in tasks: [TaskItem]) -> [String] {
    var collectedIDs = [taskID]
    var collectedIDSet: Set<String> = [taskID]
    var frontierIDs: Set<String> = [taskID]
    while !frontierIDs.isEmpty {
        let childIDs = tasks
            .filter { task in
                guard let parent = task.parent else { return false }
                return frontierIDs.contains(parent) && !collectedIDSet.contains(task.id)
            }
            .map(\.id)
        collectedIDs.append(contentsOf: childIDs)
        collectedIDSet.formUnion(childIDs)
        frontierIDs = Set(childIDs)
    }
    return collectedIDs
}

/// Files a task tree that arrived from another list into `tasks`: the root
/// (`rootTaskID`) becomes the first top-level task and the destination's
/// root positions are rewritten the way `tasksReorderedAfterMove` does; the
/// tree's subtasks keep their own positions and parent. Any stale copies of
/// the moved tasks already in `tasks` are replaced. Mirrors what
/// `tasks.move` with `destinationTasklist` and no `parent`/`previous` does.
func tasksInsertingMovedTaskTree(_ movedTasks: [TaskItem], rootTaskID: String, into tasks: [TaskItem]) -> [TaskItem] {
    let movedIDs = Set(movedTasks.map(\.id))
    var updatedTasks = tasks.filter { !movedIDs.contains($0.id) }
    updatedTasks.insert(contentsOf: movedTasks, at: 0)
    return tasksReorderedAfterMove(
        updatedTasks,
        movedTaskID: rootTaskID,
        newParentID: nil,
        previousTaskID: nil
    ) ?? updatedTasks
}

/// The in-memory equivalent of `tasks.move` with `destinationTasklist`, shared
/// by the demo and testing-window fakes: the task tree rooted at `taskID`
/// leaves `sourceTasks` and lands first among `destinationTasks`' roots, then
/// an optional `parentId`/`previousTaskId` places it inside the destination.
/// Returns the updated source, destination, and moved task, or nil when the
/// task is missing or the placement is invalid.
func tasksMovingTaskTree(
    _ taskID: String,
    from sourceTasks: [TaskItem],
    to destinationTasks: [TaskItem],
    parentId: String?,
    previousTaskId: String?
) -> (source: [TaskItem], destination: [TaskItem], movedTask: TaskItem)? {
    let movedIDs = Set(taskIDsIncludingDescendants(of: taskID, in: sourceTasks))
    let movedTasks = sourceTasks.filter { movedIDs.contains($0.id) }
    guard movedTasks.contains(where: { $0.id == taskID }) else { return nil }
    var destination = tasksInsertingMovedTaskTree(movedTasks, rootTaskID: taskID, into: destinationTasks)
    if parentId != nil || previousTaskId != nil {
        guard let reordered = tasksReorderedAfterMove(
            destination,
            movedTaskID: taskID,
            newParentID: parentId,
            previousTaskID: previousTaskId
        ) else { return nil }
        destination = reordered
    }
    guard let movedTask = destination.first(where: { $0.id == taskID }) else { return nil }
    return (sourceTasks.filter { !movedIDs.contains($0.id) }, destination, movedTask)
}

/// How saving an edited task ended.
enum TaskSaveOutcome: Sendable, Equatable {
    case saved
    case failed
    /// Google rejected the save that set a deadline: as it does on repeating
    /// tasks, or over another field. `errorMessage` says which. The editor
    /// stays open so the edits aren't lost.
    case deadlineRefused
}

@MainActor
@Observable
final class AppState {
    var isSignedIn = false
    var isLoading = false
    var errorMessage: String?
    /// Questions the popover asks over its content, one at a time.
    let alerts = AlertService()
    var googleAccountProfile: GoogleAccountProfile?
    /// Whether the app is running on sample data instead of a Google account.
    /// `authService` is untouched in demo mode, so `isSignedIn` is true here
    /// without any token existing.
    private(set) var isDemoMode = false

    /// Every account's lists; the settings lists too, last of their
    /// account's, while this device shows them (`SettingsSync.showsList`).
    var taskLists: [TaskList] = []
    /// `taskLists` without the settings lists, which views, counts,
    /// reminders, widgets and choices of a list leave out.
    var ordinaryLists: [TaskList] {
        settingsSync.showsList ? taskLists.filter { !settingsSync.isSettingsList($0.id) } : taskLists
    }
    /// Shares settings between devices through a hidden Google Tasks list.
    let settingsSync: SettingsSync
    var hasCompletedInitialTaskLoad = false
    /// When the lists and tasks on screen came from the saved task cache
    /// (`TaskCacheStoring`) at launch: the time that snapshot was saved.
    /// Cleared once `loadTaskLists()` gets the account's lists from Google,
    /// so it is non-nil exactly while the app shows saved rather than fetched
    /// data. While it is set, `bootstrapSignedInState()` and
    /// `refreshForMenuPresentation()` still load from Google.
    private(set) var savedTasksDate: Date?
    /// When a list on screen last came back from Google; nil until the first
    /// load lands and after signing out. The iOS app's "Updated" line.
    private(set) var tasksUpdatedDate: Date?

    /// Restored lists whose tasks have not been fetched from Google since the
    /// launch restored them. Their tasks may be days old, so a change to them
    /// is never sent straight to Google, even after `loadTaskLists()` has
    /// fetched the lists themselves: a change sent from the saved copy (a
    /// toggle PATCHes the whole task) would overwrite newer edits made
    /// elsewhere. It goes through the offline edit queue instead, whose
    /// replay checks Google's copy first (`shouldQueueEdit(to:)`). Renaming
    /// and deleting such a list wait for its fetch (`canManageTaskList(_:)`).
    private(set) var savedOnlyListIDs: Set<String> = []
    /// When each list's tasks were last fetched from Google, saved with them
    /// so a list that isn't fetched again keeps its own time.
    private var taskSavedAtByListID: [String: Date] = [:]
    /// The message `updateTask(_:changesDeadline:in:)` last put in
    /// `errorMessage` for a refused deadline, and the pane whose editor it is
    /// about; see `clearDeadlineRefusal(in:)`.
    private var shownDeadlineRefusal: (message: String, pane: TaskListPane)?

    // MARK: Offline edit queue

    /// Edits made while Google could not be reached, oldest first. Applied on
    /// screen already; `syncPendingEdits()` sends them.
    private(set) var pendingEdits = PendingEditQueue()
    /// Queued edits the last replay did not apply, waiting for the user to
    /// keep theirs or Google's (`resolveConflict(_:keepingMine:)`).
    private(set) var pendingEditConflicts: [PendingEditConflict] = [] {
        didSet {
            if pendingEditConflicts.isEmpty, errorMessage == Self.signOutStoppedByConflictsMessage {
                errorMessage = nil
            }
        }
    }
    /// Saved edits, of an expired session or the last launch, that may belong
    /// to another account than the one signed in now (`claimKeptEdits()`). Neither sent nor
    /// counted, but saved with this account's own.
    @ObservationIgnored private var keptEdits: [PendingEditSnapshot] = []
    /// This session's queue is in the single file, which has no account ID.
    @ObservationIgnored private var wroteSingleQueueFile = false
    /// Unsent edits of another account than the one signing in or signed in
    /// now. The popover asks what to do with them; until then they stay.
    private(set) var otherAccountEdits: OtherAccountEdits?
    /// The account whose sign-in waits for that answer. Not signed in yet.
    @ObservationIgnored private var heldSignIn: GoogleAccountProfile?
    /// Progress of the replay in flight; nil while none runs.
    private(set) var pendingEditSyncProgress: PendingEditSyncProgress?
    /// Whether the app currently treats Google as unreachable: the network
    /// path is unusable, or the last request failed with a network error.
    var isOffline: Bool { !isNetworkPathSatisfied || lastRequestFailedOffline }
    /// What the network monitor last reported; true without a monitor.
    private var isNetworkPathSatisfied = true

    /// What the system network monitor last reported, before the Debug
    /// switch below is applied.
    private var isSystemPathSatisfied = true

    #if DEBUG
    /// Debug builds' "Force Offline" switch: the network path counts as down
    /// while the Mac stays online, so offline mode can be tried on a real
    /// account. Turning it off acts like the path returning. Not saved: off
    /// at each launch.
    var forcesOffline = false {
        didSet {
            guard forcesOffline != oldValue else { return }
            networkPathChanged(isSatisfied: isSystemPathSatisfied)
            // Nothing was fetched while it was on: fetch now, as a launch
            // with a connection would.
            if !forcesOffline, isNetworkPathSatisfied, isSignedIn, !isDemoMode {
                Task { [weak self] in
                    await self?.loadTaskLists()
                }
            }
        }
    }

    /// Debug builds' `--force-offline` launch argument: Force Offline is on
    /// from the start, so a launch with no connection can be tried with the
    /// Mac online.
    static func forcesOfflineAtLaunch(arguments: [String]) -> Bool {
        arguments.contains("--force-offline")
    }
    #endif

    private var isPathForcedDown: Bool {
        #if DEBUG
        forcesOffline
        #else
        false
        #endif
    }
    /// Set by a request that failed with a network error, cleared by the
    /// next replay that gets through and by a path change.
    private var lastRequestFailedOffline = false
    /// The replay in flight. It clears itself when done, so a sign-out
    /// during it still lets `waitForPendingEditSync()` await its end.
    private var pendingEditSyncTask: Task<Void, Never>?
    private var pendingEditSyncTaskID = 0
    /// Bumped by every sign-out, so a replay outliving its session stops.
    private var sessionGeneration = 0

    var pendingEditCount: Int { pendingEdits.count }

    /// How many tasks and lists have changes waiting. A new task can wait as
    /// several edits, but is one change to whoever added it.
    var pendingItemCount: Int { Set(pendingEdits.edits.map { $0.taskID ?? $0.id.uuidString }).count }

    /// What "Sync and Sign Out" (or "Sync and Disconnect") is waiting to do
    /// once the queue has reached Google. Nil when no sign-out is pending.
    enum PendingSignOut: Equatable, Sendable {
        case signOut
        case disconnect
    }

    private(set) var pendingSignOut: PendingSignOut?

    /// Google is being asked to revoke TaskMenu's access. Nothing can be
    /// edited meanwhile: the change could no longer be sent.
    private(set) var isDisconnecting = false

    /// Queued edits, and moves and direct requests that Google has not
    /// confirmed: what "Sync and Sign Out" sends or waits for first.
    var unsentChangeCount: Int {
        pendingEdits.count + queuedMoves.count + (pendingMoveBurst == nil ? 0 : 1)
            + unansweredRequests.values.reduce(0) { $0 + max(1, $1.edits.count) }
    }

    /// Unsent changes plus unresolved conflicts: what a sign-out would lose.
    var unsyncedChangeCount: Int { unsentChangeCount + pendingEditConflicts.count }

    /// One account's queued edits plus unresolved conflicts: what removing
    /// that account would lose.
    func unsyncedChangeCount(forAccountID accountID: String) -> Int {
        let edits = pendingEdits.edits.filter { session(for: $0)?.accountID == accountID }
        let conflicts = pendingEditConflicts.filter { session(for: $0.edit)?.accountID == accountID }
        return edits.count + conflicts.count
    }

    /// The account a conflict belongs to, for the Review alert; nil with a
    /// single account.
    func accountEmail(for conflict: PendingEditConflict) -> String? {
        guard isMultiAccount else { return nil }
        return session(for: conflict.edit)?.email
    }

    /// Whether signing out must ask first, because unsynced changes would be lost.
    var requiresSignOutConfirmation: Bool { !isDemoMode && unsyncedChangeCount > 0 }

    /// The one status line under the list (offline, waiting, syncing,
    /// conflicts, just synced); nil when there is nothing to say.
    func statusLine() -> PendingEditPresentation.StatusLine? {
        guard isSignedIn, !isDemoMode else { return nil }
        return PendingEditPresentation.statusLine(
            isOffline: isOffline,
            savedAt: shownSavedTasksDate,
            now: currentDate(),
            queuedCount: pendingEdits.count,
            progress: pendingEditSyncProgress,
            conflictCount: pendingEditConflicts.count,
            isSigningOut: pendingSignOut != nil,
            justSynced: showsSyncedConfirmation
        )
    }

    /// When the tasks on screen were saved, while they are a saved copy: the
    /// lists are, or they were fetched but this list's tasks not. A list not
    /// fetched since an earlier launch is older than the rest, so its own
    /// time comes first.
    private var shownSavedTasksDate: Date? {
        let listID = primaryPane.selectedViewID == nil ? primaryPane.selectedListId : nil
        guard savedTasksDate != nil || listID.map({ savedOnlyListIDs.contains($0) }) == true else { return nil }
        return listID.flatMap { taskSavedAtByListID[$0] } ?? savedTasksDate
    }

    /// How long "All changes synced" stays after the queue empties.
    var syncedConfirmationDuration: Duration = .seconds(3)
    /// True for `syncedConfirmationDuration` after a sync sends the last
    /// queued change with no conflict left.
    private(set) var showsSyncedConfirmation = false
    private var syncedConfirmationTask: Task<Void, Never>?

    private func showSyncedConfirmation() {
        syncedConfirmationTask?.cancel()
        showsSyncedConfirmation = true
        let duration = syncedConfirmationDuration
        syncedConfirmationTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.showsSyncedConfirmation = false
        }
    }

    /// Whether edits go to the queue rather than straight to Google: offline,
    /// or earlier edits still waiting, so they reach Google in order.
    private var shouldQueueEdits: Bool {
        isSignedIn && !isDemoMode && (isOffline || !pendingEdits.isEmpty || pendingEditSyncTask != nil)
    }

    /// Whether an edit to `listID` goes to the queue: as `shouldQueueEdits`,
    /// or the list still shows its saved copy (`savedOnlyListIDs`), so the
    /// replay checks Google's copy before anything is written over it.
    private func shouldQueueEdit(to listID: String) -> Bool {
        shouldQueueEdits
            || (isSignedIn && !isDemoMode && (savedOnlyListIDs.contains(listID) || staleListIDs.contains(listID)))
    }

    /// Lists not fetched since the connection came back: like a saved copy,
    /// another device may have changed them meanwhile.
    @ObservationIgnored private var staleListIDs: Set<String> = []

    /// As `shouldQueueEdit(to:)`, and also while an earlier request for one
    /// of `taskIDs` has no answer yet: overlapping requests could reach
    /// Google out of order, or the older one fail after the newer one.
    private func shouldQueueEdit(to listID: String, changing taskIDs: [String]) -> Bool {
        shouldQueueEdit(to: listID)
            || (isSignedIn && !isDemoMode && unansweredRequests.values.contains { !$0.taskIDs.isDisjoint(with: taskIDs) })
    }

    /// Whether `error` signs the user out (`handleError(_:)`).
    private static func endsSession(_ error: Error) -> Bool {
        switch error as? APIError {
        case .unauthorized, .insufficientScope: true
        default: false
        }
    }

    /// Whether a failed request may be turned into a queued edit.
    private func canQueue(after error: Error) -> Bool {
        isSignedIn && !isDemoMode && (Self.isNetworkError(error) || Self.isAppNotRecognized(error))
    }

    /// A copy of the app built with a wrong client ID: nothing reaches
    /// Google, and edits wait for a properly built one.
    private static func isAppNotRecognized(_ error: Error) -> Bool {
        if case APIError.appNotRecognized = error { return true }
        return false
    }

    private static func isNetworkError(_ error: Error) -> Bool {
        if case APIError.networkError = error { return true }
        return error is URLError
    }

    /// The pane the popover always shows. Every single-pane accessor and
    /// mutation on `AppState` (`selectedListId`, `tasks`, `addTask(title:)`,
    /// …) forwards here.
    let primaryPane = TaskListPane(id: .primary)
    /// The right-hand pane, rendered only while `sideBySideListsEnabled`. It
    /// keeps its selection in memory while hidden and is re-seeded from the
    /// cache when shown again.
    let secondaryPane = TaskListPane(id: .secondary)

    /// The extra list panes of a popover with panes, made on first use and
    /// restored from defaults like the two above.
    @ObservationIgnored private var windowOnlyPanes: [TaskListPaneID: TaskListPane] = [:]

    /// Panes that show tasks somewhere: the popover's (the primary alone, or
    /// both while the side-by-side layout is on) and every list pane of the
    /// pane layout. Loads, refreshes and commits reach these.
    var visiblePanes: [TaskListPane] {
        var panes = sideBySideListsEnabled && hasRoomForSecondaryPane ? [primaryPane, secondaryPane] : [primaryPane]
        for pane in windowListPanes where !panes.contains(where: { $0 === pane }) {
            panes.append(pane)
        }
        return panes
    }

    /// Every pane made so far, shown or not.
    var allPanes: [TaskListPane] {
        [primaryPane, secondaryPane] + windowOnlyPanes.keys.sorted { $0.rawValue < $1.rawValue }.compactMap { windowOnlyPanes[$0] }
    }

    /// The list pane with this id: the primary, the secondary, or an extra
    /// pane (made, and restored from defaults, the first time it is asked for).
    func listPane(for id: TaskListPaneID) -> TaskListPane {
        if id == .primary { return primaryPane }
        if id == .secondary { return secondaryPane }
        if let pane = windowOnlyPanes[id] { return pane }
        let pane = TaskListPane(id: id)
        Self.restorePaneState(pane, from: userDefaults)
        // A view opens with its own filter.
        pane.searchText = savedView(in: pane)?.searchText ?? ""
        windowOnlyPanes[id] = pane
        return pane
    }

    /// The pane layout's list panes, in layout order.
    var windowListPanes: [TaskListPane] {
        windowPaneLayout.listLeaves.map { listPane(for: $0.paneID) }
    }

    /// The popover's panes while `popoverShowsPanes`: splits, roles and shares. Persisted.
    /// Change it through the `AppState+WindowPanes` methods, which keep its
    /// rules and give new list panes a list.
    var windowPaneLayout: WindowPaneLayout {
        didSet {
            guard windowPaneLayout != oldValue else { return }
            if let data = try? JSONEncoder().encode(windowPaneLayout) {
                userDefaults.set(data, forKey: Constants.UserDefaults.windowPaneLayoutKey)
            }
            if windowPaneLayout.leaf(activeWindowListPaneID)?.role != .list,
               let first = windowPaneLayout.listLeaves.first {
                activeWindowListPaneID = first.paneID
            }
        }
    }

    /// The window's list pane used last: the editor pane edits its
    /// selection, and a window too small for every pane shows only it.
    var activeWindowListPaneID: TaskListPaneID = .primary

    /// Gives a window list pane a list when it has none (or its list is
    /// gone): the one after `previousListID`'s, like the secondary pane.
    /// Shows its cached tasks and starts a refresh.
    func seedWindowListPane(_ pane: TaskListPane, after previousListID: String?, refreshing: Bool = true) {
        guard isSignedIn, !taskLists.isEmpty, pane.selectedViewID == nil else { return }
        if let id = pane.selectedListId, taskLists.contains(where: { $0.id == id }) { return }
        setSelectedList(TaskListPane.defaultSecondaryListID(in: ordinaryLists, after: previousListID), in: pane)
        if let listId = pane.selectedListId {
            showCachedTasks(of: listId, in: pane)
            if refreshing {
                Task { [weak self] in await self?.refreshTasks(in: pane) }
            }
        } else {
            pane.tasks = []
        }
    }

    /// A closed window pane's stored list, sort and filter go with it.
    func forgetWindowPane(_ id: TaskListPaneID) {
        guard id != .primary, id != .secondary else { return }
        windowOnlyPanes[id] = nil
        for key in [Self.sortOrderKey(for: id), Self.sortReversedKey(for: id), Self.selectedListIdKey(for: id)] {
            userDefaults.removeObject(forKey: key)
        }
    }

    private static func loadWindowPaneLayout(
        from userDefaults: UserDefaults,
        sideBySide: Bool,
        editorFraction: Double
    ) -> WindowPaneLayout {
        if let data = userDefaults.data(forKey: Constants.UserDefaults.windowPaneLayoutKey),
           let layout = try? JSONDecoder().decode(WindowPaneLayout.self, from: data),
           layout.isValid {
            return layout
        }
        // First launch with panes: the layout the window had before them.
        return .initial(sideBySide: sideBySide, editorFraction: editorFraction)
    }

    /// Reads a pane's sort and list from defaults. Static so `init` can use it.
    private static func restorePaneState(_ pane: TaskListPane, from userDefaults: UserDefaults) {
        // An unknown stored value falls back to the default rather than crashing.
        pane.sortOrder = userDefaults.string(forKey: sortOrderKey(for: pane.id))
            .flatMap(TaskSortOrder.init(rawValue:)) ?? .myOrder
        pane.isSortReversed = userDefaults.bool(forKey: sortReversedKey(for: pane.id))
        // Restored, not selected: `loadTaskLists` drops the id if the list
        // is gone by the time the account's lists come back.
        let stored = userDefaults.string(forKey: selectedListIdKey(for: pane.id))
        if let stored, stored.hasPrefix(viewSelectionPrefix) {
            pane.selectedViewID = UUID(uuidString: String(stored.dropFirst(viewSelectionPrefix.count)))
        } else {
            pane.selectedListId = stored.map { parsePersistedListSelection($0).listID }
        }
    }

    /// Keep on Top of the separate window TaskMenu had. Nothing reads it any
    /// more; it is kept so that settings shared with an older version, or
    /// exported from one, keep their line.
    var windowKeepsOnTop: Bool {
        didSet {
            userDefaults.set(windowKeepsOnTop, forKey: Constants.UserDefaults.windowKeepsOnTopKey)
        }
    }

    /// Share of the popover's width the editor beside the list takes in a
    /// wide one, set by dragging the divider. Persisted; half by default.
    /// The view clamps it so neither side gets too narrow.
    var windowEditorFraction: Double {
        didSet {
            userDefaults.set(windowEditorFraction, forKey: Constants.UserDefaults.windowEditorFractionKey)
        }
    }

    /// Text size of the task rows and editors, as a scale of the normal size
    /// (one of `WindowTextScale.steps`). Persisted.
    var windowTextScale: Double {
        didSet {
            userDefaults.set(windowTextScale, forKey: Constants.UserDefaults.windowTextScaleKey)
        }
    }

    var canIncreaseWindowTextSize: Bool { WindowTextScale.bigger(than: windowTextScale) != nil }
    var canDecreaseWindowTextSize: Bool { WindowTextScale.smaller(than: windowTextScale) != nil }
    var isWindowTextSizeDefault: Bool { windowTextScale == WindowTextScale.defaultScale }

    /// ⌘+: one step bigger; nothing at the largest size.
    func increaseWindowTextSize() {
        guard let next = WindowTextScale.bigger(than: windowTextScale) else { return }
        windowTextScale = next
    }

    /// ⌘−: one step smaller; nothing at the smallest size.
    func decreaseWindowTextSize() {
        guard let next = WindowTextScale.smaller(than: windowTextScale) else { return }
        windowTextScale = next
    }

    /// ⌘0: back to the normal size.
    func resetWindowTextSize() {
        guard !isWindowTextSizeDefault else { return }
        windowTextScale = WindowTextScale.defaultScale
    }

    /// The global shortcut that opens and closes the popover; nil when the user cleared it.
    /// Persisted; ⌥⇧⌘T until the user picks another.
    private(set) var globalShortcut: GlobalShortcut?
    /// Why the last change (or the launch registration) was refused, shown
    /// under the Settings row; the previous shortcut stays in effect.
    /// Cleared by the next success.
    private(set) var globalShortcutRefusal: GlobalShortcutRefusal?
    /// Another app holds the shortcut.
    var isGlobalShortcutUnavailable: Bool { globalShortcutRefusal == .unavailable }
    /// Non-nil once the app has asked for the shortcut to be live. Tests and
    /// `--testing-window` never activate it, so they only store the setting.
    private var globalShortcutHandler: (@MainActor () -> Void)?

    /// Registers the saved shortcut so a press runs `onPress`. Called once at
    /// launch by the menu bar app.
    func activateGlobalShortcut(onPress: @escaping @MainActor () -> Void) {
        globalShortcutHandler = onPress
        guard let globalShortcut else { return }
        globalShortcutRefusal = globalHotKeys.register(globalShortcut, onPress: onPress) ? nil : .unavailable
    }

    /// Changes the shortcut from Settings. nil clears it. A combination
    /// without Command, Option or Control is ignored; one macOS uses itself,
    /// or one another app holds, leaves the previous shortcut in place and
    /// sets `globalShortcutRefusal`.
    func setGlobalShortcut(_ shortcut: GlobalShortcut?) {
        guard let shortcut else {
            if globalShortcutHandler != nil {
                globalHotKeys.unregister()
            }
            globalShortcut = nil
            globalShortcutRefusal = nil
            saveGlobalShortcut()
            return
        }
        guard shortcut.hasRequiredModifier else { return }
        guard !systemShortcuts.isReservedBySystem(shortcut) else {
            globalShortcutRefusal = .usedByMacOS
            return
        }
        if let handler = globalShortcutHandler {
            guard globalHotKeys.register(shortcut, onPress: handler) else {
                globalShortcutRefusal = .unavailable
                return
            }
        }
        globalShortcut = shortcut
        globalShortcutRefusal = nil
        saveGlobalShortcut()
    }

    private func saveGlobalShortcut() {
        guard let data = GlobalShortcut.storedData(globalShortcut) else { return }
        userDefaults.set(data, forKey: Constants.UserDefaults.globalShortcutKey)
    }

    private static func loadGlobalShortcut(from userDefaults: UserDefaults) -> GlobalShortcut? {
        GlobalShortcut.load(from: userDefaults)
    }

    /// The pin in the popover's header: a pinned popover stays open under its
    /// icon when something else is clicked. Persisted; off by default.
    var isPopoverPinned: Bool {
        didSet {
            userDefaults.set(isPopoverPinned, forKey: Constants.UserDefaults.popoverPinnedKey)
        }
    }

    /// Whether a popover the shortcut opens stays open when something else is
    /// clicked, as if pinned. Persisted; off by default.
    var shortcutKeepsPopoverOpen: Bool {
        didSet {
            userDefaults.set(shortcutKeepsPopoverOpen, forKey: Constants.UserDefaults.shortcutKeepsPopoverOpenKey)
        }
    }

    /// The shortcut opened the popover and `shortcutKeepsPopoverOpen` is on:
    /// it is as if pinned until it closes. Never saved.
    var isPopoverHeldOpen = false

    /// What the header's pin shows.
    var popoverStaysOpen: Bool { isPopoverPinned || isPopoverHeldOpen }

    /// The header's pin was pressed. Turning it off in a popover that is only
    /// held open leaves the saved pin as it is.
    func togglePopoverPin() {
        if popoverStaysOpen {
            isPopoverHeldOpen = false
            if isPopoverPinned { isPopoverPinned = false }
        } else {
            isPopoverPinned = true
        }
    }

    /// Uses a solid popover surface for easier reading over other windows.
    var reduceTransparency: Bool {
        didSet {
            userDefaults.set(reduceTransparency, forKey: Constants.UserDefaults.reduceTransparencyKey)
        }
    }

    /// Grey notes preview under task titles in the list. Persisted; on by
    /// default.
    var notesPreviewEnabled: Bool {
        didSet {
            userDefaults.set(notesPreviewEnabled, forKey: Constants.UserDefaults.notesPreviewEnabledKey)
        }
    }

    /// Notes formatted as Markdown (#42): a View mode in the editor and
    /// marker-free list previews. Display only; notes are saved as typed.
    /// Persisted; on by default.
    var markdownNotesEnabled: Bool {
        didSet {
            userDefaults.set(markdownNotesEnabled, forKey: Constants.UserDefaults.markdownNotesEnabledKey)
        }
    }

    /// Two-pane popover preference. Persisted; off by default. Turning it on
    /// while signed in gives the secondary pane a list and loads it; turning
    /// it off tears nothing down, so the secondary remembers its selection.
    var sideBySideListsEnabled: Bool {
        didSet {
            userDefaults.set(sideBySideListsEnabled, forKey: Constants.UserDefaults.sideBySideListsEnabledKey)
            if sideBySideListsEnabled, !oldValue, hasRoomForSecondaryPane { secondaryPaneAppeared() }
        }
    }

    /// False on iPhone and iPad, which show one list: a second one is then not
    /// fetched, whatever `sideBySideListsEnabled` says. True on the Mac.
    var hasRoomForSecondaryPane = true {
        didSet {
            if hasRoomForSecondaryPane, !oldValue, sideBySideListsEnabled { secondaryPaneAppeared() }
        }
    }

    private func secondaryPaneAppeared() {
        guard isSignedIn else { return }
        ensureSecondaryPaneSelection()
        if let listId = secondaryPane.selectedListId {
            // The pane may have gone stale while hidden (it is not a
            // commit target then); the cache is current.
            showCachedTasks(of: listId, in: secondaryPane)
        } else if secondaryPane.selectedViewID != nil {
            rebuildView(in: secondaryPane)
        }
        let secondaryPane = secondaryPane
        Task { [weak self] in
            await self?.refreshTasks(in: secondaryPane)
        }
    }

    /// The popover shows panes (`windowPaneLayout`) instead of
    /// one list or two. Persisted; off until the user picks Show Panes.
    var popoverShowsPanes: Bool {
        didSet {
            userDefaults.set(popoverShowsPanes, forKey: Constants.UserDefaults.popoverShowsPanesKey)
        }
    }

    /// Whether the popover was dragged to another size than its usual one,
    /// with one list, two or panes; `resetPopoverSizes()` undoes them all.
    private(set) var hasCustomPopoverSize: Bool

    #if os(macOS) || os(Linux)
    /// The size the popover was dragged to: a width of its own for one list
    /// and for two side by side, and one height for both. nil at its usual
    /// size. The popover fits it to the screen.
    func popoverSize(sideBySide: Bool) -> CGSize? {
        if let size = storedPopoverSize(sideBySide: sideBySide) { return size }
        guard let height = storedPopoverSize(sideBySide: !sideBySide)?.height else { return nil }
        let usual = TaskMenuMetrics.minimumPopoverSize(sideBySide: sideBySide)
        return height == usual.height ? nil : CGSize(width: usual.width, height: height)
    }

    /// The other layout takes the height and keeps its width.
    func setPopoverSize(_ size: CGSize, sideBySide: Bool) {
        let otherWidth = storedPopoverSize(sideBySide: !sideBySide)?.width
            ?? TaskMenuMetrics.minimumPopoverSize(sideBySide: !sideBySide).width
        storePopoverSize(size, sideBySide: sideBySide)
        storePopoverSize(CGSize(width: otherWidth, height: size.height), sideBySide: !sideBySide)
        updateHasCustomPopoverSize()
    }

    /// The size the popover was dragged to with panes: a height of its own
    /// too, for stacked lists. Panes that don't fit in it are hidden. Until it
    /// is dragged, the popover has the size its panes need.
    var popoverPanesSize: CGSize? { storedPopoverSize(forKey: Constants.UserDefaults.popoverPanesSizeKey) }

    func setPopoverPanesSize(_ size: CGSize) {
        userDefaults.set([Double(size.width), Double(size.height)], forKey: Constants.UserDefaults.popoverPanesSizeKey)
        updateHasCustomPopoverSize()
    }

    private func updateHasCustomPopoverSize() {
        hasCustomPopoverSize = popoverPanesSize != nil
            || [false, true].contains { storedPopoverSize(sideBySide: $0) != nil }
    }

    func resetPopoverSizes() {
        for sideBySide in [false, true] {
            userDefaults.removeObject(forKey: Self.popoverSizeKey(sideBySide: sideBySide))
        }
        userDefaults.removeObject(forKey: Constants.UserDefaults.popoverPanesSizeKey)
        hasCustomPopoverSize = false
    }

    private func storedPopoverSize(sideBySide: Bool) -> CGSize? {
        storedPopoverSize(forKey: Self.popoverSizeKey(sideBySide: sideBySide))
    }

    private func storedPopoverSize(forKey key: String) -> CGSize? {
        guard let sides = userDefaults.array(forKey: key) as? [Double],
              sides.count == 2, sides.allSatisfy({ $0.isFinite && $0 > 0 })
        else { return nil }
        return CGSize(width: sides[0], height: sides[1])
    }

    /// The usual size is stored as nothing.
    private func storePopoverSize(_ size: CGSize, sideBySide: Bool) {
        let key = Self.popoverSizeKey(sideBySide: sideBySide)
        if size == TaskMenuMetrics.minimumPopoverSize(sideBySide: sideBySide) {
            userDefaults.removeObject(forKey: key)
        } else {
            userDefaults.set([Double(size.width), Double(size.height)], forKey: key)
        }
    }
    #endif

    private static func popoverSizeKey(sideBySide: Bool) -> String {
        sideBySide ? Constants.UserDefaults.sideBySidePopoverSizeKey : Constants.UserDefaults.popoverSizeKey
    }

    // MARK: Saved combined views

    /// Saved views, in the order they were made. Settings only: the tasks
    /// they show come from each list's cache, and every change goes to the
    /// task's own list and account.
    private(set) var savedViews: [SavedView] = []

    /// Fixed views as the settings list changed them. Apart from the saved
    /// ones, which people make, edit and delete in the app.
    private(set) var changedFixedViews: [SavedView] = []

    /// A fixed view or a saved one.
    func view(withID id: UUID) -> SavedView? {
        guard let fixed = FixedView(id: id) else { return savedViews.first { $0.id == id } }
        // The demo has none of the lists a changed one may name.
        let changed = isDemoMode ? nil : changedFixedViews.first { $0.id == id }
        return changed ?? SettingsDefaults.view(withID: id) ?? fixed.view
    }

    /// A fixed view as it is now.
    func view(_ fixed: FixedView) -> SavedView { view(withID: fixed.id) ?? fixed.view }

    /// The fixed view `pane` shows, if it shows one.
    func fixedView(in pane: TaskListPane) -> FixedView? {
        pane.selectedViewID.flatMap(FixedView.init(id:))
    }

    /// The fixed view `pane` shows under its headings; nil also for one that
    /// was changed so that they no longer fit.
    func viewWithHeadings(in pane: TaskListPane) -> FixedView? {
        guard let view = savedView(in: pane), let fixed = FixedView(id: view.id), fixed.keepsHeadings(in: view)
        else { return nil }
        return fixed
    }

    /// The list picked for tasks added in a fixed view, see `newTaskList`.
    private(set) var newTaskListID: String?

    /// Where a task added in a fixed view goes: the picked list, else the
    /// default account's default list.
    var newTaskList: TaskList? {
        ordinaryLists.first { $0.id == newTaskListID }
            ?? taskLists.first { $0.accountID == defaultAccountID }
            ?? taskLists.first
    }

    /// Nil goes back to the default account's default list.
    func setNewTaskList(_ listID: String?) {
        newTaskListID = listID
        // An ID from before Google has the list is not kept: it changes.
        guard !isDemoMode, listID.map(PendingEditQueue.isTemporaryID) != true else { return }
        userDefaults.set(listID, forKey: Constants.UserDefaults.newTaskListIDKey)
    }

    /// The start of today. What names or counts days reads it, so that it is
    /// drawn again when the day changes, even if no task did.
    private(set) var shownDay = Calendar.current.startOfDay(for: Date())

    /// The day changed: Today and the overdue tasks are others now.
    func updateViewsForNewDay() {
        let today = Calendar.current.startOfDay(for: Date())
        if shownDay != today { shownDay = today }
        for pane in visiblePanes where pane.selectedViewID != nil { rebuildView(in: pane) }
    }

    /// Adds `view`, or replaces the saved view with its ID, and saves. Panes
    /// showing it update at once.
    func saveView(_ view: SavedView) {
        var view = view
        // One of its lists may have reached Google while it was edited.
        view.replaceListIDs(syncedListIDs)
        if FixedView(id: view.id) != nil {
            // Written by hand in the settings list.
            changedFixedViews = changedFixedViews.filter { $0.id != view.id } + [view]
        } else if let index = savedViews.firstIndex(where: { $0.id == view.id }) {
            savedViews[index] = view
        } else {
            savedViews.append(view)
        }
        persistSavedViews()
        for pane in visiblePanes where pane.selectedViewID == view.id {
            pane.searchText = view.searchText
            rebuildView(in: pane)
            // Lists the edit added may never have been fetched.
            if viewResolution(in: pane)?.lists.contains(where: { taskCacheByListID[$0.id] == nil }) == true {
                Task { [weak self] in await self?.refreshTasks(in: pane) }
            }
        }
    }

    /// Deletes a view; a pane showing it goes back to a list, or to a fixed
    /// view as TaskMenu comes with it.
    func deleteView(_ id: UUID) {
        savedViews.removeAll { $0.id == id }
        changedFixedViews.removeAll { $0.id == id }
        persistSavedViews()
        if let view = view(withID: id) {
            for pane in allPanes where pane.selectedViewID == id {
                pane.searchText = view.searchText
                rebuildView(in: pane)
                Task { [weak self] in await self?.refreshTasks(in: pane) }
            }
            return
        }
        for pane in allPanes where pane.selectedViewID == id {
            let listID = pane.id == .primary
                ? taskLists.first?.id
                : TaskListPane.defaultSecondaryListID(in: ordinaryLists, after: primaryPane.selectedListId)
            setSelectedList(listID, in: pane)
            pane.searchText = ""
            if let listID {
                showCachedTasks(of: listID, in: pane)
                Task { [weak self] in await self?.refreshTasks(in: pane) }
            } else {
                pane.tasks = []
            }
        }
    }

    /// Shows `id` in `pane` (the primary when nil): the saved copies at
    /// once, then a fresh fetch of each of its lists.
    func selectView(_ id: UUID, in pane: TaskListPane? = nil) async {
        let pane = pane ?? primaryPane
        guard view(withID: id) != nil else { return }
        selectViewWithoutRefresh(id, in: pane)
        await refreshTasks(in: pane)
    }

    /// The view with its lists' tasks as last loaded.
    func selectViewWithoutRefresh(_ id: UUID, in pane: TaskListPane? = nil) {
        let pane = pane ?? primaryPane
        guard let view = view(withID: id) else { return }
        setSelectedView(id, in: pane)
        pane.searchText = view.searchText
        rebuildView(in: pane)
    }

    func savedView(in pane: TaskListPane) -> SavedView? {
        guard let id = pane.selectedViewID else { return nil }
        return view(withID: id)
    }

    /// What `pane`'s view shows now. Nothing counts as gone before any list
    /// is known.
    func viewResolution(in pane: TaskListPane) -> SavedViewResolution? {
        guard let view = savedView(in: pane) else { return nil }
        var resolution = view.resolve(
            taskLists: ordinaryLists,
            knownAccountIDs: Set(accountSessions.compactMap(\.accountID))
        )
        if taskLists.isEmpty {
            resolution.missingListCount = 0
            resolution.missingAccountCount = 0
        }
        return resolution
    }

    /// The list tasks added in `pane`'s view go to.
    func viewDefaultList(in pane: TaskListPane) -> TaskList? {
        guard let view = savedView(in: pane), let resolution = viewResolution(in: pane) else { return nil }
        if view.includesEveryAccount, view.defaultListID == nil { return newTaskList }
        return view.defaultList(in: resolution)
    }

    /// Where a task added in `pane` goes; the one place that decides it,
    /// for both the add and the quick-add placeholder. In a list, that list.
    /// In a view: a list picked for this task (`pickedListID`) wins; else
    /// the first of `selectedTaskIDs` (in display order) sends it to that
    /// task's list and account, at the top level even for a subtask; else,
    /// with nothing selected or the selected task's list gone from the
    /// view, the view's "Add new tasks to" list. The popover passes no
    /// selection.
    func addTarget(in pane: TaskListPane, selectedTaskIDs: [String], pickedListID: String? = nil) -> TaskList? {
        guard pane.selectedViewID != nil else {
            return pane.selectedListId.flatMap { id in taskLists.first { $0.id == id } }
        }
        let shown = viewResolution(in: pane)?.lists ?? []
        if let pickedListID, let picked = shown.first(where: { $0.id == pickedListID }) {
            return picked
        }
        if let first = selectedTaskIDs.first,
           let listID = pane.viewListIDByTaskID[first],
           let list = shown.first(where: { $0.id == listID }) {
            return list
        }
        return viewDefaultList(in: pane)
    }

    /// The add target as the quick-add field names it: "My Tasks · Work"
    /// (the account's short name, else its email) when the view spans
    /// accounts, else the list's title.
    func addTargetTitle(in pane: TaskListPane, selectedTaskIDs: [String], pickedListID: String? = nil) -> String? {
        guard let list = addTarget(in: pane, selectedTaskIDs: selectedTaskIDs, pickedListID: pickedListID) else { return nil }
        guard let account = addTargetAccount(in: pane, selectedTaskIDs: selectedTaskIDs, pickedListID: pickedListID) else {
            return list.title
        }
        return "\(list.title) · \(account.displayName)"
    }

    /// The account `addTargetTitle` names, for its icon; nil when it names
    /// none.
    func addTargetAccount(in pane: TaskListPane, selectedTaskIDs: [String], pickedListID: String? = nil) -> AccountSummary? {
        guard viewResolution(in: pane)?.spansAccounts == true,
              let accountID = addTarget(in: pane, selectedTaskIDs: selectedTaskIDs, pickedListID: pickedListID)?.accountID
        else { return nil }
        return accounts.first { $0.id == accountID }
    }

    func setViewSort(_ sort: SavedViewSort, in pane: TaskListPane) {
        updateView(in: pane) { $0.sort = sort }
    }

    func setViewSortReversed(_ reversed: Bool, in pane: TaskListPane) {
        updateView(in: pane) { $0.isSortReversed = reversed }
    }

    func setViewShowsCompleted(_ showsCompleted: Bool, in pane: TaskListPane) {
        updateView(in: pane) { $0.showsCompleted = showsCompleted }
    }

    /// The list `taskID` belongs to as `pane` shows it. In a view also for a
    /// task the view hides (completed, or moved out of its lists), which can
    /// still be open in an editor. A settings list's task is found there even
    /// after the list was hidden and the pane moved on.
    func listID(ofTaskID taskID: String, in pane: TaskListPane) -> String? {
        let settingsListID = taskCacheByListID.first { listID, tasks in
            settingsSync.isSettingsList(listID) && tasks.contains { $0.id == taskID }
        }?.key
        if let settingsListID { return settingsListID }
        guard pane.selectedViewID != nil else { return pane.selectedListId }
        return pane.viewListIDByTaskID[taskID]
            ?? taskLists.first { taskCacheByListID[$0.id]?.contains { $0.id == taskID } == true }?.id
    }

    /// Open tasks in a list, subtasks included; nil until it has been fetched,
    /// and for a settings list, whose tasks are nothing to do.
    func openTaskCount(ofListID listID: String) -> Int? {
        settingsSync.isSettingsList(listID) ? nil : taskCacheByListID[listID]?.filter { !$0.isCompleted }.count
    }

    /// Open tasks `view` shows, subtasks included, counting only what matches
    /// its filter; nil until each of its lists has been fetched.
    func openTaskCount(of view: SavedView) -> Int? {
        let lists = view.resolve(taskLists: ordinaryLists, knownAccountIDs: []).lists
        let query = view.searchText.trimmingCharacters(in: .whitespaces).isEmpty ? "" : view.searchText.lowercased()
        let now = currentDate()
        var count = 0
        for list in lists {
            guard let tasks = taskCacheByListID[list.id] else { return nil }
            count += tasks.filter { !$0.isCompleted && view.show.includes($0, now: now) && (query.isEmpty || taskMatchesQuery($0, query: query)) }.count
        }
        return count
    }

    /// The small tag a row shows in a view: its list, and its account's
    /// initial when the view spans accounts. Nil outside a view.
    func listTag(for task: TaskItem, in pane: TaskListPane) -> String? {
        guard let resolution = viewResolution(in: pane),
              let listID = pane.viewListIDByTaskID[task.id],
              let list = taskLists.first(where: { $0.id == listID })
        else { return nil }
        if savedView(in: pane)?.includesEveryAccount == true {
            return SavedViewPresentation.rowTag(
                for: list, among: resolution.lists,
                accountName: list.accountID.flatMap(accountDisplayName(forAccountID:))
            )
        }
        return SavedViewPresentation.rowTag(
            listTitle: list.title,
            accountName: list.accountID.flatMap { accountAppearances[$0]?.shortName },
            accountEmail: accountEmail(forListID: listID),
            spansAccounts: resolution.spansAccounts
        )
    }

    func account(of list: TaskList) -> AccountSummary? {
        guard hasMultipleAccounts else { return nil }
        return accounts.first { $0.id == list.accountID }
    }

    /// The account that goes with a list's name among the lists of every
    /// account, which `SavedViewPresentation.rowTag(for:among:)` names only
    /// when another account has a list of the same name.
    func accountNamed(with list: TaskList) -> AccountSummary? {
        taskLists.contains { $0.title == list.title && $0.accountID != list.accountID } ? account(of: list) : nil
    }

    /// The account the tag of `task`'s row names in a fixed view. In other
    /// views the row starts with the icon (`rowAccount`).
    func tagAccount(for task: TaskItem, in pane: TaskListPane) -> AccountSummary? {
        // A task just ticked has left the view and still has its row.
        guard fixedView(in: pane) != nil, let listID = listID(ofTaskID: task.id, in: pane) else { return nil }
        return taskLists.first { $0.id == listID }.flatMap(accountNamed(with:))
    }

    /// The heading over a list's tasks in a fixed view: its name, and its
    /// account's only when another account has a list of the same name.
    func heading(ofListID listID: String) -> (title: String, account: AccountSummary?)? {
        guard let list = taskLists.first(where: { $0.id == listID }) else { return nil }
        let title = SavedViewPresentation.rowTag(
            for: list, among: ordinaryLists, accountName: list.accountID.flatMap(accountDisplayName(forAccountID:))
        )
        return (title, accountNamed(with: list))
    }

    /// The tasks of the list `taskID` is in, those a view hides included.
    func siblingTasks(ofTaskID taskID: String, in pane: TaskListPane) -> [TaskItem] {
        guard pane.selectedViewID != nil else { return pane.tasks }
        return listID(ofTaskID: taskID, in: pane).map(tasks(in:)) ?? []
    }

    /// The account of `task`'s row in a view that mixes accounts; its icon
    /// goes before the checkbox. Nil in a list, a one-account view or a fixed
    /// view, whose rows name the account only where that is needed.
    func rowAccount(for task: TaskItem, in pane: TaskListPane) -> AccountSummary? {
        guard fixedView(in: pane) == nil,
              let resolution = viewResolution(in: pane), resolution.spansAccounts,
              let listID = pane.viewListIDByTaskID[task.id],
              let accountID = taskLists.first(where: { $0.id == listID })?.accountID
        else { return nil }
        return accounts.first { $0.id == accountID }
    }

    /// Lists `task`, shown in `pane`, can move to: the other lists of its
    /// own account.
    func moveDestinationLists(for task: TaskItem, in pane: TaskListPane) -> [TaskList] {
        guard let listID = listID(ofTaskID: task.id, in: pane) else { return [] }
        let accountID = taskLists.first { $0.id == listID }?.accountID
        return ordinaryLists.filter { $0.id != listID && $0.accountID == accountID }
    }

    /// The pane's header title: its view's name or its list's title.
    func paneTitle(_ pane: TaskListPane) -> String {
        savedView(in: pane)?.name ?? selectedList(in: pane)?.title ?? "Tasks"
    }

    private static let viewSelectionPrefix = "view:"

    private func setSelectedView(_ id: UUID, in pane: TaskListPane) {
        pane.selectedListId = nil
        pane.selectedViewID = id
        userDefaults.set(Self.viewSelectionPrefix + id.uuidString, forKey: Self.selectedListIdKey(for: pane.id))
    }

    private func persistSavedViews() {
        SavedViewStore.save(savedViews, to: userDefaults)
        SavedViewStore.save(changedFixedViews, to: userDefaults, key: Constants.UserDefaults.changedFixedViewsKey)
        publishSavedViewsToWidget()
    }

    private func updateView(in pane: TaskListPane, _ change: (inout SavedView) -> Void) {
        guard fixedView(in: pane) == nil, var view = savedView(in: pane) else { return }
        change(&view)
        if let index = savedViews.firstIndex(where: { $0.id == view.id }) {
            savedViews[index] = view
        }
        persistSavedViews()
        for other in visiblePanes where other.selectedViewID == view.id {
            rebuildView(in: other)
        }
    }

    /// Fills a view pane from the caches of the lists it shows.
    private func rebuildView(in pane: TaskListPane) {
        guard let view = savedView(in: pane), let resolution = viewResolution(in: pane) else { return }
        let now = currentDate()
        var merged: [TaskItem] = []
        var listIDByTaskID: [String: String] = [:]
        for list in resolution.lists {
            for task in taskCacheByListID[list.id] ?? []
            where (view.showsCompleted || !task.isCompleted) && view.show.includes(task, now: now) {
                merged.append(task)
                listIDByTaskID[task.id] = list.id
            }
        }
        pane.viewListIDByTaskID = listIDByTaskID
        pane.tasks = merged
        // The same tasks are under other headings the next day.
        let today = Calendar.current.startOfDay(for: now)
        if pane.viewDay != today { pane.viewDay = today }
    }

    /// Rebuilds the visible view panes that show `listId`.
    private func rebuildViews(showing listId: String) {
        for pane in visiblePanes where pane.selectedViewID != nil {
            if viewResolution(in: pane)?.lists.contains(where: { $0.id == listId }) == true {
                rebuildView(in: pane)
            }
        }
    }

    /// Fetches every list of `pane`'s view into the caches, then rebuilds it.
    private func loadView(in pane: TaskListPane) async {
        guard let resolution = viewResolution(in: pane) else { return }
        if !isDemoMode, hasReplayableEdits {
            startPendingEditSync()
            return
        }
        if isPathForcedDown, !isDemoMode {
            rebuildView(in: pane)
            return
        }
        pane.taskLoadRequestID += 1
        let requestID = pane.taskLoadRequestID
        let viewID = pane.selectedViewID
        pane.isLoading = true
        isLoading = true
        let loads = resolution.lists.map { list in
            Task { [weak self] in
                await self?.fetchIntoCache(list.id) ?? false
            }
        }
        var fetchedAll = true
        for load in loads where await !load.value {
            fetchedAll = false
        }
        if fetchedAll, !loads.isEmpty {
            // As after loading a list.
            lastRequestFailedOffline = false
            tasksUpdatedDate = currentDate()
        }
        if pane.taskLoadRequestID == requestID {
            pane.isLoading = false
        }
        isLoading = allPanes.contains { $0.isLoading }
        guard pane.selectedViewID == viewID else { return }
        rebuildView(in: pane)
        syncDueDateNotificationsIfNeeded()
    }

    /// One list fetched for a view: stored in its cache and shown in any
    /// pane showing that list. Whether it got there.
    private func fetchIntoCache(_ listId: String) async -> Bool {
        let generation = taskGeneration(of: listId)
        let requestStartedAt = Date()
        let session = self.session(forListID: listId)
        do {
            let fetched = try await api(forListID: listId).listTasks(listId: listId)
            guard isSignedIn, generation == taskGeneration(of: listId) else { return false }
            // One of a view's lists, perhaps while another account can't be
            // reached: `loadView` says whether the app is online.
            cacheFetchedTasks(fetched, for: listId, requestStartedAt: requestStartedAt, marksOnline: false)
            for pane in visiblePanes where pane.selectedListId == listId {
                pane.tasks = fetched
            }
            return true
        } catch {
            guard isSignedIn else { return false }
            if isMissingListError(error), !isRecoveringFromMissingList {
                isRecoveringFromMissingList = true
                taskCacheByListID[listId] = nil
                partiallyCachedListIDs.remove(listId)
                await loadTaskLists()
                isRecoveringFromMissingList = false
                return false
            }
            handleError(error, listID: listId, session: session)
            return false
        }
    }

    // MARK: Primary-pane forwarders

    // Kept so single-pane call sites and tests read and write the primary
    // pane exactly as they did before panes existed. Reading them inside an
    // observation closure tracks the pane's own stored properties.

    var selectedListId: String? {
        get { primaryPane.selectedListId }
        set { primaryPane.selectedListId = newValue }
    }

    var tasks: [TaskItem] {
        get { primaryPane.tasks }
        set { primaryPane.tasks = newValue }
    }

    var collapsedTaskIDs: Set<String> {
        get { primaryPane.collapsedTaskIDs }
        set { primaryPane.collapsedTaskIDs = newValue }
    }

    var searchText: String {
        get { primaryPane.searchText }
        set { primaryPane.searchText = newValue }
    }

    /// Primary pane's root-task ordering. Every pane sorts independently
    /// (`TaskListPane.sortOrder`); subtasks and the completed section always
    /// keep Google order. Persisted per pane and kept across sign-out,
    /// disconnect, and demo exit.
    var taskSortOrder: TaskSortOrder {
        get { primaryPane.sortOrder }
        set { setSortOrder(newValue, in: primaryPane) }
    }

    /// Sets `pane`'s (the primary when nil) root-task ordering and persists it
    /// under that pane's own key.
    func setSortOrder(_ order: TaskSortOrder, in pane: TaskListPane? = nil) {
        let pane = pane ?? primaryPane
        pane.sortOrder = order
        userDefaults.set(order.rawValue, forKey: Self.sortOrderKey(for: pane.id))
    }

    /// Whether the primary pane's sort runs backwards (`TaskListPane.isSortReversed`).
    /// Persisted per pane and kept across sign-out, like `taskSortOrder`.
    var isTaskSortReversed: Bool {
        get { primaryPane.isSortReversed }
        set { setSortReversed(newValue, in: primaryPane) }
    }

    /// Sets whether `pane`'s (the primary when nil) sort runs backwards and
    /// persists it under that pane's own key.
    func setSortReversed(_ reversed: Bool, in pane: TaskListPane? = nil) {
        let pane = pane ?? primaryPane
        pane.isSortReversed = reversed
        userDefaults.set(reversed, forKey: Self.sortReversedKey(for: pane.id))
    }

    /// Reordering (drag-and-drop and the Move commands) only makes sense while
    /// the list shows Google's own order; under any other sort a row's place
    /// would not map to a position.
    var canReorderTasks: Bool {
        canReorderTasks(in: primaryPane)
    }

    /// Whether `pane` currently shows Google's own order, top to bottom or
    /// reversed, so its rows can be moved into new positions. A reversed
    /// pane maps screen places back through `taskMovePreviousTaskID`.
    func canReorderTasks(in pane: TaskListPane) -> Bool {
        // In a view, only "By list" keeps Google's order, group by group.
        if let view = savedView(in: pane) { return view.sort == .byList && !view.isSortReversed }
        return pane.sortOrder == .myOrder
    }

    private static func sortOrderKey(for paneID: TaskListPaneID) -> String {
        switch paneID {
        case .primary: Constants.UserDefaults.taskSortOrderKey
        case .secondary: Constants.UserDefaults.secondaryTaskSortOrderKey
        default: "\(Constants.UserDefaults.taskSortOrderKey).\(paneID.rawValue)"
        }
    }

    private static func sortReversedKey(for paneID: TaskListPaneID) -> String {
        switch paneID {
        case .primary: Constants.UserDefaults.taskSortReversedKey
        case .secondary: Constants.UserDefaults.secondaryTaskSortReversedKey
        default: "\(Constants.UserDefaults.taskSortReversedKey).\(paneID.rawValue)"
        }
    }

    private static func selectedListIdKey(for paneID: TaskListPaneID) -> String {
        switch paneID {
        case .primary: Constants.UserDefaults.primarySelectedListIdKey
        case .secondary: Constants.UserDefaults.secondarySelectedListIdKey
        default: "windowPaneSelectedListId.\(paneID.rawValue)"
        }
    }

    /// Menu-bar counter preference. Persisted; Off by default.
    var menuBarCounterMode: MenuBarCounterMode {
        didSet {
            userDefaults.set(menuBarCounterMode.rawValue, forKey: Constants.UserDefaults.menuBarCounterModeKey)
            guard menuBarCounterMode != oldValue else { return }
            if menuBarCounterMode == .off {
                stopMenuBarCountRefresh()
                // The reminders may still need the lists, less often.
                if isSignedIn { startMenuBarCountRefreshLoopIfNeeded() }
            } else if oldValue == .off {
                // Other lists have not been fetched while the counter was
                // off, or not as often.
                stopMenuBarCountRefresh()
                scheduleMenuBarCountRefresh()
            }
            // .openTasks <-> .dueToday needs no fetch; the count is recomputed from cache.
        }
    }

    /// Account-wide count for the current `menuBarCounterMode`: 0 when signed
    /// out or Off. Reads each visible pane's live `tasks` for the list it
    /// shows and `taskCacheByListID` for every other known list, so local
    /// mutations committed through `commitTaskChange` show up immediately.
    var menuBarPendingCount: Int {
        pendingTaskCount(for: menuBarCounterMode)
    }

    /// Same as `menuBarPendingCount` for an explicit mode (used by tests and by
    /// the accessor above). Only lists present in `taskLists` (plus the lists
    /// the visible panes show) contribute, so a cache entry for a list that
    /// disappeared is ignored.
    func pendingTaskCount(for mode: MenuBarCounterMode, now: Date = Date()) -> Int {
        guard isSignedIn, mode != .off else { return 0 }
        var tasksByListID = taskCacheByListID
        var knownListIDs = Set(ordinaryLists.map(\.id))
        for pane in visiblePanes {
            guard let listId = pane.selectedListId, !settingsSync.isSettingsList(listId) else { continue }
            tasksByListID[listId] = pane.tasks
            knownListIDs.insert(listId)
        }
        return tasksByListID.reduce(0) { total, entry in
            guard knownListIDs.contains(entry.key) else { return total }
            return total + TaskMenu.pendingTaskCount(in: entry.value, mode: mode, now: now)
        }
    }

    /// Whether the periodic menu-bar count refresh loop is running (test probe).
    var isMenuBarCountRefreshLoopRunning: Bool { menuBarCountRefreshLoop != nil }

    var dueDateNotificationsEnabled: Bool {
        didSet {
            userDefaults.set(
                dueDateNotificationsEnabled,
                forKey: Constants.UserDefaults.dueDateNotificationsEnabledKey
            )
            if remindsAboutEveryList, menuBarCounterMode == .off, dueDateNotificationsEnabled != oldValue {
                if dueDateNotificationsEnabled {
                    scheduleMenuBarCountRefresh()
                } else {
                    stopMenuBarCountRefresh()
                }
            }
            // Enqueue synchronously so rapid flips run in flip order; each
            // operation re-reads the preference when it executes, so the
            // final notification state always matches the last flip.
            enqueueNotificationWork { [weak self] in
                guard let self else { return }
                if self.dueDateNotificationsEnabled {
                    await self.performDueDateNotificationSync()
                } else {
                    await self.dueDateNotificationService.removeAllNotifications()
                }
            }
        }
    }
    /// Reminders for every list, not only the ones on screen. Both apps turn
    /// it on. The sweep behind the menu-bar count loads the lists, whether or
    /// not the count shows.
    @ObservationIgnored var remindsAboutEveryList = false

    /// Whether the lists off screen are kept loaded too: for the menu-bar
    /// count, the reminders or both.
    private var loadsEveryList: Bool {
        menuBarCounterMode != .off || (remindsAboutEveryList && dueDateNotificationsEnabled)
    }
    let currentAppVersion: String
    /// Short git commit the running build was stamped with, or nil for builds
    /// made outside a git checkout.
    let currentBuildCommit: String?

    /// Version plus build commit, e.g. `1.3.0 (a1b2c3d)`. Unstamped builds
    /// show `dev` in place of the commit.
    var currentAppVersionDisplay: String {
        "\(currentAppVersion) (\(currentBuildCommit ?? "dev"))"
    }

    var selectedList: TaskList? {
        selectedList(in: primaryPane)
    }

    /// The list `pane` shows, if it is still one of `taskLists`.
    func selectedList(in pane: TaskListPane) -> TaskList? {
        taskLists.first { $0.id == pane.selectedListId }
    }

    var isShowingInitialTaskLoad: Bool {
        isSignedIn && !hasCompletedInitialTaskLoad && taskLists.isEmpty && tasks.isEmpty
    }

    /// Root-level tasks (no parent) in the user's chosen sort order.
    var rootTasks: [TaskItem] {
        rootTasks(in: primaryPane)
    }

    /// Root-level tasks of `pane` in the user's chosen sort order.
    func rootTasks(in pane: TaskListPane) -> [TaskItem] {
        sortedRoots(roots(of: pane.tasks, in: pane), in: pane)
    }

    private func roots(of tasks: [TaskItem], in pane: TaskListPane) -> [TaskItem] {
        (savedView(in: pane)?.show ?? .all).roots(of: tasks)
    }

    /// `pane`'s sort, or its view's.
    private func sortedRoots(_ roots: [TaskItem], in pane: TaskListPane) -> [TaskItem] {
        guard let view = savedView(in: pane), let resolution = viewResolution(in: pane) else {
            return tasksSorted(roots, by: pane.sortOrder, reversed: pane.isSortReversed)
        }
        return SavedViewSorting.sorted(
            roots, by: view.sort, reversed: view.isSortReversed,
            listIDByTaskID: pane.viewListIDByTaskID, lists: resolution.lists
        )
    }

    /// Children of a given task, always ordered by Google's sibling position
    /// regardless of `taskSortOrder`.
    func subtasks(of taskID: String) -> [TaskItem] {
        subtasks(of: taskID, in: primaryPane)
    }

    func subtasks(of taskID: String, in pane: TaskListPane) -> [TaskItem] {
        tasksSortedByGooglePosition(pane.tasks.filter { $0.parent == taskID })
    }

    /// Whether search is currently active.
    var isSearching: Bool {
        primaryPane.isSearching
    }

    /// Tasks filtered by the current search text.
    /// When searching, includes tasks that match by title/notes, plus parents of matching subtasks.
    /// Returns all tasks when search text is empty.
    var searchFilteredTasks: [TaskItem] {
        searchFilteredTasks(in: primaryPane)
    }

    /// `pane`'s tasks filtered by that pane's search text (all of them while
    /// the filter is empty); parents of matching subtasks are included.
    func searchFilteredTasks(in pane: TaskListPane) -> [TaskItem] {
        guard pane.isSearching else { return pane.tasks }

        // Build the visible set: direct matches + parents of matching subtasks
        let directMatchIDs = directSearchMatchIDs(in: pane)
        var visibleIDs = directMatchIDs
        for task in pane.tasks where directMatchIDs.contains(task.id) {
            if let parentID = task.parent {
                visibleIDs.insert(parentID)
            }
        }

        return pane.tasks.filter { visibleIDs.contains($0.id) }
    }

    /// Number of tasks that directly match the current search text. Parents
    /// shown only as context for a matching subtask are not counted.
    var searchMatchCount: Int {
        searchMatchCount(in: primaryPane)
    }

    func searchMatchCount(in pane: TaskListPane) -> Int {
        guard pane.isSearching else { return 0 }
        return directSearchMatchIDs(in: pane).count
    }

    /// IDs of tasks whose title or notes match the pane's search text.
    private func directSearchMatchIDs(in pane: TaskListPane) -> Set<String> {
        let query = pane.searchText.lowercased()
        return Set(pane.tasks.filter { taskMatchesQuery($0, query: query) }.map(\.id))
    }

    /// Root-level tasks from the search-filtered set, in the chosen sort order.
    var searchFilteredRootTasks: [TaskItem] {
        searchFilteredRootTasks(in: primaryPane)
    }

    func searchFilteredRootTasks(in pane: TaskListPane) -> [TaskItem] {
        sortedRoots(roots(of: searchFilteredTasks(in: pane), in: pane), in: pane)
    }

    /// Subtasks of a given task from the search-filtered set, in Google order.
    func searchFilteredSubtasks(of taskID: String) -> [TaskItem] {
        searchFilteredSubtasks(of: taskID, in: primaryPane)
    }

    func searchFilteredSubtasks(of taskID: String, in pane: TaskListPane) -> [TaskItem] {
        tasksSortedByGooglePosition(searchFilteredTasks(in: pane).filter { $0.parent == taskID })
    }

    func taskMatchesQuery(_ task: TaskItem, query: String) -> Bool {
        if task.title.lowercased().contains(query) { return true }
        if let notes = task.notes, notes.lowercased().contains(query) { return true }
        return false
    }

    /// Tasks of a list as the app currently knows them: the visible pane
    /// showing it, else the cache; empty when the list was never loaded.
    func tasks(in listID: String) -> [TaskItem] {
        if let pane = visiblePanes.first(where: { $0.selectedListId == listID }) {
            return pane.tasks
        }
        return taskCacheByListID[listID] ?? []
    }

    /// Expands a parent task so its subtasks are visible. Used when a new
    /// subtask row has to be shown under a collapsed parent.
    func expandTask(_ taskID: String) {
        primaryPane.expandTask(taskID)
    }

    /// Toggle collapse state for a parent task.
    func toggleCollapsed(_ taskID: String) {
        primaryPane.toggleCollapsed(taskID)
    }

    private let authService: GoogleAuthService
    private let accountProvider: (any GoogleAccountProviding)?
    /// Every signed-in Google account, in the user's order. The first is the
    /// one `authService` started with unless it was removed. With one
    /// session the app behaves exactly as before accounts existed.
    private(set) var accountSessions: [GoogleAccountSession] = [] {
        didSet {
            assignMissingAccountAppearances()
            publishAccountLooksToWidget()
        }
    }
    private(set) var defaultAccountID: String?
    /// Held separately so demo mode can swap `api` out and restore it on exit.
    private let liveAPI: any TasksAPIProtocol
    private var api: any TasksAPIProtocol
    private let userDefaults: UserDefaults
    private let dueDateNotificationService: any DueDateNotificationServicing
    let globalHotKeys: any GlobalHotKeyRegistering
    let systemShortcuts: any SystemShortcutChecking
    /// Keeps the shared widget snapshot current. Every call site that
    /// touches it goes through `publishCatalogToWidget()`,
    /// `publishListToWidget(_:tasks:requestStartedAt:)`, or
    /// `publishDefaultListIDToWidget(_:)`, which skip demo mode so sample
    /// data never reaches a production publisher. See
    /// `TaskMenu/WidgetSupport/TaskWidgetSnapshotPublisher.swift`.
    private let widgetSnapshotPublisher: any TaskWidgetSnapshotPublishing
    /// Saves the account's lists and fully fetched tasks so the next launch
    /// can show them before Google answers, or with no connection. Written
    /// through `scheduleTaskCacheSave()`, cleared by `clearSignedInState()`,
    /// and never touched in demo mode.
    private let taskCacheStore: any TaskCacheStoring
    /// The debounced save waiting to run; replaced by each new change.
    private var taskCacheSaveTask: Task<Void, Never>?
    /// Debounce for `scheduleTaskCacheSave()`; tests inject zero.
    private let taskCacheSaveDelay: Duration
    /// The clock for the saved task cache: its save time and the offline
    /// message's "today" check. Tests inject a fixed date.
    private let currentDate: @Sendable () -> Date
    /// The time the iPhone's line under the title goes by; tests set it.
    var now: Date { currentDate() }
    /// Keeps `pendingEdits` and `pendingEditConflicts` across launches.
    private let pendingEditStore: any PendingEditStoring
    /// Completions tapped in the widget while offline, waiting in the App
    /// Group for this app to queue them (`importWidgetCompletions()`).
    private let widgetPendingCompletions: any TaskWidgetPendingCompletionStoring
    /// Widget completions taken into the queue, with the task each is for.
    /// Their entries keep the task hidden in the widget until they are
    /// settled (`savePendingEdits()`).
    @ObservationIgnored private var takenWidgetCompletions: [UUID: TaskWidgetPendingCompletion] = [:]
    /// Reports network path changes; nil means "always online".
    private let networkMonitor: (any NetworkPathMonitoring)?
    /// The one-time thank-you card. Demo mode neither counts toward it nor
    /// shows it, and App Store builds and the iPhone app don't have it.
    private let supportCard: SupportCard

    /// In-memory cache of visible tasks keyed by task list.
    private var taskCacheByListID: [String: [TaskItem]] = [:]
    /// Lists whose locally known tasks are not the list: a cache entry seeded
    /// by `moveTask(_:toList:)` before the list was ever fetched (only the
    /// moved task trees), or a list a pane was pointed at before its first
    /// fetch landed (the pane shows an empty placeholder meanwhile). Reminders
    /// are never synced from such state (a sync removes every pending and
    /// delivered reminder of the list that is not in the array it is handed,
    /// and forgets what it already fired); the next full fetch of the list
    /// clears the mark.
    private var partiallyCachedListIDs: Set<String> = []
    /// Bumped when lists go away (a sign-out, a removed account, a deleted
    /// list), so that no load in flight writes them back.
    private var taskStateGeneration = 0
    /// Bumped by every committed local change to a list's tasks, so that a
    /// load of that list whose server snapshot predates the change is dropped.
    /// Loads of other lists go on.
    @ObservationIgnored private var taskChangeCounts: [String: Int] = [:]

    /// What a load of one list compares before and after its request.
    private struct TaskGeneration: Equatable {
        let state: Int
        let changes: Int
    }

    private func taskGeneration(of listID: String) -> TaskGeneration {
        TaskGeneration(state: taskStateGeneration, changes: taskChangeCounts[listID, default: 0])
    }
    /// Tail of the FIFO chain that serializes notification-service work.
    private var notificationWorkTask: Task<Void, Never>?
    /// Pacing of the background count refresh loop; tests inject a short value.
    private let menuBarCountRefreshInterval: Duration
    /// The 5-minute loop; nil while the counter is off or the app is signed out.
    private var menuBarCountRefreshLoop: Task<Void, Never>?
    /// `keepShownTasksFresh` and the refresh it has running.
    @ObservationIgnored
    private var shownRefreshLoop: Task<Void, Never>?
    @ObservationIgnored
    private var shownRefreshTask: Task<Void, Never>?
    /// The sweep currently fetching lists, so ticks and re-triggers never overlap.
    private var menuBarCountRefreshTask: Task<Void, Never>?
    /// Identifies the sweep that owns `menuBarCountRefreshTask`; a cancelled
    /// sweep that unwinds after its replacement started must not clear the slot.
    private var menuBarCountSweepID = 0

    init(
        authService: GoogleAuthService = GoogleAuthService(),
        api: (any TasksAPIProtocol)? = nil,
        userDefaults: UserDefaults = .standard,
        dueDateNotificationService: any DueDateNotificationServicing = DueDateNotificationService(),
        widgetSnapshotPublisher: any TaskWidgetSnapshotPublishing = TaskWidgetSnapshotPublisher(),
        taskCacheStore: any TaskCacheStoring = NoOpTaskCacheStore(),
        taskCacheSaveDelay: Duration = .seconds(1),
        currentDate: @escaping @Sendable () -> Date = { Date() },
        pendingEditStore: any PendingEditStoring = NoOpPendingEditStore(),
        widgetPendingCompletions: any TaskWidgetPendingCompletionStoring = NoOpTaskWidgetPendingCompletionStore(),
        networkMonitor: (any NetworkPathMonitoring)? = nil,
        menuBarCountRefreshInterval: Duration = .seconds(5 * 60),
        accountProvider: (any GoogleAccountProviding)? = nil,
        accountSessions: [GoogleAccountSession]? = nil,
        currentAppVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0",
        currentBuildCommit: String? = Bundle.main.infoDictionary?["GITCommitHash"] as? String,
        globalHotKeys: any GlobalHotKeyRegistering = UnavailableGlobalHotKeys(),
        systemShortcuts: any SystemShortcutChecking = NoSystemShortcuts(),
        settingsSync: SettingsSync? = nil
    ) {
        self.settingsSync = settingsSync ?? SettingsSync(userDefaults: userDefaults, now: currentDate)
        self.globalHotKeys = globalHotKeys
        self.systemShortcuts = systemShortcuts
        self.authService = authService
        let liveAPI = api ?? GoogleTasksAPI(authService: authService)
        self.liveAPI = liveAPI
        self.api = liveAPI
        self.userDefaults = userDefaults
        self.dueDateNotificationService = dueDateNotificationService
        self.widgetSnapshotPublisher = widgetSnapshotPublisher
        self.taskCacheStore = taskCacheStore
        self.taskCacheSaveDelay = taskCacheSaveDelay
        self.currentDate = currentDate
        self.pendingEditStore = pendingEditStore
        self.widgetPendingCompletions = widgetPendingCompletions
        self.networkMonitor = networkMonitor
        self.supportCard = SupportCard(userDefaults: userDefaults)
        self.menuBarCountRefreshInterval = menuBarCountRefreshInterval
        self.currentAppVersion = currentAppVersion
        let trimmedBuildCommit = currentBuildCommit?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.currentBuildCommit = (trimmedBuildCommit?.isEmpty ?? true) ? nil : trimmedBuildCommit
        self.dueDateNotificationsEnabled = userDefaults.object(
            forKey: Constants.UserDefaults.dueDateNotificationsEnabledKey
        ) as? Bool ?? true
        // An unknown stored value falls back to the default rather than crashing.
        // Assigned to the panes directly: `setSortOrder` would write straight
        // back to defaults while restoring them.
        for pane in [primaryPane, secondaryPane] {
            Self.restorePaneState(pane, from: userDefaults)
        }
        let savedViews = SavedViewStore.load(from: userDefaults)
        self.savedViews = savedViews
        let changedFixedViews = SavedViewStore.load(from: userDefaults, key: Constants.UserDefaults.changedFixedViewsKey)
        self.changedFixedViews = changedFixedViews
        for pane in [primaryPane, secondaryPane] {
            // A view opens with its own filter.
            pane.searchText = (savedViews + changedFixedViews).first { $0.id == pane.selectedViewID }?.searchText ?? ""
        }
        self.newTaskListID = userDefaults.string(forKey: Constants.UserDefaults.newTaskListIDKey)
        self.menuBarCounterMode = userDefaults.string(forKey: Constants.UserDefaults.menuBarCounterModeKey)
            .flatMap(MenuBarCounterMode.init(rawValue:)) ?? .off
        self.sideBySideListsEnabled = userDefaults.object(
            forKey: Constants.UserDefaults.sideBySideListsEnabledKey
        ) as? Bool ?? false
        let popoverSizeKeys = [false, true].map { Self.popoverSizeKey(sideBySide: $0) } + [Constants.UserDefaults.popoverPanesSizeKey]
        self.hasCustomPopoverSize = popoverSizeKeys.contains { userDefaults.object(forKey: $0) != nil }
        self.popoverShowsPanes = userDefaults.bool(forKey: Constants.UserDefaults.popoverShowsPanesKey)
        self.reduceTransparency = userDefaults.bool(forKey: Constants.UserDefaults.reduceTransparencyKey)
        self.isPopoverPinned = userDefaults.bool(forKey: Constants.UserDefaults.popoverPinnedKey)
        self.shortcutKeepsPopoverOpen = userDefaults.bool(forKey: Constants.UserDefaults.shortcutKeepsPopoverOpenKey)
        self.windowKeepsOnTop = userDefaults.object(
            forKey: Constants.UserDefaults.windowKeepsOnTopKey
        ) as? Bool ?? true
        self.windowEditorFraction = userDefaults.object(
            forKey: Constants.UserDefaults.windowEditorFractionKey
        ) as? Double ?? 0.5
        let windowPaneLayout = Self.loadWindowPaneLayout(
            from: userDefaults,
            sideBySide: userDefaults.object(forKey: Constants.UserDefaults.sideBySideListsEnabledKey) as? Bool ?? false,
            editorFraction: userDefaults.object(forKey: Constants.UserDefaults.windowEditorFractionKey) as? Double ?? 0.5
        )
        self.windowPaneLayout = windowPaneLayout
        self.activeWindowListPaneID = windowPaneLayout.listLeaves.first?.paneID ?? .primary
        self.windowTextScale = WindowTextScale.snapped(
            userDefaults.object(forKey: Constants.UserDefaults.windowTextScaleKey) as? Double
                ?? WindowTextScale.defaultScale
        )
        self.globalShortcut = Self.loadGlobalShortcut(from: userDefaults)
        self.accountProvider = accountProvider
        self.defaultAccountID = accountProvider?.defaultAccountID
        // Before the sessions: setting them assigns colors to new accounts.
        self.accountAppearances = AccountAppearanceStore.load(from: userDefaults)
        if let accountSessions, !accountSessions.isEmpty {
            self.accountSessions = Self.ordered(accountSessions, by: accountProvider)
            self.isSignedIn = accountSessions.contains { !$0.needsSignIn }
        } else {
            let sessions = Self.makeSessions(authService: authService, api: liveAPI, provider: accountProvider)
            self.accountSessions = sessions
            // The default account may need to sign in again while another
            // still works; the app then opens on the working one.
            self.isSignedIn = authService.isSignedIn
                || (sessions.count > 1 && sessions.contains { !$0.needsSignIn })
        }
        self.notesPreviewEnabled = userDefaults.object(
            forKey: Constants.UserDefaults.notesPreviewEnabledKey
        ) as? Bool ?? true
        self.markdownNotesEnabled = userDefaults.object(
            forKey: Constants.UserDefaults.markdownNotesEnabledKey
        ) as? Bool ?? true
        self.googleAccountProfile = authService.accountProfile
        if isSignedIn {
            restoreSavedTasks()
            restorePendingEdits()
            importWidgetCompletions()
        } else if accountProvider?.isKeychainLocked != true {
            // The widget can sign the app out by deleting the shared
            // credentials after Google rejects them; the signed-out
            // accounts' saved tasks must not stay on disk.
            // The edits still waiting do, as after any sign-out the user did
            // not ask for: `completeSignIn` gives them back to their account.
            taskCacheStore.clearAll()
        }
        networkMonitor?.start { [weak self] isSatisfied in
            self?.networkPathChanged(isSatisfied: isSatisfied)
        }
        assignMissingAccountAppearances()
        forgetStoredDefaults()
        self.settingsSync.host = self
        self.settingsSync.launched(onNewDevice: !isSignedIn && accountProvider?.isKeychainLocked != true && savedViews.isEmpty && accountAppearances.isEmpty
            && self.accountSessions.allSatisfy { $0.accountID == nil })
        self.settingsSync.watchSettings()
    }

    /// The session for `authService` followed by every other stored account,
    /// in the stored order. Only once `authService` knows its account: a
    /// sign-in still on the unqualified keys may be one of them.
    private static func makeSessions(
        authService: GoogleAuthService,
        api: any TasksAPIProtocol,
        provider: (any GoogleAccountProviding)?
    ) -> [GoogleAccountSession] {
        let base = GoogleAccountSession(auth: authService, api: api)
        guard let provider, let accountID = authService.accountID else { return [base] }
        return ordered([base] + provider.storedSessions(excluding: accountID), by: provider)
    }

    private static func ordered(
        _ sessions: [GoogleAccountSession],
        by provider: (any GoogleAccountProviding)?
    ) -> [GoogleAccountSession] {
        guard let order = provider?.accountOrder, !order.isEmpty else { return sessions }
        let rank = { (session: GoogleAccountSession) in
            session.accountID.flatMap { order.firstIndex(of: $0) } ?? order.count
        }
        // Stable: sessions the order does not know keep their place at the end.
        return sessions.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }

    private var signInTask: Task<Void, Never>?
    /// Retired when the app moves on, so a stale attempt cannot write back.
    private var signInGeneration = 0

    func signIn() {
        guard signInTask == nil, heldSignIn == nil, !isDemoMode, !isDisconnecting else { return }

        errorMessage = nil
        isLoading = true
        signInGeneration += 1
        let generation = signInGeneration
        signInTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.signInGeneration == generation {
                    self.isLoading = false
                    self.signInTask = nil
                }
            }
            do {
                try await authService.signIn()
                guard self.signInGeneration == generation else { return }
                self.accountSessions = Self.makeSessions(
                    authService: authService, api: liveAPI, provider: accountProvider
                )
                self.defaultAccountID = accountProvider?.defaultAccountID
                await self.completeSignIn(profile: authService.accountProfile)
            } catch {
                guard self.signInGeneration == generation else { return }
                self.errorMessage = "Sign in failed: \(error.localizedDescription)"
            }
        }
    }

    /// Swaps in sample data and marks the session signed in so the task UI
    /// renders. Takes over from a sign-in still in flight: an abandoned web
    /// authentication never resumes, so waiting for it would wait forever.
    func enterDemoMode() {
        guard !isDemoMode, !isSignedIn, heldSignIn == nil else { return }

        signInGeneration += 1
        signInTask?.cancel()
        signInTask = nil
        isLoading = false

        errorMessage = nil
        isDemoMode = true
        api = DemoTasksAPI()
        isSignedIn = true
        googleAccountProfile = nil
        Task { await loadTaskLists() }
    }

    /// Discards the sample data and returns to the signed-out screen, so a
    /// real sign-in afterwards talks to Google again.
    func exitDemoMode() {
        guard isDemoMode else { return }

        isDemoMode = false
        api = liveAPI
        // The demo saves no edits: any on disk are a real account's.
        clearSignedInState(unsyncedEdits: .untouched)
    }

    func signOut() {
        // Demo mode has no token to discard; "sign out" means "leave the demo".
        guard !isDemoMode else {
            exitDemoMode()
            return
        }

        let widgetCompletionIDs = widgetCompletionIDsOfSignOut()
        for session in accountSessions where session.auth !== authService {
            session.auth?.signOut()
        }
        authService.signOut(includingPendingSignIn: true)
        resetAccountSessions()
        clearSignedInState(unsyncedEdits: .deleted(widgetCompletionIDs: widgetCompletionIDs))
    }

    /// Back to the one session `authService` gives, signed out.
    /// Google refused the last sign-in during a background refresh, and iOS
    /// ended the app before a refresh on screen could sign out. Does it now:
    /// otherwise its reminders and saved tasks would stay.
    func finishLostSignIn() {
        guard !isSignedIn, !isDemoMode, authService.accountID != nil else { return }
        handleSignedOutError(APIError.unauthorized)
    }

    private func resetAccountSessions() {
        accountSessions = [GoogleAccountSession(auth: authService, api: liveAPI)]
        defaultAccountID = nil
    }

    /// Sign-out the user did not ask for (every account's session expired
    /// or was revoked): unsynced edits stay on disk for the same account's
    /// next sign-in.
    private func forceSignOut() {
        guard !isDemoMode else {
            exitDemoMode()
            return
        }
        // Revoking the access is what ended the session: that sign-out
        // finishes on its own.
        guard !isDisconnecting else { return }
        // Each account's queue, written while its account is still known.
        queueEverythingUnsent()
        savePendingEdits()
        for session in accountSessions where session.auth !== authService {
            session.auth?.signOut()
        }
        authService.signOut(includingPendingSignIn: true)
        resetAccountSessions()
        clearSignedInState(unsyncedEdits: .saved)
    }

    /// Moves what Google has not confirmed into the saved queue: the moves
    /// not sent yet, and the requests without an answer.
    private func queueEverythingUnsent() {
        enqueuePendingMoveBurst()
        queueUnsentMovesOffline()
        // Google may have these, or not: their retry finds out.
        for (order, request) in unansweredRequests.sorted(by: { $0.key < $1.key }) {
            queueForNextSignIn(
                request.edits,
                accountID: request.accountID,
                request: order,
                attempted: true,
                knownIDs: request.knownIDs
            )
        }
    }

    /// The app is about to quit: saves the edits still on their way to
    /// Google, and the tasks as shown, which are normally saved a moment
    /// after a change.
    func prepareForTermination() {
        guard isSignedIn, !isDemoMode, !isDisconnecting else { return }
        queueEverythingUnsent()
        guard taskCacheSaveTask != nil else { return }
        taskCacheSaveTask?.cancel()
        saveTaskCacheNow()
    }

    func disconnectGoogleAccount() async {
        guard !isDemoMode else {
            exitDemoMode()
            return
        }

        guard !isDisconnecting else { return }
        isDisconnecting = true
        var revocationSucceeded = true
        let widgetCompletionIDs = widgetCompletionIDsOfSignOut()
        for session in accountSessions where session.auth !== authService {
            if let auth = session.auth, !(await auth.disconnect()) {
                revocationSucceeded = false
            }
        }
        if !(await authService.disconnect()) {
            revocationSucceeded = false
        }
        authService.signOut(includingPendingSignIn: true)
        resetAccountSessions()
        clearSignedInState(unsyncedEdits: .deleted(widgetCompletionIDs: widgetCompletionIDs))
        isDisconnecting = false
        if !revocationSucceeded {
            errorMessage = "Signed out, but Google revocation failed. "
                + "Review access at myaccount.google.com/permissions."
        }
    }

    func refreshGoogleAccountProfileIfNeeded() async {
        guard isSignedIn, !isDemoMode, googleAccountProfile == nil else { return }
        let generation = sessionGeneration
        await authService.refreshAccountProfile()
        // If Google refused the sign-in, the profile is gone from the service.
        // Keep the email: the sign-out that follows saves unsent edits under it.
        guard generation == sessionGeneration, isSignedIn, authService.isSignedIn else { return }
        googleAccountProfile = authService.accountProfile
        publishAccountKeyToWidget()
        let hasClaimedEdits = claimKeptEdits()
        if importWidgetCompletions() || hasClaimedEdits { startPendingEditSync() }
    }

    // MARK: - Accounts

    /// Every account in the user's order; empty when signed out or in demo
    /// mode.
    var accounts: [AccountSummary] {
        guard isSignedIn, !isDemoMode else { return [] }
        let defaultID = defaultAccountID ?? accountSessions.first?.accountID
        return accountSessions.map { session in
            let id = session.accountID ?? AccountSummary.pendingID
            let appearance = accountAppearances[id]
            return AccountSummary(
                id: id,
                email: session.email,
                isDefault: id == defaultID,
                needsSignIn: session.needsSignIn,
                shortName: appearance?.shortName,
                colorHex: appearance?.colorHex,
                iconName: AccountIcon.resolved(appearance?.iconName)
            )
        }
    }

    var hasMultipleAccounts: Bool { accounts.count > 1 }

    /// Two or more accounts: lists are tagged, routed and grouped by account.
    private var isMultiAccount: Bool { !isDemoMode && accountSessions.count > 1 }

    /// True while Google's account chooser is open for Add Account.
    private(set) var isAddingAccount = false

    /// Why the last Add Account or Sign In Again failed, shown in Settings >
    /// Accounts where it was started. Cleared by the next attempt.
    private(set) var accountErrorMessage: String?

    /// Opens Google's account chooser and adds the account picked, or, when
    /// it is already here, replaces its sign-in (how "Sign in again" works).
    func addAccount() async {
        guard isSignedIn, !isDemoMode, !isAddingAccount, let accountProvider else { return }
        // A sign-in still on the unqualified keys would be overwritten by
        // the new one; it moves under its account within a few seconds.
        guard accountSessions.allSatisfy({ $0.accountID != nil }) else {
            accountErrorMessage = GoogleAccountError.accountNotReady.localizedDescription
            errorMessage = accountErrorMessage
            return
        }
        isAddingAccount = true
        defer { isAddingAccount = false }
        errorMessage = nil
        accountErrorMessage = nil
        do {
            let session = try await accountProvider.signInAccount()
            guard isSignedIn, let accountID = session.accountID else { return }
            if let index = accountSessions.firstIndex(where: { $0.accountID == accountID }) {
                let replaced = accountSessions[index]
                accountSessions[index] = session
                if replaced.auth === authService || index == 0 {
                    googleAccountProfile = session.auth?.accountProfile ?? googleAccountProfile
                }
            } else {
                accountSessions.append(session)
                applyAccountOrder(settingsSync.order(of: accountOrder, adding: accountID))
                // Changes kept when this account was signed out before, and
                // an old single queue naming it.
                moveSingleQueueFileToItsAccount()
                restorePendingEdits(of: session)
            }
            accountProvider.saveOrder(accountSessions.compactMap(\.accountID))
            defaultAccountID = accountProvider.defaultAccountID ?? defaultAccountID
            await loadTaskLists()
        } catch {
            guard isSignedIn else { return }
            accountErrorMessage = Self.addAccountFailureMessage(for: error)
            errorMessage = accountErrorMessage
        }
    }

    /// Google's consent screen lets each permission be left unticked; a
    /// sign-in without Google Tasks is refused, so say which box it needs.
    private static func addAccountFailureMessage(for error: Error) -> String {
        if case .missingTasksPermission = error as? GoogleAuthError {
            return "That account didn't give TaskMenu access to Google Tasks. Choose Add Account again "
                + "and, on Google's screen, tick the box that lets TaskMenu see and edit your tasks."
        }
        return "Adding the account failed: \(error.localizedDescription)"
    }

    /// "Sign in again" on an account whose sign-in expired: Google's chooser,
    /// where the user picks that account.
    func reauthenticateAccount(_ accountID: String) async {
        await addAccount()
    }

    /// Signs one account out and revokes its access; the others keep
    /// working. Removing the last account is Disconnect.
    func removeAccount(_ accountID: String) async {
        guard !isDemoMode,
              let index = accountSessions.firstIndex(where: { $0.accountID == accountID })
        else { return }
        guard accountSessions.count > 1 else {
            await disconnectGoogleAccount()
            return
        }

        // Its unsynced changes and saved tasks go with it (Settings warned).
        let leaving = accountSessions[index]
        pendingEdits = PendingEditQueue(edits: pendingEdits.edits.filter { self.session(for: $0) !== leaving })
        pendingEditConflicts.removeAll { self.session(for: $0.edit) === leaving }
        pendingEditStore.clear(accountID: accountID)
        taskCacheStore.clear(accountID: accountID)
        let widgetCompletionIDs = Set(
            widgetPendingCompletions.read().filter { isCompletion($0, of: leaving) }.map(\.id)
        )
        for id in widgetCompletionIDs { takenWidgetCompletions[id] = nil }
        widgetPendingCompletions.remove(ids: widgetCompletionIDs)

        // Before its look goes, or the other devices would lose it too.
        settingsSync.accountRemoved(accountID)
        let session = accountSessions.remove(at: index)
        accountAppearances[accountID] = nil
        AccountAppearanceStore.save(accountAppearances, to: userDefaults)
        let listIDs = taskLists.filter { $0.accountID == accountID }.map(\.id)
        let taskIDsByListID = listIDs.map { ($0, taskCacheByListID[$0]?.map(\.id) ?? []) }
        dropLists(listIDs)
        if index == 0 {
            googleAccountProfile = accountSessions.first?.auth?.accountProfile
        }

        let revoked: Bool
        if let accountProvider {
            revoked = await accountProvider.removeAccount(session)
            defaultAccountID = accountProvider.defaultAccountID
        } else {
            revoked = await session.auth?.disconnect() ?? true
        }
        if defaultAccountID == accountID {
            defaultAccountID = accountSessions.first?.accountID
        }

        let dueDateNotificationService = dueDateNotificationService
        enqueueNotificationWork {
            for (listID, taskIDs) in taskIDsByListID where !taskIDs.isEmpty {
                await dueDateNotificationService.removeNotifications(forTaskIDs: taskIDs, inListID: listID)
            }
            // Also lists not known here: those of an expired sign-in are hidden.
            await dueDateNotificationService.removeNotifications(forAccountID: accountID)
        }
        if !revoked {
            errorMessage = "Removed, but Google revocation failed. "
                + "Review access at myaccount.google.com/permissions."
        }
        await refreshTasks()
    }

    // MARK: - Account colors and short names

    /// Each account's color and short name, keyed by account ID.
    private(set) var accountAppearances: [String: AccountAppearance] = [:] {
        didSet { publishAccountLooksToWidget() }
    }

    func setAccountShortName(_ name: String, for accountID: String) {
        updateAppearance(of: accountID) { $0.shortName = AccountShortName.normalized(name) }
    }

    func setAccountIcon(_ name: String, for accountID: String) {
        let resolved = AccountIcon.resolved(name)
        updateAppearance(of: accountID) { $0.iconName = resolved == AccountIcon.defaultName ? nil : resolved }
    }

    func setAccountColor(_ hex: String, for accountID: String) {
        updateAppearance(of: accountID) { $0.colorHex = hex.uppercased() }
    }

    /// The short name, else the email, of `accountID`.
    func accountDisplayName(forAccountID accountID: String) -> String? {
        accountAppearances[accountID]?.shortName
            ?? accountSessions.first { $0.accountID == accountID }?.email
    }

    /// The account a pane's list belongs to, when there are two or more;
    /// its header then shows the account.
    func paneAccount(_ pane: TaskListPane) -> AccountSummary? {
        guard isMultiAccount else { return nil }
        let accountID: String?
        if pane.selectedViewID != nil {
            // A view of one account names it once, in the header; a view
            // that mixes accounts names them on each row instead.
            guard let resolution = viewResolution(in: pane), !resolution.spansAccounts else { return nil }
            accountID = resolution.lists.first?.accountID
        } else {
            accountID = pane.selectedListId.flatMap { listID in taskLists.first { $0.id == listID }?.accountID }
        }
        guard let accountID else { return nil }
        return accounts.first { $0.id == accountID }
    }

    private func updateAppearance(of accountID: String, _ change: (inout AccountAppearance) -> Void) {
        guard accountSessions.contains(where: { $0.accountID == accountID }) else { return }
        var appearance = accountAppearances[accountID]
            ?? AccountAppearance(colorHex: AccountPalette.nextColor(used: accountAppearances.values.map(\.colorHex)))
        change(&appearance)
        accountAppearances[accountID] = appearance
        AccountAppearanceStore.save(accountAppearances, to: userDefaults)
    }

    /// Gives every account without a look the first unused palette color,
    /// and saves it, so colors never shift as accounts come and go.
    private func assignMissingAccountAppearances() {
        var changed = false
        for accountID in accountSessions.compactMap(\.accountID) where accountAppearances[accountID] == nil {
            let used = accountAppearances.values.map(\.colorHex)
            accountAppearances[accountID] = AccountAppearance(colorHex: AccountPalette.nextColor(used: used))
            changed = true
        }
        if changed {
            AccountAppearanceStore.save(accountAppearances, to: userDefaults)
        }
    }

    func moveAccount(_ accountID: String, to index: Int) {
        guard let from = accountSessions.firstIndex(where: { $0.accountID == accountID }) else { return }
        var sessions = accountSessions
        let session = sessions.remove(at: from)
        sessions.insert(session, at: min(max(index, 0), sessions.count))
        reorderAccounts(sessions)
    }

    /// Saved first: changing `accountSessions` reloads the widgets, which
    /// read the saved order.
    private func reorderAccounts(_ sessions: [GoogleAccountSession]) {
        accountProvider?.saveOrder(sessions.compactMap(\.accountID))
        accountSessions = sessions
        sortTaskListsByAccount()
    }

    func setDefaultAccount(_ accountID: String) {
        guard accountSessions.contains(where: { $0.accountID == accountID }) else { return }
        accountProvider?.setDefaultAccount(accountID)
        defaultAccountID = accountID
    }

    /// Lists a task in `pane` can move to: the other lists of the same
    /// account. Google Tasks cannot move a task between accounts.
    func moveDestinationLists(in pane: TaskListPane) -> [TaskList] {
        guard let selectedID = pane.selectedListId else { return [] }
        let accountID = taskLists.first { $0.id == selectedID }?.accountID
        return ordinaryLists.filter { $0.id != selectedID && $0.accountID == accountID }
    }

    func accountEmail(forListID listID: String) -> String? {
        session(forListID: listID)?.email
    }

    /// The value stored for a pane's selected list: `accountID:listID`, or
    /// the plain list ID for a list without an account.
    static func persistedListSelection(listID: String, accountID: String?) -> String {
        guard let accountID, GoogleAccountKeychain.isValidAccountID(accountID) else { return listID }
        return "\(accountID):\(listID)"
    }

    /// The list ID and account ID in a stored selection. A value stored
    /// before accounts existed is a plain list ID.
    static func parsePersistedListSelection(_ value: String) -> (listID: String, accountID: String?) {
        guard let colon = value.firstIndex(of: ":") else { return (value, nil) }
        let accountID = String(value[..<colon])
        let listID = String(value[value.index(after: colon)...])
        guard GoogleAccountKeychain.isValidAccountID(accountID), !listID.isEmpty else { return (value, nil) }
        return (listID, accountID)
    }

    private func session(forListID listID: String) -> GoogleAccountSession? {
        // A settings list can be hidden while something typed there is saved.
        guard let accountID = taskLists.first(where: { $0.id == listID })?.accountID
            ?? settingsSync.accountID(ofSettingsList: listID) else { return nil }
        return accountSessions.first { $0.accountID == accountID }
    }

    /// Whether `session`'s account was removed since a request of it began.
    /// The answer is then nobody's: the lists and edits went with the account.
    private func wasRemoved(_ session: GoogleAccountSession?) -> Bool {
        guard let session else { return false }
        return !accountSessions.contains { $0 === session }
    }

    /// The accounts of lists that left with a removed account or an expired
    /// sign-in. A screen still open on one may save what was typed there.
    @ObservationIgnored private var accountIDByDroppedListID: [String: String] = [:]

    /// Whether `listID` belonged to an account that was removed.
    private func wasRemoved(listID: String) -> Bool {
        guard session(forListID: listID) == nil, let accountID = accountIDByDroppedListID[listID] else { return false }
        return !accountSessions.contains { $0.accountID == accountID }
    }

    /// Whether `listID` left with an account that was removed or has to sign
    /// in again. `api(forListID:)` would ask another account for it.
    private func hasNoAccount(listID: String) -> Bool {
        session(forListID: listID) == nil && accountIDByDroppedListID[listID] != nil
    }

    /// The Tasks client for `listID`'s account. Demo mode, one account, and
    /// lists without an account use the client the app started with.
    private func api(forListID listID: String) -> any TasksAPIProtocol {
        guard !isDemoMode else { return api }
        return (session(forListID: listID) ?? accountSessions.first)?.api ?? api
    }

    /// Lists grouped by account in the accounts' order, each account's lists
    /// in Google's order.
    private func sortTaskListsByAccount() {
        guard isMultiAccount else { return }
        let order = accountSessions.map(\.accountID)
        let rank = { (list: TaskList) in order.firstIndex(of: list.accountID) ?? order.count }
        taskLists = taskLists.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }

    /// Forgets lists of an account that left or needs to sign in again, and
    /// moves the panes off them.
    private func dropLists(_ listIDs: [String]) {
        guard !listIDs.isEmpty else { return }
        let dropped = Set(listIDs)
        for list in taskLists where dropped.contains(list.id) {
            accountIDByDroppedListID[list.id] = list.accountID
        }
        taskLists.removeAll { dropped.contains($0.id) }
        for listID in listIDs {
            taskCacheByListID[listID] = nil
            partiallyCachedListIDs.remove(listID)
        }
        taskStateGeneration += 1
        reconcilePaneSelections()
        publishCatalogToWidget()
    }

    private func isAuthorizationError(_ error: Error) -> Bool {
        switch error as? APIError {
        case .unauthorized, .insufficientScope: true
        default: false
        }
    }

    /// One account's sign-in expired or was revoked: hide its lists and
    /// show it as needing to sign in again; the others keep working. When
    /// none is left working, sign out as with a single account.
    private func expireAccount(_ session: GoogleAccountSession, error: Error) {
        // Moves not confirmed yet wait with the account's other edits.
        enqueuePendingMoveBurst()
        queueUnsentMovesOffline()
        session.needsSignIn = true
        if let accountID = session.accountID {
            dropLists(taskLists.filter { $0.accountID == accountID }.map(\.id))
        }
        guard accountSessions.contains(where: { !$0.needsSignIn }) else {
            handleSignedOutError(error)
            return
        }
        let name = session.email ?? "A Google account"
        if case .insufficientScope = error as? APIError {
            errorMessage = "\(name) didn't allow access to Google Tasks. Sign in again in Settings."
        } else {
            errorMessage = "\(name) needs to sign in again. Open Settings > Accounts."
        }
    }

    /// Fetches every working account's lists, in the accounts' order.
    /// Accounts whose sign-in expired are marked and skipped; an account
    /// that fails for another reason keeps the lists it had.
    private func loadTaskListsFromEveryAccount() async {
        var lists: [TaskList] = []
        var expired: [(GoogleAccountSession, Error)] = []
        var otherError: Error?
        for session in accountSessions where !session.needsSignIn {
            do {
                let fetched = try await session.api.listTaskLists()
                guard isSignedIn else { return }
                let shown = settingsSync.hidingSettingsLists(fetched, accountID: session.accountID)
                lists += shown.map { list in
                    var list = list
                    list.accountID = session.accountID
                    return list
                }
            } catch {
                guard isSignedIn else { return }
                if isAuthorizationError(error) {
                    expired.append((session, error))
                } else {
                    otherError = error
                    lists += taskLists.filter { $0.accountID != nil && $0.accountID == session.accountID }
                }
            }
        }
        // An account removed during the fetch must not come back.
        let present = Set(accountSessions.compactMap(\.accountID))
        let expiredIDs = Set(expired.compactMap(\.0.accountID))
        let previousLists = taskLists.filter { list in !(list.accountID.map(expiredIDs.contains) ?? false) }
        // A list created meanwhile is not on Google yet: keep it, unless its
        // account's own lists were kept above.
        let fetchedIDs = Set(lists.map(\.id))
        lists += previousLists.filter { isPending(listID: $0.id) && !fetchedIDs.contains($0.id) }
        taskLists = lists.filter { $0.accountID.map(present.contains) ?? true }
        sortTaskListsByAccount()
        removeReminders(ofListsGoneFrom: previousLists)
        for (session, error) in expired where !wasRemoved(session) {
            expireAccount(session, error: error)
        }
        guard isSignedIn else { return }
        if let otherError {
            handleError(otherError)
        } else {
            // Every working account answered: Google's copy replaces the
            // saved one.
            savedTasksDate = nil
            // Each restored list's tasks stay the saved copy until they are
            // fetched too.
            savedOnlyListIDs.formIntersection(taskLists.map(\.id))
            lastRequestFailedOffline = false
        }
        reconcilePaneSelections()
        publishCatalogToWidget()
        scheduleTaskCacheSave()
        await refreshTasks()
        scheduleMenuBarCountRefresh()
    }
    /// What a sign-out does with the edits Google has not received.
    private enum UnsyncedEditsOnSignOut {
        /// With them go these widget completions.
        case deleted(widgetCompletionIDs: Set<UUID>)
        /// Kept for the same account's next sign-in: the caller saved each
        /// account's queue while the accounts were still known.
        case saved
        /// The store is not this session's (leaving the demo).
        case untouched
    }

    private func clearSignedInState(unsyncedEdits: UnsyncedEditsOnSignOut) {
        discardPendingMoves()
        stopMenuBarCountRefresh()
        settingsSync.sessionEnded()
        isSignedIn = false
        googleAccountProfile = nil
        taskLists = []
        for pane in allPanes {
            // Also drops the stored id: the next account must not open on a
            // list belonging to the one that just signed out.
            setSelectedList(nil, in: pane)
            pane.tasks = []
            pane.searchText = ""
            pane.isLoading = false
            pane.taskLoadRequestID += 1
        }
        hasCompletedInitialTaskLoad = false
        taskCacheByListID = [:]
        partiallyCachedListIDs = []
        taskStateGeneration += 1
        savedTasksDate = nil
        tasksUpdatedDate = nil
        savedOnlyListIDs = []
        staleListIDs = []
        taskSavedAtByListID = [:]
        // A pending save would write the signed-out account's tasks back.
        taskCacheSaveTask?.cancel()
        taskCacheSaveTask = nil
        taskCacheStore.clearAll()
        // Unsynced edits belong to the account that is leaving. A replay in
        // flight sees the new generation and stops after its current request.
        sessionGeneration += 1
        pendingEditInFlightID = nil
        idsCreatedHere = []
        unansweredRequests = [:]
        resumeUnansweredRequestWaiters()
        failedRequestOrders = [:]
        pendingEditSyncTask?.cancel()
        pendingEdits = PendingEditQueue()
        syncedTaskIDs = [:]
        syncedListIDs = [:]
        accountIDByDroppedListID = [:]
        pendingEditConflicts = []
        pendingEditSyncProgress = nil
        pendingSignOut = nil
        lastRequestFailedOffline = false
        if case .deleted(let widgetCompletionIDs) = unsyncedEdits {
            pendingEditStore.clearAll()
            widgetPendingCompletions.remove(ids: widgetCompletionIDs)
            // Another account's stay: only its owner can decide about them.
            if !keptEdits.isEmpty { saveOnlyKeptEdits() }
        }
        keptEdits = []
        wroteSingleQueueFile = false
        otherAccountEdits = nil
        heldSignIn = nil
        takenWidgetCompletions = [:]
        // Unconditional: sign-out, disconnect, and demo exit all funnel
        // through this method, and `isDemoMode` is always false by the time
        // this body runs (`exitDemoMode()` clears it before calling this),
        // so this never has a chance to publish sample data — it only ever
        // wipes real (or already-empty) shared state.
        widgetSnapshotPublisher.clear()
        newTaskListID = nil
        userDefaults.removeObject(forKey: Constants.UserDefaults.newTaskListIDKey)
        // Enqueue on the notification chain so the removal deterministically
        // runs after any sync already in flight; post-sign-out continuations
        // re-check `isSignedIn` before enqueueing new syncs.
        let dueDateNotificationService = dueDateNotificationService
        enqueueNotificationWork {
            await dueDateNotificationService.removeAllNotifications()
        }
    }

    func bootstrapSignedInState() async {
        // Not gated on `selectedListId`: a pane restored from defaults already
        // has one before its account's lists have ever been fetched.
        guard isSignedIn, taskLists.isEmpty || savedTasksDate != nil, !isLoading else { return }
        await loadTaskLists()
    }

    func loadTaskLists() async {
        // Google's copy would hide edits it has not received yet: send them
        // first; the replay reloads once the queue is empty. With no lists
        // yet (a sign-in that found kept edits), those are fetched before,
        // so a sync that stops early leaves more than a spinner.
        let hasEditsToSend = !isDemoMode && hasReplayableEdits
        if hasEditsToSend, !taskLists.isEmpty {
            startPendingEditSync()
            return
        }
        isLoading = true
        defer {
            isLoading = false
            if isSignedIn {
                hasCompletedInitialTaskLoad = true
            }
        }
        // Debug "Force Offline": Google is not asked; the saved copy stays,
        // with the status line a launch with no connection shows.
        if isPathForcedDown, !isDemoMode {
            return
        }
        if isMultiAccount {
            await loadTaskListsFromEveryAccount()
            if hasEditsToSend { startPendingEditSync() }
            return
        }
        do {
            let session = isDemoMode ? nil : accountSessions.first
            var lists = try await (session?.api ?? api).listTaskLists()
            // Discard the response when the user signed out during the fetch
            // so stale lists cannot repopulate signed-out state.
            guard isSignedIn else { return }
            if !isDemoMode { lists = settingsSync.hidingSettingsLists(lists, accountID: session?.accountID) }
            if let accountID = session?.accountID {
                for index in lists.indices {
                    lists[index].accountID = accountID
                }
            }
            let previousLists = taskLists
            // A list created meanwhile is not on Google yet: keep it.
            taskLists = lists + taskLists.filter { isPending(listID: $0.id) }
            sortTaskListsByAccount()
            removeReminders(ofListsGoneFrom: previousLists)
            savedTasksDate = nil
            // Each restored list's tasks stay the saved copy until they are
            // fetched too.
            savedOnlyListIDs.formIntersection(taskLists.map(\.id))
            lastRequestFailedOffline = false
            reconcilePaneSelections()
            publishCatalogToWidget()
            scheduleTaskCacheSave()
            let hasClaimedEdits = claimKeptEdits()
            if importWidgetCompletions() || hasClaimedEdits || hasEditsToSend {
                startPendingEditSync()
                return
            }
            if !keptEdits.isEmpty {
                // The account's email settles whose they are.
                Task { [weak self] in await self?.refreshGoogleAccountProfileIfNeeded() }
            }
            await refreshTasks()
            // Spawned, not awaited: the visible load returns as fast as before
            // while the other lists fill in for the menu-bar count.
            scheduleMenuBarCountRefresh()
        } catch {
            guard isSignedIn else { return }
            handleError(error)
        }
    }

    /// Points every pane at a list that still exists, and is called every time
    /// `taskLists` is replaced. A pane holding a list that is gone — deleted
    /// from the Google Tasks website, or restored from defaults for an account
    /// that no longer has it — would otherwise keep asking for it and only
    /// recover on relaunch.
    private func reconcilePaneSelections() {
        identifyAccountOfSavedViews()
        // A pane on a deleted view goes back to a list; one on a view
        // follows its lists (a whole account picks up new ones).
        for pane in allPanes where pane.selectedViewID != nil {
            if savedView(in: pane) == nil {
                setSelectedList(nil, in: pane)
                pane.tasks = []
            } else {
                rebuildView(in: pane)
            }
        }
        let knownListIDs = Set(taskLists.map(\.id))
        if let id = primaryPane.selectedListId, !knownListIDs.contains(id) {
            setSelectedList(nil, in: primaryPane)
            primaryPane.tasks = []
        }
        if primaryPane.selectedListId == nil, primaryPane.selectedViewID == nil, let first = taskLists.first {
            setSelectedList(first.id, in: primaryPane)
            showCachedTasks(of: first.id, in: primaryPane)
        }
        ensureSecondaryPaneSelection()
        // The window's other list panes: a list that is gone is dropped and
        // replaced like the secondary's. The visible-pane load fetches them.
        for pane in windowListPanes where pane.id != .primary && pane.selectedViewID == nil {
            if let id = pane.selectedListId, !knownListIDs.contains(id) {
                setSelectedList(nil, in: pane)
                pane.tasks = []
            }
            seedWindowListPane(pane, after: primaryPane.selectedListId, refreshing: false)
        }
        // Selections stored before accounts (a plain list ID) are rewritten
        // with their account once the lists are known.
        for pane in allPanes {
            guard let listId = pane.selectedListId, knownListIDs.contains(listId) else { continue }
            let value = Self.persistedListSelection(
                listID: listId,
                accountID: taskLists.first { $0.id == listId }?.accountID
            )
            let key = Self.selectedListIdKey(for: pane.id)
            if userDefaults.string(forKey: key) != value {
                userDefaults.set(value, forKey: key)
            }
        }
    }

    /// Views made before Google said whose lists these are belong to that
    /// one account.
    private func identifyAccountOfSavedViews() {
        guard !isDemoMode, accountSessions.count == 1, let accountID = accountSessions[0].accountID,
              savedViews.contains(where: { $0.members.contains { $0.accountID == nil } })
        else { return }
        for index in savedViews.indices {
            for member in savedViews[index].members.indices where savedViews[index].members[member].accountID == nil {
                savedViews[index].members[member].accountID = accountID
            }
        }
        persistSavedViews()
    }

    /// Gives the secondary pane a list when it is shown and has none, or its
    /// list vanished: the one after the primary's, wrapping around (see
    /// `TaskListPane.defaultSecondaryListID`). Seeds its tasks from the cache
    /// so it is not blank until the load lands.
    private func ensureSecondaryPaneSelection() {
        guard sideBySideListsEnabled, !taskLists.isEmpty else { return }
        if secondaryPane.selectedViewID != nil { return }
        if let id = secondaryPane.selectedListId, taskLists.contains(where: { $0.id == id }) { return }
        setSelectedList(
            TaskListPane.defaultSecondaryListID(in: ordinaryLists, after: primaryPane.selectedListId),
            in: secondaryPane
        )
        if let listId = secondaryPane.selectedListId {
            showCachedTasks(of: listId, in: secondaryPane)
        } else {
            secondaryPane.tasks = []
        }
    }

    /// Assigns `pane`'s list and persists it, so the pane opens on the same
    /// list next launch. Clearing it removes the stored id rather than keeping
    /// one that reconciliation just rejected.
    private func setSelectedList(_ listId: String?, in pane: TaskListPane) {
        pane.selectedListId = listId
        pane.selectedViewID = nil
        pane.viewListIDByTaskID = [:]
        if let listId {
            let accountID = taskLists.first { $0.id == listId }?.accountID
            userDefaults.set(
                Self.persistedListSelection(listID: listId, accountID: accountID),
                forKey: Self.selectedListIdKey(for: pane.id)
            )
        } else {
            userDefaults.removeObject(forKey: Self.selectedListIdKey(for: pane.id))
        }
        if pane.id == .primary {
            publishDefaultListIDToWidget(listId)
        }
    }

    /// Shows what the app knows of `listId` in `pane` right away: the cached
    /// tasks, or an empty placeholder when the list has never been fetched.
    /// The placeholder is not the list, so in that case the list is marked
    /// like a move-seeded cache and no reminder sync reads it before the first
    /// load lands (a sync of an empty array would drop the list's pending and
    /// delivered reminders and re-fire today's once the real tasks arrive).
    private func showCachedTasks(of listId: String, in pane: TaskListPane) {
        if let cachedTasks = taskCacheByListID[listId] {
            pane.tasks = cachedTasks
        } else {
            pane.tasks = []
            partiallyCachedListIDs.insert(listId)
        }
    }

    /// Creates a task list from a trimmed, non-empty title, appends it to
    /// `taskLists`, and selects it in `pane` (the primary when nil). Blank
    /// titles are ignored. Failures surface through `errorMessage`; nothing is
    /// added optimistically, so there is no rollback. Returns the created
    /// list, or nil when nothing was created. Offline (or while edits wait)
    /// the list is created at once with a temporary id and queued.
    @discardableResult
    func createTaskList(title: String, in pane: TaskListPane? = nil, accountID: String? = nil) async -> TaskList? {
        guard !isDisconnecting else { return nil }
        let pane = pane ?? primaryPane
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty, isSignedIn, acceptsListTitle(trimmedTitle) else { return nil }
        // Settings may have removed it while the title was typed.
        if let accountID, !isDemoMode, !accountSessions.contains(where: { $0.accountID == accountID }) {
            errorMessage = Self.listAccountGoneMessage
            return nil
        }
        // The account asked for, else the one the pane shows, else the first.
        let targetSession: GoogleAccountSession? = isDemoMode ? nil
            : accountID.flatMap { id in accountSessions.first { $0.accountID == id } }
            ?? pane.selectedListId.flatMap(session(forListID:))
            ?? accountSessions.first
        if shouldQueueEdits {
            return createTaskListOffline(title: trimmedTitle, in: pane, accountID: targetSession?.accountID)
        }
        let request = nextRequestOrder()
        // Saved lists may miss some that Google has.
        let knownIDs = savedTasksDate == nil ? self.knownIDs(taskLists.map(\.id)) : nil
        do {
            var list = try await sendDirectly(
                request,
                edits: [.createList(listID: PendingEditQueue.makeTemporaryID(), title: trimmedTitle)],
                accountID: targetSession?.accountID,
                knownIDs: knownIDs
            ) { try await (targetSession?.api ?? api).createTaskList(title: trimmedTitle) }
            // Sign-out (or leaving the demo) during the request cleared the
            // lists; do not repopulate signed-out state.
            guard isSignedIn else { return nil }
            list.accountID = targetSession?.accountID
            noteCreatedHere(list.id)
            taskLists.removeAll { $0.id == list.id }
            taskLists.append(list)
            publishCatalogToWidget()
            scheduleTaskCacheSave()
            // A secondary pane that had no list yet (the account had none)
            // now has one to show.
            ensureSecondaryPaneSelection()
            sortTaskListsByAccount()
            await selectList(list.id, in: pane)
            return list
        } catch {
            guard isSignedIn, !(error is SessionEndedError) else { return nil }
            if canQueue(after: error) {
                markRequestFailedOffline()
                // The reply was lost, but a fetch has shown the list since.
                if let knownIDs, let arrived = taskLists.first(where: {
                    $0.title == trimmedTitle && $0.accountID == targetSession?.accountID
                        && !self.knownIDs(knownIDs).contains($0.id)
                }) {
                    noteCreatedHere(arrived.id)
                    await selectList(arrived.id, in: pane)
                    return arrived
                }
                return createTaskListOffline(
                    title: trimmedTitle,
                    in: pane,
                    accountID: targetSession?.accountID,
                    failedRequest: request,
                    knownIDs: knownIDs
                )
            }
            handleUnsavedEdit(
                error,
                [.createList(listID: PendingEditQueue.makeTemporaryID(), title: trimmedTitle)],
                request: request,
                session: targetSession
            )
            return nil
        }
    }

    static let listAccountGoneMessage = "List not created: its account is signed out."

    /// A list with the settings list's name would be hidden.
    private func acceptsListTitle(_ title: String) -> Bool {
        guard !isDemoMode, SettingsSync.isReserved(title: title) else { return true }
        errorMessage = "\u{201C}\(title)\u{201D} is the name of TaskMenu\u{2019}s own settings list. Choose another name."
        return false
    }

    /// Adds a list with a temporary id, selects it in `pane`, and queues its
    /// creation. Tasks added to it are queued against the temporary id.
    /// `failedRequest` is the order of the direct request that failed first.
    private func createTaskListOffline(
        title: String,
        in pane: TaskListPane,
        accountID: String?,
        failedRequest: Int? = nil,
        knownIDs: [String]? = nil
    ) -> TaskList {
        var list = TaskList(id: PendingEditQueue.makeTemporaryID(), title: title, selfLink: nil, updated: nil)
        list.accountID = accountID
        taskLists.append(list)
        sortTaskListsByAccount()
        taskCacheByListID[list.id] = []
        queueEdit(
            .createList(listID: list.id, title: title),
            accountID: accountID,
            failedRequest: failedRequest,
            knownIDs: knownIDs
        )
        ensureSecondaryPaneSelection()
        setSelectedList(list.id, in: pane)
        pane.tasks = []
        return list
    }

    // MARK: - Renaming and deleting lists

    /// The first account's default list, which Google refuses to delete.
    /// The Tasks API marks no list as the default; it always lists it first.
    /// With several accounts each has its own; see `isDefaultTaskList(_:)`.
    var defaultTaskListID: String? {
        isSignedIn ? taskLists.first?.id : nil
    }

    /// Whether `listID` is its account's default list: the first of that
    /// account's lists (`taskLists` keeps each account's lists in Google's
    /// order).
    func isDefaultTaskList(_ listID: String) -> Bool {
        guard isSignedIn, let list = taskLists.first(where: { $0.id == listID }) else { return false }
        guard isMultiAccount else { return taskLists.first?.id == listID }
        return taskLists.first { $0.accountID == list.accountID }?.id == listID
    }

    /// Whether `listID` can be renamed or deleted: only while Google is
    /// reachable (the offline queue does not carry list renames or deletes),
    /// not while its tasks are still the saved copy (`savedOnlyListIDs`),
    /// and not a list created offline that Google has not created yet. Never
    /// a settings list: the sync goes by its name, and Settings deletes it.
    /// Edits
    /// waiting for the list itself are sent first (`sendEdits(using:)`).
    func canManageTaskList(_ listID: String) -> Bool {
        isDemoMode || (!isOffline && !savedOnlyListIDs.contains(listID)
            && !isPending(listID: listID) && !PendingEditQueue.isTemporaryID(listID)
            && !settingsSync.isSettingsList(listID))
    }

    /// Whether `listID` can be deleted from the app right now: a known list
    /// other than the default one, not read-only (`canManageTaskList`), with
    /// no delete of it already in flight.
    func canDeleteTaskList(_ listID: String) -> Bool {
        isSignedIn
            && canManageTaskList(listID)
            && !isDefaultTaskList(listID)
            && taskLists.contains { $0.id == listID }
            && !taskListIDsBeingDeleted.contains(listID)
    }

    /// Renames `listID` to the trimmed `title` once Google confirms; the
    /// picker, the other pane and the widget catalog follow from
    /// `taskLists`, and the saved offline copy is saved again. Blank and
    /// unchanged titles are ignored, and so is a read-only list
    /// (`canManageTaskList`). Failures surface through `errorMessage` and
    /// leave the old title. Returns whether the list was renamed.
    @discardableResult
    func renameTaskList(_ listID: String, to title: String) async -> Bool {
        guard !isDisconnecting else { return false }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isSignedIn,
              canManageTaskList(listID),
              !trimmedTitle.isEmpty,
              !taskListIDsBeingDeleted.contains(listID),
              let current = taskLists.first(where: { $0.id == listID }),
              current.title != trimmedTitle,
              acceptsListTitle(trimmedTitle)
        else { return false }
        let session = self.session(forListID: listID)
        do {
            let renamed = try await api(forListID: listID).renameTaskList(listId: listID, title: trimmedTitle)
            // Sign-out during the request cleared the lists; a delete that
            // finished meanwhile removed this one.
            guard isSignedIn, let index = taskLists.firstIndex(where: { $0.id == listID }) else { return false }
            taskLists[index].title = renamed.title
            publishCatalogToWidget()
            // Or the next offline launch shows the old name.
            scheduleTaskCacheSave()
            return true
        } catch {
            guard isSignedIn else { return false }
            handleError(error, session: session)
            return false
        }
    }

    /// Fetches what deleting `listID` would remove, completed and hidden
    /// tasks included, just before the app asks for confirmation. Nil, with
    /// the error shown, when the fetch fails, and nil for a list that cannot
    /// be deleted, or that a queued edit still needs. Waiting edits are sent
    /// first, so the count is what Google will delete.
    func deletionSummary(forList listID: String) async -> TaskListDeletionSummary? {
        guard canDeleteTaskList(listID), await sendEdits(using: listID) else { return nil }
        let session = self.session(forListID: listID)
        do {
            let tasks = try await api(forListID: listID).listTasks(listId: listID, showCompleted: true, showHidden: true)
            guard isSignedIn, let list = taskLists.first(where: { $0.id == listID }) else { return nil }
            return TaskListDeletionSummary(
                listID: listID,
                listTitle: list.title,
                taskCount: tasks.count,
                completedTaskCount: tasks.filter(\.isCompleted).count
            )
        } catch {
            guard isSignedIn else { return nil }
            handleError(error, session: session)
            return nil
        }
    }

    /// Deleting a list takes every task Google still has in it, also one
    /// already moved out of it on screen. Sends the queue when an edit in it
    /// uses `listID`, then says whether the list is free; if not, the error
    /// strip says why.
    private func sendEdits(using listID: String) async -> Bool {
        if pendingEdits.usesList(listID), !isOffline {
            await syncPendingEdits()
        }
        guard isSignedIn, canDeleteTaskList(listID) else { return false }
        let isInUse = pendingEdits.usesList(listID)
            || unansweredRequests.values.contains { $0.listIDs.contains(listID) }
        if isInUse {
            errorMessage = "This list can’t be deleted yet: some changes to it are still waiting to sync."
        }
        return !isInUse
    }

    /// Lists with a delete request in flight, so a second confirmation (a
    /// double click, or the other pane) does not send another.
    private var taskListIDsBeingDeleted: Set<String> = []

    /// Deletes `listID` once Google confirms, never optimistically: then the
    /// list, its cached tasks and its reminders go, every pane showing it
    /// moves to the next list (the previous one for the last), and the
    /// widget catalog is republished. A hidden secondary pane holding it is
    /// cleared, so turning side by side on picks a list that exists, and the
    /// saved offline copy is saved again without it. On an error nothing
    /// changes and the error shows in the strip. The default
    /// list is refused without asking Google, and so is one that an edit
    /// still waiting to sync uses (`sendEdits(using:)`). Returns whether the list was
    /// deleted.
    @discardableResult
    func deleteTaskList(_ listID: String) async -> Bool {
        guard !isDisconnecting else { return false }
        guard canDeleteTaskList(listID), await sendEdits(using: listID) else { return false }
        taskListIDsBeingDeleted.insert(listID)
        defer { taskListIDsBeingDeleted.remove(listID) }
        let session = self.session(forListID: listID)
        do {
            try await api(forListID: listID).deleteTaskList(listId: listID)
        } catch {
            guard isSignedIn else { return false }
            handleError(error, session: session)
            return false
        }
        guard isSignedIn, let index = taskLists.firstIndex(where: { $0.id == listID }) else { return false }

        // In-flight loads and sweeps of the deleted list now discard their
        // results instead of writing it back into a pane or the cache.
        taskStateGeneration += 1
        taskLists.remove(at: index)
        taskCacheByListID[listID] = nil
        partiallyCachedListIDs.remove(listID)
        taskSavedAtByListID[listID] = nil
        savedOnlyListIDs.remove(listID)
        let nextListID = taskLists.isEmpty ? nil : taskLists[min(index, taskLists.count - 1)].id

        var listsToLoad: [(listID: String, pane: TaskListPane)] = []
        for pane in allPanes where pane.selectedListId == listID {
            pane.taskLoadRequestID += 1
            pane.isLoading = false
            let isVisible = visiblePanes.contains { $0 === pane }
            setSelectedList(isVisible ? nextListID : nil, in: pane)
            if isVisible, let nextListID {
                showCachedTasks(of: nextListID, in: pane)
                if !listsToLoad.contains(where: { $0.listID == nextListID }) {
                    listsToLoad.append((nextListID, pane))
                }
            } else {
                pane.tasks = []
            }
        }
        isLoading = allPanes.contains { $0.isLoading }
        // Views that include it show their other lists and a note.
        for pane in visiblePanes where pane.selectedViewID != nil {
            rebuildView(in: pane)
        }
        publishCatalogToWidget()
        // Or the next offline launch brings the deleted list back.
        scheduleTaskCacheSave()

        let dueDateNotificationService = dueDateNotificationService
        enqueueNotificationWork {
            await dueDateNotificationService.removeNotifications(forListID: listID)
        }

        // One load per list; it fills every visible pane now showing it.
        for (_, pane) in listsToLoad {
            await refreshTasks(in: pane)
        }
        return true
    }

    // MARK: - Menu-bar counter refresh

    /// Kicks off the account-wide fetch that keeps `menuBarPendingCount` covering
    /// every list, and makes sure the periodic loop is running. No-op when the
    /// other lists are not needed (`loadsEveryList`) or the app is signed out; a sweep already in flight is not
    /// duplicated. Never awaited by the callers on the visible load path.
    private func scheduleMenuBarCountRefresh(includingSelectedList: Bool = false) {
        guard loadsEveryList, isSignedIn else { return }
        startMenuBarCountRefreshLoopIfNeeded()
        guard menuBarCountRefreshTask == nil else { return }
        menuBarCountSweepID += 1
        let sweepID = menuBarCountSweepID
        menuBarCountRefreshTask = Task { [weak self] in
            guard let self else { return }
            // The older of two answers for one list could land last.
            await self.shownRefreshTask?.value
            await self.refreshMenuBarCounts(includingSelectedList: includingSelectedList)
            // Off → On (or sign-out → sign-in) cancels this sweep and may start
            // a new one before this task unwinds; only the current sweep may
            // free the slot, or the next tick would run a duplicate sweep
            // alongside the replacement.
            guard self.menuBarCountSweepID == sweepID else { return }
            self.menuBarCountRefreshTask = nil
        }
    }

    /// Whether an account-wide count sweep is currently fetching (test probe).
    var isMenuBarCountSweepInFlight: Bool { menuBarCountRefreshTask != nil }

    private func startMenuBarCountRefreshLoopIfNeeded() {
        guard loadsEveryList, menuBarCountRefreshLoop == nil else { return }
        // Reminders alone can wait longer than a number on screen.
        let interval = menuBarCounterMode == .off ? menuBarCountRefreshInterval * 3 : menuBarCountRefreshInterval
        menuBarCountRefreshLoop = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: interval)
                } catch {
                    return
                }
                guard let self, self.isSignedIn, self.loadsEveryList else { return }
                // Ticks refresh the selected list too, so a popover left closed
                // for hours does not pin a stale contribution.
                self.scheduleMenuBarCountRefresh(includingSelectedList: true)
            }
        }
    }

    private func stopMenuBarCountRefresh() {
        menuBarCountRefreshLoop?.cancel()
        menuBarCountRefreshLoop = nil
        menuBarCountRefreshTask?.cancel()
        menuBarCountRefreshTask = nil
    }

    /// Fetches each known list into `taskCacheByListID` for counting. Off the
    /// visible load path on purpose: never toggles `isLoading`, never sets
    /// `errorMessage` (failures are skipped), never bumps a pane's
    /// `taskLoadRequestID`, and never calls `handleError` (a background 401
    /// must not sign the user out; the next foreground refresh surfaces it).
    /// Each list captures the task-state generation before its request and
    /// discards the snapshot if anything was committed meanwhile, exactly like
    /// `refreshTasks()`. A list a visible pane shows is only written when
    /// `includingSelectedList` is true, every pane showing it was already
    /// showing it when the request started with no newer foreground load
    /// since, and the generation is unchanged; then those panes' `tasks` and
    /// the cache entry are replaced. Fetches are sequential on purpose (small
    /// N, no request burst).
    /// Returns whether every list was fetched and stored.
    @discardableResult
    private func refreshMenuBarCounts(includingSelectedList: Bool, notFetchedSince date: Date? = nil) async -> Bool {
        let shownIDs = visiblePanes.compactMap(\.selectedListId)
        let listIDs = taskLists.map(\.id).filter { listID in
            if let date, let fetched = taskSavedAtByListID[listID], fetched >= date { return false }
            return !settingsSync.isSettingsList(listID) || shownIDs.contains(listID)
        }
        return await fetchQuietly(listIDs, includingSelectedList: includingSelectedList) { $0.loadsEveryList }
    }

    /// The Mac's list picker opened: with the menu-bar count and the reminders
    /// both off, nothing else fetches the lists its numbers need. Only those
    /// never fetched, one by one; `onCount` runs after each.
    func fetchMissingPickerCounts(onCount: @MainActor () -> Void) async {
        // The older of two answers for one list could land last.
        await menuBarCountRefreshTask?.value
        onCount()
        for listID in ordinaryLists.map(\.id) where taskCacheByListID[listID] == nil && !PendingEditQueue.isTemporaryID(listID) {
            if await fetchQuietly([listID], includingSelectedList: false, while: { _ in true }) { onCount() }
        }
    }

    /// The fetches of `refreshMenuBarCounts` and `refreshShownQuietly`, while
    /// `isNeeded`. `skipsUnchanged` leaves a list Google sends unchanged
    /// alone: nothing to draw, save or hand to the widget.
    private func fetchQuietly(
        _ listIDs: [String],
        includingSelectedList: Bool,
        skipsUnchanged: Bool = false,
        while isNeeded: (AppState) -> Bool
    ) async -> Bool {
        var storedListIDs: Set<String> = []
        for listID in listIDs {
            guard isSignedIn, isNeeded(self), !Task.isCancelled else { return false }
            // Fetched lists would overwrite queued edits shown in the caches.
            // Those of an expired sign-in stay queued, but its lists are hidden.
            // Checked before each fetch: an edit may be queued during one.
            guard remindsAboutEveryList ? !hasReplayableEdits : pendingEdits.isEmpty,
                  !isPathForcedDown else { return false }
            let showingPanes = visiblePanes.filter { $0.selectedListId == listID }
            let wasShown = !showingPanes.isEmpty
            if wasShown && !includingSelectedList { continue }
            // The answer could predate the move; the next sweep has it.
            if hasUnconfirmedMove(in: listID) { continue }
            let generation = taskGeneration(of: listID)
            let requestIDsByPane = showingPanes.map { ($0, $0.taskLoadRequestID) }
            // Captured before the request for the same stale-write reason as
            // `loadTasks(for:into:)`.
            let requestStartedAt = Date()
            // Its account may have been removed since the sweep began.
            guard !hasNoAccount(listID: listID) else { continue }
            guard let fetched = try? await api(forListID: listID).listTasks(listId: listID) else { continue }
            guard isSignedIn, isNeeded(self), !Task.isCancelled,
                  taskGeneration(of: listID) == generation,
                  taskLists.contains(where: { $0.id == listID })
            else { continue }
            let nowShowingPanes = visiblePanes.filter { $0.selectedListId == listID }
            if !nowShowingPanes.isEmpty {
                guard includingSelectedList else { continue }
                // A pane that switched onto the list during the request, or
                // started a newer load, is served by the foreground path.
                let isCurrentForEveryPane = nowShowingPanes.allSatisfy { pane in
                    requestIDsByPane.contains { $0.0 === pane && $0.1 == pane.taskLoadRequestID }
                }
                guard isCurrentForEveryPane else { continue }
                for pane in nowShowingPanes where !skipsUnchanged || pane.tasks != fetched {
                    pane.tasks = fetched
                }
                tasksUpdatedDate = currentDate()
            } else if wasShown {
                // Was shown when the request started but not any more; the
                // list switch already loaded it through the foreground path.
                continue
            }
            if skipsUnchanged, taskCacheByListID[listID] == fetched, !partiallyCachedListIDs.contains(listID) {
                noteFetched(listID)
                storedListIDs.insert(listID)
                continue
            }
            cacheFetchedTasks(fetched, for: listID, requestStartedAt: requestStartedAt)
            storedListIDs.insert(listID)
            // One by one: iOS can end a background refresh at any list.
            // Not awaited: the first one can wait for the answer to the
            // notification question, and the count should not.
            if remindsAboutEveryList {
                enqueueNotificationWork { [weak self] in
                    await self?.performDueDateNotificationSync(forListID: listID)
                }
            }
        }
        dateViews(fetched: storedListIDs)
        return storedListIDs.count == listIDs.count
    }

    /// A view on screen is up to date once each of its lists was fetched, as
    /// after `loadView(in:)`.
    private func dateViews(fetched listIDs: Set<String>) {
        let isAnyUpToDate = visiblePanes.contains { pane in
            guard pane.selectedViewID != nil, let lists = viewResolution(in: pane)?.lists, !lists.isEmpty else { return false }
            return lists.allSatisfy { listIDs.contains($0.id) }
        }
        if isAnyUpToDate { tasksUpdatedDate = currentDate() }
    }

    /// Every `interval` while `isOnScreen`, brings the lists and views on
    /// screen up to date. Both apps start it once, at launch.
    func keepShownTasksFresh(every interval: Duration = .seconds(60), while isOnScreen: @escaping @MainActor () -> Bool) {
        shownRefreshLoop?.cancel()
        shownRefreshLoop = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: interval)
                } catch {
                    return
                }
                guard let self else { return }
                if isOnScreen() { await self.refreshShownQuietly() }
            }
        }
    }

    /// Fetches only the lists on screen, a view's lists included, as quietly
    /// as the count sweep. Waits for the next time when a load or a sweep is
    /// running already.
    func refreshShownQuietly() async {
        guard isSignedIn, !isDemoMode, !isLoading,
              shownRefreshTask == nil, menuBarCountRefreshTask == nil else { return }
        var listIDs: [String] = []
        for pane in visiblePanes {
            let shown = pane.selectedViewID == nil
                ? [pane.selectedListId].compactMap { $0 }
                : viewResolution(in: pane)?.lists.map(\.id) ?? []
            listIDs += shown.filter { !listIDs.contains($0) }
        }
        guard !listIDs.isEmpty else { return }
        let task = Task {
            _ = await fetchQuietly(listIDs, includingSelectedList: true, skipsUnchanged: true) { _ in true }
        }
        shownRefreshTask = task
        await task.value
        shownRefreshTask = nil
    }

    /// While the app is not on screen: sends waiting edits, then fetches every
    /// known list and updates its reminders. New lists wait for the next
    /// refresh on screen. The fetches show no error and sign nobody out;
    /// sending an edit with a revoked sign-in signs out as it does on screen.
    func refreshInBackground() async {
        guard isSignedIn, !isDemoMode else { return }
        // Sending edits ends with a fetch of every list: those are not asked
        // for twice.
        let started = hasReplayableEdits ? currentDate() : nil
        if hasReplayableEdits { await syncPendingEdits() }
        await settingsSync.sync()
        // One sweep at a time: an older answer must not replace a newer one.
        // The one after sending edits is waited for; one from the launch skips
        // the list on screen, so this refresh takes its place.
        if started != nil {
            await menuBarCountRefreshTask?.value
        } else {
            menuBarCountRefreshTask?.cancel()
            menuBarCountRefreshTask = nil
        }
        if await refreshMenuBarCounts(includingSelectedList: true, notFetchedSince: started), savedTasksDate != nil {
            savedTasksDate = currentDate()
        }
        // iOS suspends the app once this returns.
        await waitForNotificationWork()
        await waitForTaskCacheSave()
    }

    func refreshForMenuPresentation() async {
        guard isSignedIn, !isLoading else { return }

        // Opening the popover is a natural moment to retry: the path may
        // look fine while Google was unreachable a moment ago.
        if !isDemoMode, hasReplayableEdits {
            await syncPendingEdits()
            return
        }

        if taskLists.isEmpty || (selectedListId == nil && primaryPane.selectedViewID == nil) || savedTasksDate != nil {
            await loadTaskLists()
        } else {
            ensureSecondaryPaneSelection()
            await refreshTasks()
        }
    }

    /// Explicit refresh: fetches both active and completed tasks fresh from
    /// the server for every visible pane, one request per distinct list
    /// (concurrently when the panes show different lists).
    func refreshTasks() async {
        // Beside the tasks, which don't wait for it.
        settingsSync.syncSoon()
        // A fetch would otherwise overwrite an order Google does not have yet.
        await flushPendingMoves()
        for pane in visiblePanes where pane.selectedViewID != nil {
            await loadView(in: pane)
        }
        var listIDs: [String] = []
        for pane in visiblePanes {
            if let listId = pane.selectedListId, !listIDs.contains(listId) {
                listIDs.append(listId)
            }
        }
        guard !listIDs.isEmpty else { return }
        if listIDs.count == 1 {
            let listId = listIDs[0]
            await loadTasks(for: listId, into: visiblePanes.filter { $0.selectedListId == listId })
            return
        }
        // Two lists: fetch in parallel. `Task {}` inherits the main actor, so
        // the pane references never leave it.
        let loads = listIDs.map { listId in
            Task { [weak self] in
                guard let self else { return }
                await self.loadTasks(for: listId, into: self.visiblePanes.filter { $0.selectedListId == listId })
            }
        }
        for load in loads {
            await load.value
        }
    }

    /// Refreshes the list `pane` shows, applying the response to every visible
    /// pane showing that list as well.
    func refreshTasks(in pane: TaskListPane) async {
        await flushPendingMoves()
        if pane.selectedViewID != nil {
            await loadView(in: pane)
            return
        }
        guard let listId = pane.selectedListId else { return }
        var targets = visiblePanes.filter { $0.selectedListId == listId }
        if !targets.contains(where: { $0 === pane }) {
            targets.append(pane)
        }
        await loadTasks(for: listId, into: targets)
    }

    /// Guards the reload in `loadTasks`: the recovery refreshes the lists,
    /// which loads tasks again, and a second 404 must not recurse.
    private var isRecoveringFromMissingList = false

    /// One request for `listId`, applied to every pane in `targetPanes`
    /// through its own load token, so each pane's stale-load protection and
    /// loading flag work independently.
    private func loadTasks(for listId: String, into targetPanes: [TaskListPane]) async {
        // Same reason as `loadTaskLists()`: queued edits are sent first.
        if !isDemoMode, hasReplayableEdits {
            startPendingEditSync()
            return
        }
        if isPathForcedDown, !isDemoMode { return }
        // Captured before the request so the widget publisher can reject an
        // older overlapping fetch that happens to finish later; see
        // `cacheFetchedTasks(_:for:requestStartedAt:)`.
        let requestStartedAt = Date()
        let tokens = targetPanes.map { beginTaskLoad(for: listId, in: $0) }
        defer { tokens.forEach(finishTaskLoad) }
        do {
            let allTasks = try await api(forListID: listId).listTasks(listId: listId)
            // A change to this list or a sign-out during the fetch makes this snapshot
            // stale for the cache as well as the visible list; drop it. Every
            // token shares the generation captured before the request.
            guard tokens.first?.generation == taskGeneration(of: listId) else { return }
            // Google answered, so an earlier failed request no longer means offline.
            lastRequestFailedOffline = false
            cacheFetchedTasks(allTasks, for: listId, requestStartedAt: requestStartedAt)
            for token in tokens {
                applyLoadedTasks(allTasks, for: token)
            }
            if tokens.contains(where: isCurrentTaskLoad) {
                syncDueDateNotificationsIfNeeded()
            }
        } catch {
            // A 404 means the list is gone from the account — deleted from the
            // Google Tasks website while the app was running. Re-fetch the
            // lists so the panes move off it; asking again would fail the same
            // way until the next launch.
            if isMissingListError(error), isSignedIn, !isRecoveringFromMissingList {
                isRecoveringFromMissingList = true
                taskCacheByListID[listId] = nil
                partiallyCachedListIDs.remove(listId)
                await loadTaskLists()
                isRecoveringFromMissingList = false
                return
            }
            // Once, not per pane.
            if tokens.contains(where: isCurrentTaskLoad) {
                handleError(error, listID: listId)
            }
        }
    }

    /// Whether `error` says the list itself is gone, rather than the request
    /// failing for a reason a retry could survive.
    private func isMissingListError(_ error: Error) -> Bool {
        guard case let APIError.serverError(status, _) = error else { return false }
        return status == 404
    }

    /// `notes` and `due` (Google's date format) go out with the new task.
    @discardableResult
    func addTask(
        title: String,
        notes: String? = nil,
        due: String? = nil,
        in pane: TaskListPane? = nil,
        toList overrideListID: String? = nil,
        selectedTaskIDs: [String] = []
    ) async -> TaskItem? {
        guard !isDisconnecting else { return nil }
        let pane = pane ?? primaryPane
        // Outside a view a picked list still wins (e.g. a test or a caller
        // naming the list); in a view `addTarget` applies the view's rule.
        let target: String?
        if pane.selectedViewID == nil {
            // A list adds to itself, even before the catalog has loaded.
            target = overrideListID.flatMap { id in taskLists.first { $0.id == id }?.id } ?? pane.selectedListId
        } else {
            target = addTarget(in: pane, selectedTaskIDs: selectedTaskIDs, pickedListID: overrideListID)?.id
        }
        guard let listId = target else { return nil }
        // Without a date it would not show up in Today or Scheduled.
        let due = due ?? savedView(in: pane)?.show.newTaskDueDate(now: currentDate())
            .map { DateFormatting.formatGoogleTaskDueDate($0) }
        if shouldQueueEdit(to: listId) || shouldQueueCreate(in: listId) {
            return createTaskOffline(title: title, notes: notes, due: due, parentId: nil, in: listId)
        }
        let request = nextRequestOrder()
        let knownIDs = knownTaskIDs(in: listId)
        let create = PendingEdit.Kind.createTask(listID: listId, task: Self.newTask(title: title, notes: notes, due: due, parentId: nil))
        do {
            let task = try await sendDirectly(request, edits: [create], knownIDs: knownIDs) {
                try await api(forListID: listId).createTask(listId: listId, title: title, notes: notes, due: due)
            }
            guard isSignedIn else { return nil }
            noteCreatedHere(task.id)
            commitTaskChange(to: listId) { tasks in
                // A fetch may have shown it before the reply came.
                tasks.removeAll { $0.id == task.id }
                tasks.insert(task, at: 0)
            }
            syncDueDateNotificationsIfNeeded()
            return task
        } catch {
            guard isSignedIn, !(error is SessionEndedError) else { return nil }
            if canQueue(after: error) {
                markRequestFailedOffline()
                if let arrived = taskShownWithoutReply(
                    title: title, notes: notes, due: due, parentId: nil, in: listId, knownIDs: knownIDs
                ) {
                    return arrived
                }
                return createTaskOffline(
                    title: title,
                    notes: notes,
                    due: due,
                    parentId: nil,
                    in: listId,
                    failedRequest: request,
                    knownIDs: knownIDs
                )
            }
            handleUnsavedEdit(error, [create], request: request, listID: listId)
            return nil
        }
    }

    /// Shows a task with a temporary id where Google would put it (first
    /// among its siblings) and queues its creation. `failedRequest` is the
    /// order of the direct request that failed first, if there was one.
    private func createTaskOffline(
        title: String,
        notes: String? = nil,
        due: String? = nil,
        parentId: String?,
        in listId: String,
        failedRequest: Int? = nil,
        knownIDs: [String]? = nil
    ) -> TaskItem {
        let task = Self.newTask(title: title, notes: notes, due: due, parentId: parentId)
        commitTaskChange(to: listId) { tasks in
            tasks = tasksWithCreatedTask(task, in: tasks)
        }
        queueEdit(.createTask(listID: listId, task: task), failedRequest: failedRequest, knownIDs: knownIDs)
        if due != nil {
            enqueueNotificationWork { [weak self] in await self?.performDueDateNotificationSync() }
        }
        return task
    }

    /// A task Google does not have yet, with a temporary id.
    private static func newTask(
        title: String,
        notes: String? = nil,
        due: String? = nil,
        parentId: String?
    ) -> TaskItem {
        TaskItem(
            id: PendingEditQueue.makeTemporaryID(),
            title: title,
            notes: notes,
            status: .needsAction,
            due: due,
            selfLink: nil,
            parent: parentId,
            position: nil,
            updated: nil
        )
    }

    /// Creates a subtask under `parentId`. The Tasks API inserts a task that
    /// carries a parent and no `previous` as the parent's first child, and
    /// the existing siblings' positions can change server-side to make room,
    /// so the created task's returned position is not comparable with the
    /// stale sibling positions held locally: it can tie with, or sort after,
    /// the sibling it actually precedes on the server. The commit therefore
    /// places the task first among its siblings the way a move would,
    /// rewriting the sibling group's positions; the exact server positions
    /// reconcile on the next refresh.
    @discardableResult
    func addSubtask(title: String, parentId: String, in pane: TaskListPane? = nil) async -> TaskItem? {
        guard !isDisconnecting else { return nil }
        let parentId = currentTaskID(parentId)
        let pane = pane ?? primaryPane
        guard let listId = listID(ofTaskID: parentId, in: pane) else { return nil }
        if shouldQueueEdit(to: listId, changing: [parentId]) || shouldQueueCreate(in: listId) {
            return createTaskOffline(title: title, parentId: parentId, in: listId)
        }
        let request = nextRequestOrder()
        let knownIDs = knownTaskIDs(in: listId)
        let create = PendingEdit.Kind.createTask(listID: listId, task: Self.newTask(title: title, parentId: parentId))
        do {
            let task = try await sendDirectly(request, edits: [create], knownIDs: knownIDs) {
                try await api(forListID: listId).createTask(listId: listId, title: title, parentId: parentId)
            }
            guard isSignedIn else { return nil }
            noteCreatedHere(task.id)
            commitTaskChange(to: listId) { tasks in
                tasks.removeAll { $0.id == task.id }
                // File it under the parent that was asked for; the reorder
                // reads the parent off the task.
                var subtask = task
                subtask.parent = parentId
                tasks = tasksWithCreatedTask(subtask, in: tasks)
            }
            syncDueDateNotificationsIfNeeded()
            return task
        } catch {
            guard isSignedIn, !(error is SessionEndedError) else { return nil }
            if canQueue(after: error) {
                markRequestFailedOffline()
                if let arrived = taskShownWithoutReply(title: title, parentId: parentId, in: listId, knownIDs: knownIDs) {
                    return arrived
                }
                return createTaskOffline(
                    title: title,
                    parentId: parentId,
                    in: listId,
                    failedRequest: request,
                    knownIDs: knownIDs
                )
            }
            handleUnsavedEdit(error, [create], request: request, listID: listId)
            return nil
        }
    }

    // MARK: - Thank-you card

    var showsSupportCard: Bool { isSignedIn && !isDemoMode && supportCard.isShown }

    /// The tasks are opening, the only time the card may appear.
    func updateSupportCard() {
        #if !APP_STORE_BUILD
        guard isSignedIn, !isDemoMode else { return }
        supportCard.popoverOpened(at: currentDate())
        #endif
    }

    /// The card was answered, or a tip was left without it.
    func dismissSupportCard() {
        supportCard.answer()
    }

    private func countForSupportCard(isCompleted: Bool) {
        #if !APP_STORE_BUILD
        guard !isDemoMode else { return }
        supportCard.taskToggled(isCompleted: isCompleted)
        #endif
    }

    /// `knownListID` is the task's list where no pane shows it.
    func toggleTask(_ task: TaskItem, in pane: TaskListPane? = nil, listID knownListID: String? = nil) async {
        guard !isDisconnecting else { return }
        let task = withCurrentTaskIDs(task)
        let pane = pane ?? primaryPane
        guard let listId = knownListID ?? listID(ofTaskID: task.id, in: pane) else { return }
        // Hand over a pending Move burst first: its place is counted among
        // the open tasks, which this changes.
        enqueuePendingMoveBurst()
        // Toggle from the live value so a rapid second click on a stale row
        // snapshot reverses the first toggle instead of repeating it.
        let listTasks = tasks(in: listId)
        let original = listTasks.first(where: { $0.id == task.id }) ?? task
        // Stamped like Google will stamp it, so under Last modified the task
        // moves once, now, instead of again when the response lands.
        let modifiedAt = Date()
        var updated = original.stampedAsModified(at: modifiedAt)
        updated.isCompleted.toggle()

        // Completing a parent also completes its open subtasks, matching Google Tasks.
        // Un-completing a parent does not cascade.
        let cascadedChildren = updated.isCompleted
            ? tasksSortedByGooglePosition(listTasks.filter { $0.parent == original.id && !$0.isCompleted })
            : []
        let completedChildren = cascadedChildren.map { child in
            var completedChild = child.stampedAsModified(at: modifiedAt)
            completedChild.isCompleted = true
            return completedChild
        }

        // Optimistic update: immediately reflect in UI
        commitTaskChange(to: listId) { tasks in
            for optimisticTask in [updated] + completedChildren {
                if let index = tasks.firstIndex(where: { $0.id == optimisticTask.id }) {
                    tasks[index] = optimisticTask
                }
            }
        }

        countForSupportCard(isCompleted: updated.isCompleted)

        if shouldQueueEdit(to: listId, changing: [original.id] + cascadedChildren.map(\.id)) {
            queueEdit(.update(listID: listId, before: original, after: updated))
            for (child, completedChild) in zip(cascadedChildren, completedChildren) {
                queueEdit(.update(listID: listId, before: child, after: completedChild))
            }
            syncDueDateNotificationsIfNeeded()
            return
        }

        let request = nextRequestOrder()
        let childEdits = zip(cascadedChildren, completedChildren).map { child, completedChild in
            PendingEdit.Kind.update(listID: listId, before: child, after: completedChild)
        }
        let edits = [PendingEdit.Kind.update(listID: listId, before: original, after: updated)] + childEdits
        do {
            // The subtasks count as unanswered too: theirs are sent next.
            let result = try await sendDirectly(
                request,
                changing: [original.id] + cascadedChildren.map(\.id),
                edits: edits
            ) {
                try await api(forListID: listId).updateTask(listId: listId, taskId: original.id, task: updated)
            }
            guard isSignedIn else { return }
            // Update with server response
            commitSavedTask(result, to: listId)
        } catch {
            guard isSignedIn, !(error is SessionEndedError) else { return }
            if Self.endsSession(error) {
                handleUnsavedEdit(error, edits, request: request, listID: listId)
                return
            }
            if canQueue(after: error) {
                // Keep the optimistic completions; Google gets them later.
                markRequestFailedOffline()
                queueEdit(.update(listID: listId, before: original, after: updated), failedRequest: request)
                for (child, completedChild) in zip(cascadedChildren, completedChildren) {
                    queueEdit(
                        .update(listID: listId, before: child, after: completedChild),
                        failedRequest: request,
                        attempted: false
                    )
                }
                syncDueDateNotificationsIfNeeded()
                return
            }
            // Revert the optimistic completions on failure and skip the
            // cascaded child updates. Only the status field is rewound, and
            // only while it still holds the optimistic value, so edits
            // committed while the request was in flight survive the revert.
            countForSupportCard(isCompleted: original.isCompleted)
            commitTaskChange(to: listId) { tasks in
                revertOptimisticCompletion(from: updated, to: original, in: &tasks)
                for (child, completedChild) in zip(cascadedChildren, completedChildren) {
                    revertOptimisticCompletion(from: completedChild, to: child, in: &tasks)
                }
            }
            for task in [original] + cascadedChildren {
                rebaseQueuedUpdates(onto: task, in: listId)
            }
            handleUnsavedEdit(error, edits, request: request, listID: listId)
            return
        }

        for (index, completedChild) in completedChildren.enumerated() {
            do {
                let result = try await sendDirectly(
                    request,
                    changing: completedChildren[index...].map(\.id),
                    edits: Array(childEdits[index...])
                ) {
                    try await api(forListID: listId).updateTask(listId: listId, taskId: completedChild.id, task: completedChild)
                }
                guard isSignedIn else { return }
                commitSavedTask(result, to: listId)
            } catch {
                guard isSignedIn, !(error is SessionEndedError) else { return }
                if canQueue(after: error), let child = cascadedChildren.first(where: { $0.id == completedChild.id }) {
                    markRequestFailedOffline()
                    queueEdit(.update(listID: listId, before: child, after: completedChild), failedRequest: request)
                    continue
                }
                // Leave the optimistic completion in place; the next refresh reconciles
                handleUnsavedEdit(error, Array(childEdits[index...]), request: request, listID: listId)
                // The rest are queued, or can't be sent any more.
                guard isSignedIn, !Self.endsSession(error) else { return }
            }
        }
        syncDueDateNotificationsIfNeeded()
    }

    /// Saves an edited task. Pass `changesDeadline` when the edit sets, moves
    /// or clears the deadline; otherwise it is left as Google has it.
    /// `opened` is the copy an editor started from: only what differs from it
    /// is the user's change. The task may have been refreshed since, and when
    /// the same field changed there too, the replay asks which one to keep.
    /// `keepsDeadlineRefusal` leaves the message saying why the deadline of
    /// this same edit is missing.
    @discardableResult
    func updateTask(
        _ task: TaskItem,
        openedAs opened: TaskItem? = nil,
        changesDeadline: Bool = false,
        in pane: TaskListPane? = nil,
        openedInListID: String? = nil,
        keepsDeadlineRefusal: Bool = false
    ) async -> TaskSaveOutcome {
        guard !isDisconnecting else { return .failed }
        var task = withCurrentTaskIDs(task)
        let pane = pane ?? primaryPane
        // The request would go to another account.
        if let openedInListID, hasNoAccount(listID: syncedListIDs[openedInListID] ?? openedInListID) {
            errorMessage = "Changes to “\(task.title)” weren’t saved: its list is no longer here."
            return .failed
        }
        // The pane may show another list by now.
        let openedListID = openedInListID.map { syncedListIDs[$0] ?? $0 }.flatMap { listID in
            taskCacheByListID[listID]?.contains { $0.id == task.id } == true ? listID : nil
        }
        guard let listId = openedListID ?? listID(ofTaskID: task.id, in: pane) else { return .failed }
        // Taken now: by the time the request fails, the task on screen may
        // hold a newer change.
        var before = tasks(in: listId).first { $0.id == task.id } ?? task
        if !changesDeadline {
            // `task` may be an editor's older copy.
            task.deadline = (opened ?? before).deadline
        }
        if let opened = opened.map(withCurrentTaskIDs) {
            // A box unticked right after it was ticked: the list shows the tick
            // only once Google has answered it, and next to the older notes the
            // untick would be no change.
            if isSendingNotes(opened.notes, ofTaskID: task.id) {
                before.notes = opened.notes
            }
            let edited = task
            task = before.applyingChanges(from: opened, to: edited)
            // Differs where both changed the same field. With edits of the
            // task still queued, the other change was made here.
            let changedThere = edited.applyingChanges(from: opened, to: before)
            if !PendingEditQueue.hasSameFields(task, changedThere),
               !pendingEdits.edits.contains(where: { $0.taskID == task.id }) {
                await askAboutUpdate(from: opened, to: edited, showing: task, in: listId)
                return .saved
            }
        }
        if shouldQueueEdit(to: listId, changing: [task.id]) {
            await updateTaskOffline(task, before: before, in: listId)
            return .saved
        }
        let request = nextRequestOrder()
        let edits: [PendingEdit.Kind] = PendingEditQueue.hasSameFields(before, task)
            ? []
            : [.update(listID: listId, before: before, after: task)]
        do {
            let result = try await sendDirectly(
                request,
                changing: [task.id],
                edits: edits,
                accountID: session(forListID: listId)?.accountID
            ) { [task] in
                try await api(forListID: listId).updateTask(
                    listId: listId,
                    taskId: task.id,
                    task: task,
                    changesDeadline: changesDeadline
                )
            }
            guard isSignedIn else { return .failed }
            if !keepsDeadlineRefusal {
                clearDeadlineRefusal(in: pane)
            }
            commitSavedTask(result, to: listId)
            syncDueDateNotificationsIfNeeded()
            return .saved
        } catch {
            guard isSignedIn, !(error is SessionEndedError) else { return .failed }
            if canQueue(after: error) {
                markRequestFailedOffline()
                if let edit = edits.first {
                    queueEdit(edit, failedRequest: request)
                    showQueuedUpdates(of: task.id)
                }
                syncDueDateNotificationsIfNeeded()
                return .saved
            }
            // The API doesn't say which tasks repeat, so a deadline on one is
            // only found out here. Short, so the popover's strip shows it whole.
            if changesDeadline, task.deadline != nil, case APIError.serverError(400, let body) = error {
                let message = Self.deadlineRefusalMessage(body)
                // Nothing was saved: a sign-out waiting for it stops.
                pendingSignOut = nil
                errorMessage = message
                shownDeadlineRefusal = (message, pane)
                return .deadlineRefused
            }
            handleUnsavedEdit(error, edits, request: request, listID: listId)
            return .failed
        }
    }

    private static func deadlineRefusalMessage(_ body: String?) -> String {
        GoogleErrorText.isAboutRepeatingTask(body)
            ? "Repeating tasks can't have a deadline."
            : "Couldn't save: \(GoogleErrorText.message(in: body) ?? "Server error 400")"
    }

    /// Takes a refused deadline's message down once it no longer applies: a
    /// later save in `pane` went through, or another editor opens or this one
    /// closes there. An error that replaced it stays until dismissed.
    func clearDeadlineRefusal(in pane: TaskListPane) {
        guard let refusal = shownDeadlineRefusal, refusal.pane === pane else { return }
        if errorMessage == refusal.message {
            errorMessage = nil
        }
        shownDeadlineRefusal = nil
    }

    /// Queues an edit made on a copy older than the one on screen, of a field
    /// that changed since: against that older copy, so the replay finds the
    /// other device's change and asks instead of writing over it.
    private func askAboutUpdate(
        from opened: TaskItem,
        to edited: TaskItem,
        showing task: TaskItem,
        in listId: String
    ) async {
        commitTaskChange(to: listId) { tasks in
            if let index = tasks.firstIndex(where: { $0.id == task.id }) {
                tasks[index] = tasks[index].withFields(of: task)
            }
        }
        queueEdit(.update(listID: listId, before: opened, after: edited))
        syncDueDateNotificationsIfNeeded()
    }

    /// Whether a request without an answer yet writes `notes` to the task.
    private func isSendingNotes(_ notes: String?, ofTaskID taskID: String) -> Bool {
        unansweredRequests.values.contains { request in
            request.edits.contains { edit in
                guard case let .update(_, before, after) = edit else { return false }
                return after.id == taskID && after.notes == notes && before.notes != notes
            }
        }
    }

    /// Shows an edit at once and queues it against `before`.
    private func updateTaskOffline(_ task: TaskItem, before: TaskItem, in listId: String) async {
        commitTaskChange(to: listId) { tasks in
            if let index = tasks.firstIndex(where: { $0.id == task.id }) {
                // Only the fields: `task` may be an editor's older copy.
                tasks[index] = tasks[index].withFields(of: task)
            }
        }
        queueEdit(.update(listID: listId, before: before, after: task))
        syncDueDateNotificationsIfNeeded()
    }

    /// Saves an edit from a screen that may be closing, so nothing can come
    /// back to it: the edit is on disk when this returns and is then sent
    /// like one made offline. If Google refuses it, or the task changed or
    /// vanished there, it waits in Review. `before` is the task the edit was
    /// made on.
    func saveEdit(before: TaskItem, after: TaskItem, listID: String) {
        guard !isDisconnecting else { return }
        guard isSignedIn, !wasRemoved(listID: listID), !PendingEditQueue.hasSameFields(before, after) else { return }
        guard !isDemoMode else {
            Task { await updateTask(after) }
            return
        }
        commitTaskChange(to: listID) { tasks in
            if let index = tasks.firstIndex(where: { $0.id == after.id }) {
                tasks[index] = after
            }
        }
        queueEdit(.update(listID: listID, before: before, after: after))
        syncDueDateNotificationsIfNeeded()
    }

    /// Adds a task typed in a list the way `saveEdit` saves an edit. Google
    /// puts a new task first; `isLast` moves it after its open siblings.
    /// `added` gets the task, which has a temporary ID unless in demo mode.
    func saveNewTask(
        title: String,
        notes: String? = nil,
        due: Date? = nil,
        deadline: Date? = nil,
        parentID: String? = nil,
        listID: String,
        isLast: Bool = false,
        added: (@MainActor (TaskItem) -> Void)? = nil
    ) {
        guard isSignedIn, !isDisconnecting else { return }
        let listID = syncedListIDs[listID] ?? listID
        guard !wasRemoved(listID: listID) else { return }
        let parentID = parentID.map(currentTaskID)
        guard !isDemoMode else {
            Task {
                await addDemoTask(
                    title: title, notes: notes, due: due, deadline: deadline,
                    parentID: parentID, listID: listID, added: added
                )
            }
            return
        }
        let siblings = tasksSortedByGooglePosition(tasks(in: listID).filter { $0.parent == parentID && !$0.isCompleted })
        let task = createTaskOffline(
            title: title,
            notes: notes,
            due: due.map { DateFormatting.formatGoogleTaskDueDate($0) },
            parentId: parentID,
            in: listID
        )
        if isLast, let last = siblings.last, let reordered = tasksReorderedAfterMove(
            tasks(in: listID), movedTaskID: task.id, newParentID: parentID, previousTaskID: last.id
        ) {
            commitTaskChange(to: listID) { $0 = reordered }
            queueEdit(.move(
                listID: listID, task: task, parentID: parentID, previousID: last.id, destinationListID: nil
            ))
        }
        // Google takes a deadline only on a task it has.
        if deadline != nil, let created = tasks(in: listID).first(where: { $0.id == task.id }) {
            var edited = created
            edited.deadlineDate = deadline
            saveEdit(before: created, after: edited, listID: listID)
        }
        if let created = tasks(in: listID).first(where: { $0.id == task.id }) { added?(created) }
    }

    /// Demo mode has no queue, so there a new task is ready a moment later.
    private func addDemoTask(
        title: String, notes: String?, due: Date?, deadline: Date?, parentID: String?, listID: String,
        added: (@MainActor (TaskItem) -> Void)?
    ) async {
        let task = if let parentID {
            await addSubtask(title: title, parentId: parentID)
        } else {
            await addTask(
                title: title, notes: notes, due: due.map { DateFormatting.formatGoogleTaskDueDate($0) }, toList: listID
            )
        }
        guard var task else { return }
        if deadline != nil || (parentID != nil && (notes != nil || due != nil)) {
            task.notes = notes
            task.dueDate = due
            task.deadlineDate = deadline
            await updateTask(task, changesDeadline: deadline != nil)
        }
        added?(task)
    }

    func deleteTask(_ task: TaskItem, in pane: TaskListPane? = nil) async {
        guard !isDisconnecting else { return }
        let task = withCurrentTaskIDs(task)
        let pane = pane ?? primaryPane
        guard let listId = listID(ofTaskID: task.id, in: pane) else { return }
        if shouldQueueEdit(to: listId, changing: [task.id]) {
            await deleteTaskOffline(task, in: listId)
            return
        }
        let request = nextRequestOrder()
        let known = tasks(in: listId).first { $0.id == task.id } ?? task
        let edits = [PendingEdit.Kind.delete(listID: listId, task: known)]
        do {
            try await sendDirectly(request, changing: [task.id], edits: edits) {
                try await api(forListID: listId).deleteTask(listId: listId, taskId: task.id)
            }
            guard isSignedIn else { return }
            await removeDeletedTask(task.id, from: listId)
        } catch {
            guard isSignedIn, !(error is SessionEndedError) else { return }
            if canQueue(after: error) {
                markRequestFailedOffline()
                await deleteTaskOffline(task, in: listId, attempted: true)
                return
            }
            handleUnsavedEdit(error, edits, request: request, listID: listId)
        }
    }

    /// Removes the task at once and queues the delete against the copy
    /// Google last sent. A delete always goes last: it replaces the queued
    /// changes of the task. `attempted` says a direct request for it failed.
    private func deleteTaskOffline(_ task: TaskItem, in listId: String, attempted: Bool = false) async {
        let shown = tasks(in: listId)
        let known = shown.first { $0.id == task.id } ?? task
        // Nothing is sent for a task Google never got, so the subtasks Google
        // has that were put under it need their own delete.
        let deleted = pendingEdits.isUnsentCreate(of: task.id, sending: pendingEditInFlightID)
            ? knownTasks(topmostBeneath: task.id, in: shown) + [known]
            : [known]
        for task in deleted {
            let beneath = Set(taskIDsIncludingDescendants(of: task.id, in: shown)).subtracting([task.id])
            queueEdit(
                .delete(listID: listId, task: task),
                attempted: attempted,
                knownSubtasks: shown.filter { beneath.contains($0.id) }
            )
        }
        await removeDeletedTask(task.id, from: listId)
    }

    /// The tasks Google has that are beneath `taskID`, created offline,
    /// without those beneath another one of them.
    private func knownTasks(topmostBeneath taskID: String, in tasks: [TaskItem]) -> [TaskItem] {
        tasks.filter { $0.parent == taskID }.flatMap { child in
            PendingEditQueue.isTemporaryID(child.id) ? knownTasks(topmostBeneath: child.id, in: tasks) : [child]
        }
    }

    /// Drops a deleted task and its subtasks from the list and their reminders.
    private func removeDeletedTask(_ taskID: String, from listId: String) async {
        do {
            var removedIDs: [String] = []
            commitTaskChange(to: listId) { tasks in
                removedIDs = taskIDsIncludingDescendants(of: taskID, in: tasks)
                tasks.removeAll { removedIDs.contains($0.id) }
            }
            let removedTaskIDs = removedIDs
            let dueDateNotificationService = dueDateNotificationService
            enqueueNotificationWork {
                await dueDateNotificationService.removeNotifications(
                    forTaskIDs: removedTaskIDs,
                    inListID: listId
                )
            }
        }
    }

    /// Moves a task under `newParentID` (top level when nil), directly after
    /// sibling `previousTaskID` (first among siblings when nil). Applies the
    /// reorder optimistically, sends it after any earlier moves
    /// (`enqueueMove(_:)`), and rolls back if the API move fails. Ignored
    /// unless `canReorderTasks`: under any other sort the visible order is not
    /// the position order the drop indices describe.
    func moveTask(
        _ task: TaskItem,
        toParent newParentID: String?,
        after previousTaskID: String?,
        in pane: TaskListPane? = nil
    ) async {
        guard !isDisconnecting else { return }
        let task = withCurrentTaskIDs(task)
        let newParentID = newParentID.map(currentTaskID)
        let previousTaskID = previousTaskID.map(currentTaskID)
        // A pending Move burst goes first, so Google sees the moves in the
        // order they were made.
        enqueuePendingMoveBurst()
        let pane = pane ?? primaryPane
        guard let listId = listID(ofTaskID: task.id, in: pane) else { return }
        // In a view only the task's own list is reordered, and only among
        // its own tasks.
        let tasks = pane.selectedViewID == nil ? pane.tasks : self.tasks(in: listId)
        if pane.selectedViewID != nil {
            let listTaskIDs = Set(tasks.map(\.id))
            guard newParentID.map(listTaskIDs.contains) ?? true,
                  previousTaskID.map(listTaskIDs.contains) ?? true
            else { return }
        }
        guard canReorderTasks(in: pane),
              let reordered = tasksReorderedAfterMove(
                tasks,
                movedTaskID: task.id,
                newParentID: newParentID,
                previousTaskID: previousTaskID
              )
        else {
            return
        }

        // Skip drops that leave the task exactly where it was.
        let currentParentID = tasks.first(where: { $0.id == task.id })?.parent
        if currentParentID == newParentID {
            let siblingIDs = { (source: [TaskItem]) in
                tasksSortedByGooglePosition(source.filter { $0.parent == newParentID }).map(\.id)
            }
            if siblingIDs(tasks) == siblingIDs(reordered) { return }
        }

        // Remember where the task came from so a failure can undo just the move.
        let originalSiblings = tasksSortedByGooglePosition(tasks.filter { $0.parent == currentParentID })
        let originalIndex = originalSiblings.firstIndex { $0.id == task.id }
        let originalPreviousTaskID = originalIndex.flatMap { index in
            index > 0 ? originalSiblings[index - 1].id : nil
        }

        commitTaskChange(to: listId) { tasks in
            tasks = reordered
        }

        enqueueMove(TaskMove(
            taskID: task.id,
            listID: listId,
            original: TaskMoveDestination(parentID: currentParentID, previousTaskID: originalPreviousTaskID),
            destination: TaskMoveDestination(parentID: newParentID, previousTaskID: previousTaskID)
        ))
        await moveSender?.value
    }

    // MARK: - Move commands

    /// How long a burst of Move commands waits after the last press before
    /// its one `tasks.move` is sent. Tests shorten or lengthen it.
    @ObservationIgnored var moveCommandSyncDelay: Duration = .milliseconds(500)

    /// A move already shown on screen that Google has not confirmed: where the
    /// task was before it (for rollback) and where it goes.
    private final class TaskMove {
        let taskID: String
        let listID: String
        var original: TaskMoveDestination
        var destination: TaskMoveDestination
        /// When it was handed over for sending, among the direct requests.
        var requestOrder = 0

        init(taskID: String, listID: String, original: TaskMoveDestination, destination: TaskMoveDestination) {
            self.taskID = taskID
            self.listID = listID
            self.original = original
            self.destination = destination
        }
    }

    /// The burst of Move commands still taking presses, and the timer that
    /// ends it.
    @ObservationIgnored private var pendingMoveBurst: TaskMove?
    @ObservationIgnored private var pendingMoveTimer: Task<Void, Never>?

    /// Moves handed over for sending, oldest first. The first one's request is
    /// in flight; the others wait for it.
    @ObservationIgnored private var queuedMoves: [TaskMove] = []

    /// Sends `queuedMoves` one at a time; nil when there are none.
    @ObservationIgnored private var moveSender: Task<Void, Never>?

    /// Applies a Move command (menu or keyboard) to `task` in `pane` (the
    /// primary when nil). The list changes at once; Google gets one
    /// `tasks.move` per burst, `moveCommandSyncDelay` after the last press on
    /// the same task, with where the task ended up. A press on another task,
    /// a drag, a completion, or a refresh ends the burst early. Never waits for a request:
    /// moves are sent in order behind the screen (`enqueueMove(_:)`). Ignored unless
    /// `canReorderTasks(in:)` and the command applies
    /// (`taskMoveDestination(for:taskID:in:rootsReversed:)`).
    func moveTask(_ task: TaskItem, by command: TaskMoveCommand, in pane: TaskListPane? = nil) async {
        guard !isDisconnecting else { return }
        let task = withCurrentTaskIDs(task)
        let pane = pane ?? primaryPane
        // Saved views mix lists; Move commands are list-only for now.
        guard canReorderTasks(in: pane), pane.selectedViewID == nil, let listId = pane.selectedListId else { return }

        if let burst = pendingMoveBurst, burst.taskID != task.id || burst.listID != listId {
            enqueuePendingMoveBurst()
        }

        let tasks = pane.tasks
        guard let destination = taskMoveDestination(
                for: command,
                taskID: task.id,
                in: tasks,
                rootsReversed: pane.isSortReversed
              ),
              let original = taskCurrentPlacement(of: task.id, in: tasks),
              let reordered = tasksReorderedAfterMove(
                tasks,
                movedTaskID: task.id,
                newParentID: destination.parentID,
                previousTaskID: destination.previousTaskID
              )
        else {
            return
        }

        if let burst = pendingMoveBurst {
            burst.destination = destination
        } else {
            pendingMoveBurst = TaskMove(
                taskID: task.id,
                listID: listId,
                original: original,
                destination: destination
            )
        }
        commitTaskChange(to: listId) { tasks in
            tasks = reordered
        }

        pendingMoveTimer?.cancel()
        let delay = moveCommandSyncDelay
        pendingMoveTimer = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.enqueuePendingMoveBurst()
        }
    }

    /// Ends the pending Move burst now, if there is one, and waits until
    /// Google has answered every move, including any made during the wait. A
    /// fetch started right after it returns cannot bring back an older order.
    func flushPendingMoves() async {
        enqueuePendingMoveBurst()
        while let moveSender {
            await moveSender.value
            enqueuePendingMoveBurst()
        }
    }

    /// Ends the pending Move burst: one move to the task's current place, or
    /// nothing when it is back where the burst started or gone.
    private func enqueuePendingMoveBurst() {
        guard let burst = pendingMoveBurst else { return }
        pendingMoveBurst = nil
        pendingMoveTimer?.cancel()
        pendingMoveTimer = nil
        guard let current = taskCurrentPlacement(of: burst.taskID, in: tasks(in: burst.listID)),
              current != burst.original
        else {
            return
        }
        burst.destination = current
        enqueueMove(burst)
    }

    /// Sends `move`, which is already on screen, once every earlier move has
    /// been answered: overlapping requests could reach Google out of order.
    /// A move still waiting is replaced by a newer one of the same task.
    private func enqueueMove(_ move: TaskMove) {
        // Offline, or edits already wait: the move joins the offline queue
        // behind them, so Google gets everything in the order it was made.
        if shouldQueueEdit(to: move.listID) {
            if let kind = pendingMoveEdit(for: move) {
                queueEdit(kind)
            }
            return
        }
        if queuedMoves.count > 1, let last = queuedMoves.last,
           last.taskID == move.taskID, last.listID == move.listID {
            last.destination = move.destination
            return
        }
        move.requestOrder = nextRequestOrder()
        queuedMoves.append(move)
        guard moveSender == nil else { return }
        // Its own task, so nothing that is cancelled (the burst's timer)
        // takes the request with it.
        moveSender = Task { await sendQueuedMoves() }
    }

    private func sendQueuedMoves() async {
        while let move = queuedMoves.first {
            var failure: (any Error)?
            let session = self.session(forListID: move.listID)
            // Deleted or moved to another list while it waited: nothing to send.
            if tasks(in: move.listID).contains(where: { $0.id == move.taskID }) {
                do {
                    // The optimistic order already matches the server outcome;
                    // exact server positions reconcile on the next refresh.
                    let moved = try await api(forListID: move.listID).moveTask(
                        listId: move.listID,
                        taskId: move.taskID,
                        parentId: move.destination.parentID,
                        previousTaskId: move.destination.previousTaskID
                    )
                    if queuedMoves.first === move {
                        adoptStamp(ofMoved: moved, in: move.listID)
                    }
                } catch {
                    failure = error
                }
                // Signing out emptied the queue; what is in it now, if
                // anything, belongs to a newer session and its own sender.
                guard queuedMoves.first === move else { return }
                if wasRemoved(session) { failure = nil }
                if let failure, canQueue(after: failure) {
                    // Google could not be reached: keep this move and the
                    // ones behind it for the replay instead of undoing them.
                    markRequestFailedOffline()
                    queueUnsentMovesOffline()
                    break
                }
                if let failure, Self.endsSession(failure) {
                    // Kept with the moves behind it for the next sign-in.
                    // With another account still working, the app stays on.
                    let generation = sessionGeneration
                    handleError(failure, listID: move.listID)
                    guard generation == sessionGeneration, isSignedIn else { return }
                    // The access is being revoked, which signs out on its own:
                    // these can't be sent any more, and whoever waits for them
                    // must not wait forever.
                    if queuedMoves.first === move { queuedMoves = [] }
                    break
                }
            }
            queuedMoves.removeFirst()
            if let failure {
                undoFailedMove(move, error: failure)
            }
        }
        moveSender = nil
    }

    /// Takes `failed` out of the order on screen, keeping the moves made after
    /// it: they are undone newest first, then made again from where Google has
    /// the tasks, which also corrects their `original`. Changes other than
    /// moves survive. When a later move of the same task is still to be sent,
    /// the task stays put and no error shows: that move carries its place.
    private func undoFailedMove(_ failed: TaskMove, error: any Error) {
        let laterMoves = (queuedMoves + [pendingMoveBurst].compactMap { $0 }).filter { $0.listID == failed.listID }
        commitTaskChange(to: failed.listID) { tasks in
            func place(_ taskID: String, at destination: TaskMoveDestination) {
                tasks = tasksReorderedAfterMove(
                    tasks,
                    movedTaskID: taskID,
                    newParentID: destination.parentID,
                    previousTaskID: destination.previousTaskID
                ) ?? tasks
            }
            for move in laterMoves.reversed() {
                place(move.taskID, at: move.original)
            }
            // Only while the task still sits under the parent this move gave it.
            if tasks.first(where: { $0.id == failed.taskID })?.parent == failed.destination.parentID {
                place(failed.taskID, at: failed.original)
            }
            for move in laterMoves {
                move.original = taskCurrentPlacement(of: move.taskID, in: tasks) ?? move.original
                place(move.taskID, at: move.destination)
            }
        }
        if !laterMoves.contains(where: { $0.taskID == failed.taskID }) {
            // Signing out now would hide that this move was not saved.
            pendingSignOut = nil
            handleError(error, listID: failed.listID)
        }
    }

    /// Keeps the `updated` stamp Google gave a task it just moved, so the
    /// next offline edit of it is checked against Google's current copy, not
    /// one that only looks changed elsewhere. Only while the local copy has
    /// the same fields: otherwise the stamp may cover a change this device
    /// has not seen, which the conflict check must still catch.
    private func adoptStamp(ofMoved moved: TaskItem, in listID: String) {
        guard let local = tasks(in: listID).first(where: { $0.id == moved.id }),
              local.updated != moved.updated,
              PendingEditQueue.hasSameFields(local, moved)
        else { return }
        commitTaskChange(to: listID) { tasks in
            if let index = tasks.firstIndex(where: { $0.id == moved.id }) {
                tasks[index] = tasks[index].with(updated: .some(moved.updated))
            }
        }
    }

    /// The offline-queue form of a move already shown on screen; nil when
    /// the task is gone. The snapshot is the task as Google last sent it,
    /// still under the parent it had before the move, for the replay's
    /// conflict check.
    private func pendingMoveEdit(for move: TaskMove) -> PendingEdit.Kind? {
        guard let task = tasks(in: move.listID).first(where: { $0.id == move.taskID }) else { return nil }
        return .move(
            listID: move.listID,
            task: task.with(parent: .some(move.original.parentID)),
            parentID: move.destination.parentID,
            previousID: move.destination.previousTaskID,
            destinationListID: nil
        )
    }

    /// Hands the move that just failed with a network error, and every move
    /// waiting behind it, to the offline queue in order, ahead of any edit
    /// queued meanwhile. Only the first was sent.
    /// Also called when the session ends, to keep them for the next sign-in.
    private func queueUnsentMovesOffline() {
        let moves = queuedMoves
        queuedMoves = []
        for (index, move) in moves.enumerated() {
            guard let kind = pendingMoveEdit(for: move) else { continue }
            queueEdit(kind, failedRequest: move.requestOrder, attempted: index == 0)
        }
    }

    /// Whether `listID` has a move Google has not confirmed, so a fetch now
    /// could return the order before it.
    private func hasUnconfirmedMove(in listID: String) -> Bool {
        pendingMoveBurst?.listID == listID || queuedMoves.contains { $0.listID == listID }
    }

    /// Drops every move not sent yet and ignores the answer to the one in
    /// flight (sign-out).
    private func discardPendingMoves() {
        pendingMoveTimer?.cancel()
        pendingMoveTimer = nil
        pendingMoveBurst = nil
        queuedMoves = []
        moveSender = nil
    }

    /// Moves a top-level task together with its subtasks from the list `pane`
    /// shows (the primary's when nil) to `destinationListID`, where it lands
    /// first among the root tasks. Optimistic: both lists change immediately
    /// (every visible pane showing either list, plus the caches) and the move
    /// is undone with `errorMessage` set if the API call fails. Subtasks are
    /// never moved on their own, since that would leave their parent behind.
    func moveTask(_ task: TaskItem, toList destinationListID: String, from pane: TaskListPane? = nil) async {
        guard !isDisconnecting else { return }
        let task = withCurrentTaskIDs(task)
        let pane = pane ?? primaryPane
        guard let sourceListID = listID(ofTaskID: task.id, in: pane) else { return }
        let tasks = pane.selectedViewID == nil ? pane.tasks : self.tasks(in: sourceListID)
        guard destinationListID != sourceListID,
              let liveTask = tasks.first(where: { $0.id == task.id }),
              liveTask.parent == nil,
              !settingsSync.isSettingsList(destinationListID)
        else { return }
        // Google Tasks cannot move a task to another account.
        guard taskLists.first(where: { $0.id == sourceListID })?.accountID
                == taskLists.first(where: { $0.id == destinationListID })?.accountID
        else {
            errorMessage = "Tasks can only move to lists of the same Google account."
            return
        }

        // Snapshot the tree (array order preserved) so a failure can put it
        // back exactly where it was; source positions are never rewritten.
        let movedIDs = taskIDsIncludingDescendants(of: task.id, in: tasks)
        let movedIDSet = Set(movedIDs)
        let movedTasks = tasks.filter { movedIDSet.contains($0.id) }
        let originalIndex = tasks.firstIndex { $0.id == task.id } ?? 0
        // A destination that was never fetched gets a cache holding only the
        // moved tree; mark it so no reminder sync treats that as the list.
        // The mark outlives a rollback on purpose (the entry stays, empty).
        if taskCacheByListID[destinationListID] == nil {
            partiallyCachedListIDs.insert(destinationListID)
        }

        commitTaskChange(to: sourceListID) { tasks in
            tasks.removeAll { movedIDSet.contains($0.id) }
        }
        commitTaskChange(to: destinationListID) { tasks in
            tasks = tasksInsertingMovedTaskTree(movedTasks, rootTaskID: task.id, into: tasks)
        }

        let queuedMove = PendingEdit.Kind.move(
            listID: sourceListID,
            task: liveTask,
            parentID: nil,
            previousID: nil,
            destinationListID: destinationListID
        )
        if shouldQueueEdit(to: sourceListID, changing: movedIDs) || shouldQueueEdit(to: destinationListID) {
            queueEdit(queuedMove)
            moveReminders(ofTaskIDs: movedIDs, from: sourceListID, to: destinationListID)
            return
        }

        let request = nextRequestOrder()
        do {
            // The returned position is not comparable with the cached sibling
            // positions (same reason as `addSubtask`); the next refresh reconciles.
            let moved = try await sendDirectly(
                request,
                changing: movedIDs,
                movingBetween: [sourceListID, destinationListID],
                edits: [queuedMove]
            ) {
                try await api(forListID: sourceListID).moveTask(
                    listId: sourceListID,
                    taskId: task.id,
                    parentId: nil,
                    previousTaskId: nil,
                    destinationListId: destinationListID
                )
            }
            guard isSignedIn else { return }
            // A load of either list that started before Google had made the
            // move still has the task where it was.
            for listID in [sourceListID, destinationListID] {
                taskChangeCounts[listID, default: 0] += 1
            }
            adoptStamp(ofMoved: moved, in: destinationListID)
            moveReminders(ofTaskIDs: movedIDs, from: sourceListID, to: destinationListID)
        } catch {
            guard isSignedIn, !(error is SessionEndedError) else { return }
            if Self.endsSession(error) {
                handleUnsavedEdit(error, [queuedMove], request: request, listID: sourceListID)
                return
            }
            if canQueue(after: error) {
                markRequestFailedOffline()
                queueEdit(queuedMove, failedRequest: request)
                moveReminders(ofTaskIDs: movedIDs, from: sourceListID, to: destinationListID)
                return
            }
            // Roll back against the current state so edits committed during
            // the request survive.
            commitTaskChange(to: destinationListID) { tasks in
                tasks.removeAll { movedIDSet.contains($0.id) }
            }
            commitTaskChange(to: sourceListID) { tasks in
                tasks.removeAll { movedIDSet.contains($0.id) }
                tasks.insert(contentsOf: movedTasks, at: min(originalIndex, tasks.endIndex))
            }
            handleUnsavedEdit(error, [queuedMove], request: request, listID: sourceListID)
        }
    }

    /// Takes the reminders of tasks moved to another list along.
    private func moveReminders(ofTaskIDs taskIDs: [String], from sourceListID: String, to destinationListID: String) {
        let dueDateNotificationService = dueDateNotificationService
        enqueueNotificationWork {
            await dueDateNotificationService.removeNotifications(forTaskIDs: taskIDs, inListID: sourceListID)
        }
        syncDueDateNotificationsIfNeeded()
        // Re-syncs the destination's reminders, unless its cache is still
        // only the moved trees (`partiallyCachedListIDs`, checked inside):
        // syncing a partial cache would wipe that list's other reminders,
        // so the next full load of the list schedules them instead.
        enqueueNotificationWork { [weak self] in
            await self?.performDueDateNotificationSync(forListID: destinationListID)
        }
    }

    /// Switches `pane` (the primary when nil) to `listId`: shows the cached
    /// tasks right away, then refreshes that list for every pane showing it.
    func selectList(_ listId: String, in pane: TaskListPane? = nil) async {
        let pane = pane ?? primaryPane
        selectListWithoutRefresh(listId, in: pane)
        await refreshTasks(in: pane)
    }

    /// The list with its tasks as last loaded.
    func selectListWithoutRefresh(_ listId: String, in pane: TaskListPane? = nil) {
        let pane = pane ?? primaryPane
        setSelectedList(listId, in: pane)
        showCachedTasks(of: listId, in: pane)
    }

    /// `listID` or `session` says which account a request went to: with two
    /// or more accounts, an expired sign-in only takes that account out.
    private func handleError(_ error: Error, listID: String? = nil, session: GoogleAccountSession? = nil) {
        if wasRemoved(session) { return }
        if isMultiAccount, isAuthorizationError(error),
           let session = session ?? listID.flatMap(session(forListID:)) {
            expireAccount(session, error: error)
            Task { [weak self] in await self?.refreshTasks() }
            return
        }
        if isAuthorizationError(error) {
            handleSignedOutError(error)
            return
        }
        if let apiError = error as? APIError {
            switch apiError {
            case .unauthorized, .insufficientScope:
                break
            case .appNotRecognized:
                errorMessage = Self.appNotRecognizedMessage
            case .networkError(let underlying):
                // Later edits queue at once instead of waiting on a request
                // that will fail too; a successful load clears this.
                // Signed in, the status line says "Offline"; being offline
                // is a state, not an error.
                if isSignedIn, !isDemoMode {
                    lastRequestFailedOffline = true
                } else {
                    errorMessage = "Network error: \(underlying.localizedDescription)"
                }
            case .serverError(let code, let message):
                errorMessage = "Server error \(code): \(message ?? "Unknown")"
            case .decodingError:
                errorMessage = "Failed to parse server response."
            }
        } else {
            errorMessage = error.localizedDescription
        }
    }

    /// Google refused the sign-in: sign out, as with a single account.
    /// Unsynced edits stay on disk for the same account's next sign-in.
    private func handleSignedOutError(_ error: Error) {
        if case .insufficientScope = error as? APIError {
            forceSignOut()
            errorMessage = GoogleAuthError.missingTasksPermission.localizedDescription
        } else {
            errorMessage = "Session expired. Please sign in again."
            forceSignOut()
        }
    }

    /// Chains notification-service work in FIFO enqueue order. The service is
    /// internally serial too, but chaining here makes the enqueue order (and
    /// therefore the final notification state) deterministic when a sign-out
    /// or preference flip races an in-flight sync. Operations should re-check
    /// state when they execute, not when they are enqueued. Nothing waits for
    /// the work: the first sync can last until the user answers the system's
    /// notification question, and loading, editing or adding an account must
    /// not.
    private func enqueueNotificationWork(
        _ operation: @escaping @MainActor () async -> Void
    ) {
        let previousWork = notificationWorkTask
        let nextWork = Task {
            await previousWork?.value
            await operation()
        }
        notificationWorkTask = nextWork
    }

    /// Not awaited by anything the user waits for: see `enqueueNotificationWork`.
    private func syncDueDateNotificationsIfNeeded() {
        enqueueNotificationWork { [weak self] in
            await self?.performDueDateNotificationSync()
        }
    }

    /// For the iOS background refresh, which iOS suspends once it returns,
    /// and for tests.
    func waitForNotificationWork() async {
        await notificationWorkTask?.value
    }

    /// Guarded syncs against current state: one for `listID` when given,
    /// otherwise one per distinct list the visible panes show. Only call from
    /// the notification work chain so it cannot interleave with a sign-out's
    /// removeAll or a preference flip's removal. The service caps pending
    /// requests globally, so syncing two lists is safe.
    private func performDueDateNotificationSync(forListID listID: String? = nil) async {
        // Demo tasks are sample data, so they never schedule real reminders.
        guard isSignedIn, !isDemoMode, dueDateNotificationsEnabled else { return }
        var targetListIDs: [String] = []
        if let listID {
            targetListIDs = [listID]
        } else if remindsAboutEveryList {
            targetListIDs = ordinaryLists.map(\.id).filter { listID in
                taskCacheByListID[listID] != nil && (isUpToDate(listID) || isOnScreen(listID))
            }
        } else {
            for pane in visiblePanes {
                if let id = pane.selectedListId, !targetListIDs.contains(id) {
                    targetListIDs.append(id)
                }
            }
        }
        for targetListID in targetListIDs {
            // A cache seeded only by moves, or a pane's empty placeholder for
            // a list whose first fetch has not landed, is not the list;
            // syncing it would drop every other pending reminder of that list
            // until it is next loaded.
            guard isSignedIn, !isDemoMode, dueDateNotificationsEnabled,
                  !partiallyCachedListIDs.contains(targetListID),
                  !settingsSync.isSettingsList(targetListID),
                  let list = taskLists.first(where: { $0.id == targetListID })
            else { continue }
            // The account is named only when there is more than one.
            let accountID = taskLists.first { $0.id == targetListID }?.accountID
            let accountName = isMultiAccount
                ? accountID.flatMap { accountDisplayName(forAccountID: $0) } ?? session(forListID: targetListID)?.email
                : nil
            await dueDateNotificationService.syncNotifications(
                for: tasks(in: targetListID),
                in: list,
                accountName: accountName
            )
        }
    }

    /// Whether a list's tasks came from Google, in this session and since the
    /// connection last returned. An older copy may have tasks that were
    /// finished elsewhere, so it gives no new reminders: the sweep syncs the
    /// list once it is fetched.
    private func isUpToDate(_ listID: String) -> Bool {
        !savedOnlyListIDs.contains(listID) && !staleListIDs.contains(listID)
    }

    /// By itself: a list that only a view shows waits for its fetch too.
    private func isOnScreen(_ listID: String) -> Bool {
        visiblePanes.contains { $0.selectedListId == listID }
    }

    /// Lists deleted elsewhere are never synced again, so their reminders
    /// would still come.
    private func removeReminders(ofListsGoneFrom previousLists: [TaskList]) {
        guard remindsAboutEveryList else { return }
        let goneIDs = Set(previousLists.map(\.id)).subtracting(taskLists.map(\.id))
        guard !goneIDs.isEmpty else { return }
        let dueDateNotificationService = dueDateNotificationService
        enqueueNotificationWork {
            for listID in goneIDs {
                await dueDateNotificationService.removeNotifications(forListID: listID)
            }
        }
    }

    /// Read-only view of the per-list cache; a visible pane's list entry
    /// mirrors that pane's `tasks`. Nil when the list has never been loaded or
    /// written.
    func cachedTasks(forListID listID: String) -> [TaskItem]? {
        taskCacheByListID[listID]
    }

    /// Applies a committed local change to the list captured before a
    /// request's await: every visible pane showing that list gets the result
    /// (so two panes on one list stay identical), and so does that list's
    /// cache; a list switch during the request therefore cannot leak the
    /// change into the wrong list. A hidden secondary pane is deliberately not
    /// a target; it is re-seeded from the cache when shown again. Counts as a
    /// change to the list, so its in-flight loads discard stale snapshots.
    private func commitTaskChange(to listId: String, _ apply: (inout [TaskItem]) -> Void) {
        taskChangeCounts[listId, default: 0] += 1
        let showingPanes = visiblePanes.filter { $0.selectedListId == listId }
        var updatedTasks = showingPanes.first?.tasks ?? taskCacheByListID[listId] ?? []
        apply(&updatedTasks)
        for pane in showingPanes {
            pane.tasks = updatedTasks
        }
        taskCacheByListID[listId] = updatedTasks
        rebuildViews(showing: listId)
        publishListToWidget(listId, tasks: updatedTasks)
        scheduleTaskCacheSave()
        settingsSync.listEdited(listId)
    }

    /// Puts Google's answer to a save in place of the task on screen, except
    /// for its place in the list. A save never moves a task, so the answer
    /// only repeats where Google has it, which is the old place while a move
    /// is still to be sent or confirmed. Taking it would undo the move on
    /// screen, or make a pending one of a neighbour go somewhere else.
    /// Changes queued since the save was sent stay on screen, on top of it.
    private func commitSavedTask(_ saved: TaskItem, to listId: String) {
        if rebaseQueuedUpdates(onto: saved, in: listId) { return }
        commitTaskChange(to: listId) { tasks in
            guard let index = tasks.firstIndex(where: { $0.id == saved.id }) else { return }
            var updated = saved
            updated.parent = tasks[index].parent
            updated.position = tasks[index].position
            tasks[index] = updated
        }
    }

    /// Restores the pre-toggle completion status for one task, but only while
    /// the live value still carries the optimistic status, so concurrent
    /// edits committed during the failed request are not clobbered.
    private func revertOptimisticCompletion(
        from optimistic: TaskItem,
        to original: TaskItem,
        in tasks: inout [TaskItem]
    ) {
        guard let index = tasks.firstIndex(where: { $0.id == original.id }),
              tasks[index].status == optimistic.status
        else { return }
        tasks[index].status = original.status
        // The optimistic `updated` stamp goes too, unless something newer
        // replaced it meanwhile.
        if tasks[index].updated == optimistic.updated {
            tasks[index] = tasks[index].withUpdated(original.updated)
        }
    }

    /// Identifies one in-flight task load for one pane: the pane and list it
    /// was started for, the pane's load request it belongs to, and the
    /// task-state generation it saw. Main-actor only (it holds a pane).
    private struct TaskLoadToken {
        let pane: TaskListPane
        let listID: String
        let requestID: Int
        let generation: TaskGeneration
    }

    private func beginTaskLoad(for listId: String, in pane: TaskListPane) -> TaskLoadToken {
        pane.taskLoadRequestID += 1
        pane.isLoading = true
        isLoading = true
        return TaskLoadToken(
            pane: pane,
            listID: listId,
            requestID: pane.taskLoadRequestID,
            generation: taskGeneration(of: listId)
        )
    }

    private func finishTaskLoad(_ token: TaskLoadToken) {
        // Only the newest load for the pane's visible list owns that pane's
        // loading indicator; a mutation bumping the generation must not leave
        // it on. The app-wide flag stays on while any pane still loads.
        guard token.pane.selectedListId == token.listID,
              token.pane.taskLoadRequestID == token.requestID
        else { return }
        token.pane.isLoading = false
        isLoading = allPanes.contains { $0.isLoading }
    }

    private func isCurrentTaskLoad(_ token: TaskLoadToken) -> Bool {
        token.pane.selectedListId == token.listID
            && token.pane.taskLoadRequestID == token.requestID
            && taskGeneration(of: token.listID) == token.generation
    }

    /// Stores a full server snapshot for `listId`, which also clears the
    /// partial mark left by a move into, or a pane pointed at, a list that
    /// had never been fetched. `requestStartedAt` is the wall-clock time the
    /// network request that produced `fetchedTasks` began — see
    /// `publishListToWidget(_:tasks:requestStartedAt:)`.
    private func cacheFetchedTasks(
        _ fetchedTasks: [TaskItem],
        for listId: String,
        requestStartedAt: Date,
        marksOnline: Bool = true
    ) {
        taskCacheByListID[listId] = fetchedTasks
        partiallyCachedListIDs.remove(listId)
        rebuildViews(showing: listId)
        noteFetched(listId, marksOnline: marksOnline)
        publishListToWidget(listId, tasks: fetchedTasks, requestStartedAt: requestStartedAt)
        scheduleTaskCacheSave()
    }

    /// `listID` is Google's copy now, no longer only the saved one, and Google
    /// answered: later edits are sent instead of queued.
    private func noteFetched(_ listID: String, marksOnline: Bool = true) {
        staleListIDs.remove(listID)
        savedOnlyListIDs.remove(listID)
        taskSavedAtByListID[listID] = currentDate()
        if marksOnline { lastRequestFailedOffline = false }
    }

    private func applyLoadedTasks(_ loadedTasks: [TaskItem], for token: TaskLoadToken) {
        guard isCurrentTaskLoad(token) else { return }
        token.pane.tasks = loadedTasks
        tasksUpdatedDate = currentDate()
    }

    // MARK: - Saved task cache

    /// Shows the saved lists and tasks at launch, before any network call.
    /// Skips a snapshot saved for a different account; restores nothing when
    /// the store is empty. Leaves `savedTasksDate` set so the launch bootstrap
    /// and the next popover presentation still load from Google. Called by
    /// `init`, and by `--testing-window --offline` after it marks its session
    /// signed in.
    func restoreSavedTasks() {
        guard !isDemoMode else { return }
        moveSingleTaskCacheFileToItsAccount()
        var lists: [TaskList] = []
        var tasksByListID: [String: [TaskItem]] = [:]
        var oldestSave: Date?
        var partialListIDs: Set<String> = []
        var savedAtByListID: [String: Date] = [:]
        // Every working account's own file, in the accounts' order.
        for session in accountSessions where !session.needsSignIn {
            guard let snapshot = taskCacheStore.load(accountID: session.accountID) else { continue }
            if let savedEmail = snapshot.accountEmail,
               let currentEmail = offlineEmail(of: session),
               savedEmail.caseInsensitiveCompare(currentEmail) != .orderedSame {
                taskCacheStore.clear(accountID: session.accountID)
                continue
            }
            // A copy saved by a version that didn't hide the settings list.
            let savedLists = settingsSync.hidingSettingsLists(snapshot.taskLists, accountID: session.accountID)
            let accountLists = savedLists.map { list in
                var list = list
                list.accountID = session.accountID ?? list.accountID
                return list
            }
            let knownListIDs = Set(accountLists.map(\.id))
            partialListIDs.formUnion((snapshot.partialListIDs ?? []).intersection(knownListIDs))
            lists += accountLists
            tasksByListID.merge(snapshot.tasksByListID.filter { knownListIDs.contains($0.key) }) { current, _ in current }
            for listID in knownListIDs { savedAtByListID[listID] = snapshot.savedAt(forList: listID) }
            oldestSave = min(oldestSave ?? snapshot.savedAt, snapshot.savedAt)
        }
        guard let oldestSave else { return }
        taskLists = lists
        taskCacheByListID = tasksByListID
        // The oldest account's save time: no account is shown as newer than it is.
        savedTasksDate = oldestSave
        savedOnlyListIDs = Set(lists.map(\.id))
        taskSavedAtByListID = savedAtByListID.filter { tasksByListID[$0.key] != nil }
        // Only the tasks moved into them are known: no reminder sync.
        partiallyCachedListIDs.formUnion(partialListIDs)
        reconcilePaneSelections()
        for pane in visiblePanes {
            if let listId = pane.selectedListId {
                showCachedTasks(of: listId, in: pane)
            }
        }
        hasCompletedInitialTaskLoad = true
    }

    /// Saves the current lists and fully fetched tasks after a short
    /// debounce, so a burst of commits writes once. The write itself runs on
    /// the main actor, after re-checking the session, so it can never land
    /// after a sign-out's `clear()`.
    private func scheduleTaskCacheSave() {
        guard isSignedIn, !isDemoMode else { return }
        taskCacheSaveTask?.cancel()
        let delay = taskCacheSaveDelay
        taskCacheSaveTask = Task { [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled, let self else { return }
            self.saveTaskCacheNow()
        }
    }

    /// Writes each account's lists and fully fetched tasks to its own file,
    /// named by its account ID. An account with no lists shown (one that
    /// must sign in again) keeps the file it has.
    private func saveTaskCacheNow() {
        taskCacheSaveTask = nil
        guard isSignedIn, !isDemoMode, !taskLists.isEmpty else { return }
        // Saving queued edits onto the saved copy shown offline does not make
        // it any newer: it keeps the time Google last answered.
        let now = currentDate()
        let savedAt = savedTasksDate ?? now
        for session in accountSessions {
            let lists = taskLists.filter { list($0, belongsTo: session) }
            guard !lists.isEmpty else { continue }
            let knownListIDs = Set(lists.map(\.id))
            let fullyFetched = taskCacheByListID.filter { listID, _ in
                knownListIDs.contains(listID) && !partiallyCachedListIDs.contains(listID)
            }
            // Tasks moved into a list never fetched are gone from their old
            // list, so nothing else would show them after an offline relaunch.
            let movedInto = taskCacheByListID.filter { listID, tasks in
                knownListIDs.contains(listID) && partiallyCachedListIDs.contains(listID) && !tasks.isEmpty
            }
            taskCacheStore.save(TaskCacheSnapshot(
                accountEmail: offlineEmail(of: session),
                savedAt: savedAt,
                taskLists: lists,
                tasksByListID: fullyFetched.merging(movedInto) { fetched, _ in fetched },
                savedAtByListID: Dictionary(uniqueKeysWithValues: fullyFetched.keys.map { ($0, taskSavedAtByListID[$0] ?? now) }),
                partialListIDs: movedInto.isEmpty ? nil : Set(movedInto.keys)
            ), accountID: session.accountID)
        }
    }

    /// The single task cache file saved before accounts goes to the account
    /// it names (the first account when it names none); with no such
    /// account it is deleted. Kept while no account has an ID yet.
    private func moveSingleTaskCacheFileToItsAccount() {
        guard accountSessions.contains(where: { $0.accountID != nil }),
              let snapshot = taskCacheStore.load(accountID: nil)
        else { return }
        taskCacheStore.clear(accountID: nil)
        guard let session = offlineSession(named: snapshot.accountEmail),
              let accountID = session.accountID,
              taskCacheStore.load(accountID: accountID) == nil
        else { return }
        taskCacheStore.save(TaskCacheSnapshot(
            accountEmail: snapshot.accountEmail ?? offlineEmail(of: session),
            savedAt: snapshot.savedAt,
            taskLists: snapshot.taskLists.map { list in
                var list = list
                list.accountID = accountID
                return list
            },
            tasksByListID: snapshot.tasksByListID,
            savedAtByListID: snapshot.savedAtByListID,
            partialListIDs: snapshot.partialListIDs
        ), accountID: accountID)
    }

    /// Awaits a debounced task cache save in flight (tests).
    func waitForTaskCacheSave() async {
        await taskCacheSaveTask?.value
    }

    // MARK: - Offline edit queue

    /// Queues an edit already shown on screen, saves the queue, and sends it
    /// at once when Google looks reachable (edits made while earlier ones
    /// wait still go through the queue, so Google gets them in order).
    ///
    /// `failedRequest` is the order of the direct request for this edit that
    /// failed: direct requests only start while the queue is empty, so
    /// everything queued by then is newer, and the edit goes ahead of it.
    /// `attempted` says Google may have the edit already, and `knownIDs`, for
    /// a create, what Google had before that request (`PendingEdit.knownIDs`).
    /// `accountID` names the account of a list to create that is not shown.
    private func queueEdit(
        _ kind: PendingEdit.Kind,
        accountID: String? = nil,
        failedRequest: Int? = nil,
        attempted: Bool? = nil,
        knownIDs: [String]? = nil,
        knownSubtasks: [TaskItem]? = nil,
        startsSync: Bool = true
    ) {
        let accountID = accountID ?? offlineSession(forListID: PendingEdit(kind: kind).listID)?.accountID
        let attempted = attempted ?? (failedRequest != nil)
        if let failedRequest {
            let edit = PendingEdit(
                kind: kind,
                accountID: accountID,
                sendAttempted: attempted,
                knownIDs: knownIDs.map(self.knownIDs)
            )
            let index = pendingEdits.edits.prefix { (failedRequestOrders[$0.id] ?? .max) <= failedRequest }.count
            failedRequestOrders[edit.id] = failedRequest
            pendingEdits.insert(edit, at: index)
        } else {
            enqueueAfterOthers(kind, accountID: accountID, attempted: attempted, knownSubtasks: knownSubtasks)
        }
        savePendingEdits()
        // The edit is already on screen; save it with the tasks so an
        // offline relaunch shows it too. The queue is not re-applied at
        // launch, so it is never applied twice.
        scheduleTaskCacheSave()
        if startsSync, isNetworkPathSatisfied, !lastRequestFailedOffline {
            startPendingEditSync()
        }
        finishSignOutIfNothingWaits()
    }

    /// Queues edits whose direct request can't be repeated in this session,
    /// just before it ends: they are saved and sent once the same account
    /// signs in again. `attempted` says Google may have the first of them.
    private func queueForNextSignIn(
        _ edits: [PendingEdit.Kind],
        accountID: String? = nil,
        request: Int,
        attempted: Bool,
        knownIDs: [String]? = nil
    ) {
        guard isSignedIn, !isDemoMode, !isDisconnecting else { return }
        for (index, kind) in edits.enumerated() {
            let isAttempted = attempted && index == 0
            queueEdit(
                kind,
                accountID: accountID,
                failedRequest: request,
                attempted: isAttempted,
                knownIDs: isAttempted ? knownIDs : nil,
                startsSync: false
            )
        }
    }

    /// Google refused a direct request. When that ends the session, `edits`
    /// (what the request, and those that were to follow it, change) wait for
    /// the next sign-in; otherwise they are given up, and a sign-out waiting
    /// for them is called off, since it would hide the error.
    /// `listID` or `session` says whose request it was, as for `handleError`.
    private func handleUnsavedEdit(
        _ error: Error,
        _ edits: [PendingEdit.Kind],
        request: Int,
        listID: String? = nil,
        session: GoogleAccountSession? = nil
    ) {
        if Self.endsSession(error) {
            queueForNextSignIn(edits, accountID: session?.accountID, request: request, attempted: false)
        } else {
            pendingSignOut = nil
        }
        handleError(error, listID: listID, session: session)
    }

    /// Adds an edit, already on screen, behind those in the queue.
    private func enqueueAfterOthers(
        _ kind: PendingEdit.Kind,
        accountID: String?,
        attempted: Bool = false,
        knownSubtasks: [TaskItem]? = nil
    ) {
        let unchanged = pendingEdits.enqueue(
            kind,
            accountID: accountID,
            sending: pendingEditInFlightID,
            attempted: attempted,
            knownSubtasks: knownSubtasks
        )
        guard let unchanged, case let .update(listID, _, _) = kind else { return }
        // The changes cancelled out. The time this Mac stamped the task with
        // goes too, or the next edit would look as if it was made on a copy
        // Google never had.
        commitTaskChange(to: listID) { tasks in
            if let index = tasks.firstIndex(where: { $0.id == unchanged.id }) {
                tasks[index] = tasks[index].with(updated: .some(unchanged.updated))
            }
        }
    }

    // MARK: What Google had before a create

    /// Ids Google gave the tasks and lists this device created in this
    /// session: never the result of another create whose reply was lost.
    @ObservationIgnored private var idsCreatedHere: Set<String> = []

    private func noteCreatedHere(_ id: String) {
        idsCreatedHere.insert(id)
        pendingEdits.addKnownID(id)
    }

    /// `ids` plus those this device created since (`PendingEdit.knownIDs`).
    private func knownIDs(_ ids: [String]) -> [String] {
        Array(Set(ids).union(idsCreatedHere))
    }

    /// The tasks Google has in `listID`; nil when the list was never fetched.
    private func knownTaskIDs(in listID: String) -> [String]? {
        guard taskCacheByListID[listID] != nil, !partiallyCachedListIDs.contains(listID) else { return nil }
        return knownIDs(tasks(in: listID).map(\.id))
    }

    /// Whether a new task has to wait for the list's first fetch, which the
    /// replay does before sending it: only then can a lost reply be told from
    /// an older task with the same title.
    private func shouldQueueCreate(in listID: String) -> Bool {
        isSignedIn && !isDemoMode && partiallyCachedListIDs.contains(listID)
    }

    /// The task a create without a reply made, when a fetch has shown it
    /// since: that one is it, and nothing is left to send.
    private func taskShownWithoutReply(
        title: String,
        notes: String? = nil,
        due: String? = nil,
        parentId: String?,
        in listID: String,
        knownIDs: [String]?
    ) -> TaskItem? {
        guard let knownIDs else { return nil }
        let known = Set(self.knownIDs(knownIDs))
        guard let arrived = tasks(in: listID).first(where: { task in
            !known.contains(task.id) && !PendingEditQueue.isTemporaryID(task.id)
                && task.title == title && task.parent == parentId
                && (task.notes ?? "") == (notes ?? "") && task.due?.prefix(10) == due?.prefix(10)
        }) else { return nil }
        noteCreatedHere(arrived.id)
        return arrived
    }

    // MARK: Requests sent directly

    /// What a request sent straight to Google changes: tasks, and the lists
    /// a task moves between. `edits` are the same as queued edits, with those
    /// that follow it, for when the session ends before the answer.
    private struct UnansweredRequest {
        let taskIDs: Set<String>
        let listIDs: Set<String>
        let edits: [PendingEdit.Kind]
        /// Of a list to create, which no list on screen tells.
        let accountID: String?
        let knownIDs: [String]?
    }

    /// The answer to a direct request came after its session ended: whatever
    /// it says, it must not touch the state of the next one.
    private struct SessionEndedError: Error {}

    /// Each request sent straight to Google that has no answer yet, by the
    /// order they were made in. Later changes to the same tasks are queued
    /// (`shouldQueueEdit(to:changing:)`), and the replay waits for the
    /// answers.
    @ObservationIgnored private var unansweredRequests: [Int: UnansweredRequest] = [:]
    @ObservationIgnored private var unansweredRequestWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var lastRequestOrder = 0
    /// Queued edits whose direct request failed, with that request's order.
    @ObservationIgnored private var failedRequestOrders: [UUID: Int] = [:]

    private func nextRequestOrder() -> Int {
        lastRequestOrder += 1
        return lastRequestOrder
    }

    /// Runs one request that skips the offline queue, noting which tasks it
    /// changes until it is answered.
    private func sendDirectly<Answer: Sendable>(
        _ order: Int,
        changing taskIDs: [String] = [],
        movingBetween listIDs: [String] = [],
        edits: [PendingEdit.Kind],
        accountID: String? = nil,
        knownIDs: [String]? = nil,
        _ request: @MainActor () async throws -> Answer
    ) async throws -> Answer {
        let generation = sessionGeneration
        let session = accountID.flatMap { id in accountSessions.first { $0.accountID == id } }
            ?? edits.first.flatMap { self.session(forListID: PendingEdit(kind: $0).listID) }
        unansweredRequests[order] = UnansweredRequest(
            taskIDs: Set(taskIDs),
            listIDs: Set(listIDs),
            edits: edits,
            accountID: accountID,
            knownIDs: knownIDs
        )
        defer {
            unansweredRequests[order] = nil
            if unansweredRequests.isEmpty { resumeUnansweredRequestWaiters() }
        }
        do {
            let answer = try await request()
            guard generation == sessionGeneration, !wasRemoved(session) else { throw SessionEndedError() }
            return answer
        } catch {
            throw generation == sessionGeneration && !wasRemoved(session) ? error : SessionEndedError()
        }
    }

    private func waitForUnansweredRequests() async {
        while !unansweredRequests.isEmpty {
            await withCheckedContinuation { unansweredRequestWaiters.append($0) }
        }
    }

    private func resumeUnansweredRequestWaiters() {
        let waiters = unansweredRequestWaiters
        unansweredRequestWaiters = []
        waiters.forEach { $0.resume() }
    }

    /// Google's copy of a task is now `task` (a direct request was answered,
    /// or refused and undone): changes queued meanwhile start from it and
    /// stay on screen. False when there are none.
    @discardableResult
    private func rebaseQueuedUpdates(onto task: TaskItem, in listID: String) -> Bool {
        guard pendingEdits.edits.contains(where: { $0.updatesTask(task.id) }) else {
            if pendingEdits.edits.contains(where: { $0.taskID == task.id }) {
                // A delete or move queued meanwhile was made on this copy.
                pendingEdits.rebase(taskID: task.id, updated: task.updated)
                savePendingEdits()
            }
            return false
        }
        pendingEdits.rebaseUpdates(of: task.id, onto: task)
        pendingEdits.rebase(taskID: task.id, updated: task.updated)
        savePendingEdits()
        defer { finishSignOutIfNothingWaits() }
        let shown = pendingEdits.lastUpdate(of: task.id) ?? task
        commitTaskChange(to: listID) { tasks in
            if let index = tasks.firstIndex(where: { $0.id == task.id }) {
                tasks[index] = tasks[index].withFields(of: shown).with(updated: .some(task.updated))
            }
        }
        return true
    }

    /// Shows the fields `taskID` has once its queued updates are sent, in
    /// whichever list it is in now.
    private func showQueuedUpdates(of taskID: String) {
        guard let last = pendingEdits.lastUpdate(of: taskID) else { return }
        for listID in taskLists.map(\.id) where tasks(in: listID).contains(where: { $0.id == taskID }) {
            commitTaskChange(to: listID) { tasks in
                if let index = tasks.firstIndex(where: { $0.id == taskID }) {
                    tasks[index] = tasks[index].withFields(of: last)
                }
            }
        }
    }

    /// A request failed with a network error: show the app as offline until
    /// the path changes or a later request gets through. The strip shows the
    /// queue's own message, so the generic network error is cleared.
    private func markRequestFailedOffline() {
        lastRequestFailedOffline = true
        errorMessage = nil
    }

    private func networkPathChanged(isSatisfied: Bool) {
        isSystemPathSatisfied = isSatisfied
        let wasSatisfied = isNetworkPathSatisfied
        isNetworkPathSatisfied = isSatisfied && !isPathForcedDown
        guard isNetworkPathSatisfied else { return }
        if !wasSatisfied { staleListIDs.formUnion(taskCacheByListID.keys) }
        // A new path is worth a try even if the last request failed.
        lastRequestFailedOffline = false
        startPendingEditSync()
        settingsSync.syncSoon()
        if isSignedIn, !keptEdits.isEmpty, pendingEdits.isEmpty {
            // Edits whose account is not confirmed yet: the lists tell.
            Task { [weak self] in await self?.loadTaskLists() }
        }
    }

    /// Saves each account's edits and conflicts to its own file (named by
    /// its account ID), deleting the file of an account with none left.
    private func savePendingEdits() {
        guard isSignedIn, !isDemoMode else { return }
        let settled = takenWidgetCompletions.filter { !awaitsCompletion($0.value.task.id) }
        for id in settled.keys { takenWidgetCompletions[id] = nil }
        // After the queue is saved: quitting in between leaves an entry too
        // many, never a completion too few.
        defer { showInWidgetAgain(settled) }
        // The single file holds the queue of a session whose account ID is
        // not known yet, and the edits kept from an expired one.
        let usesSingleFile = accountSessions.contains { $0.accountID == nil }
        for session in accountSessions {
            let edits = pendingEdits.edits.filter { self.session(for: $0) === session }
            let conflicts = pendingEditConflicts.filter { self.session(for: $0.edit) === session }
            let kept = session.accountID == nil ? keptEdits : []
            if edits.isEmpty, conflicts.isEmpty, kept.isEmpty {
                pendingEditStore.clearQueue(accountID: session.accountID)
                continue
            }
            pendingEditStore.save(PendingEditSnapshot(
                accountEmail: offlineEmail(of: session),
                queue: PendingEditQueue(edits: edits),
                conflicts: conflicts,
                kept: kept,
                widgetCompletionIDs: takenWidgetCompletions.values
                    .filter { isCompletion($0, of: session) }.map(\.id)
            ), accountID: session.accountID)
        }
        if !usesSingleFile, wroteSingleQueueFile {
            // The account ID became known: its edits are in its own file now.
            saveOnlyKeptEdits()
        }
        wroteSingleQueueFile = usesSingleFile
    }

    /// Leaves only `keptEdits` in the single file.
    private func saveOnlyKeptEdits() {
        guard !keptEdits.isEmpty else {
            pendingEditStore.clearQueue(accountID: nil)
            return
        }
        pendingEditStore.save(PendingEditSnapshot(
            accountEmail: nil,
            queue: PendingEditQueue(),
            conflicts: [],
            kept: keptEdits
        ), accountID: nil)
    }

    /// Reloads every account's queue and conflicts saved by the previous
    /// launch. The saved task cache already shows those edits, so nothing is
    /// re-applied.
    private func restorePendingEdits() {
        guard !isDemoMode else { return }
        moveSingleQueueFileToItsAccount()
        // The one without an ID last: claiming its edits saves every queue.
        for session in accountSessions where session.accountID != nil {
            restorePendingEdits(of: session)
        }
        for session in accountSessions where session.accountID == nil {
            restorePendingEdits(of: session)
        }
    }

    /// Adds one account's saved queue.
    private func restorePendingEdits(of session: GoogleAccountSession) {
        guard let snapshot = pendingEditStore.load(accountID: session.accountID) else { return }
        // A file named by an account ID is that account's, whatever its
        // email now; only the single file is checked (`claimKeptEdits()`).
        if session.accountID == nil {
            var own = snapshot
            own.kept = nil
            keptEdits = (snapshot.kept ?? []) + [own].filter { !$0.isEmpty }
            wroteSingleQueueFile = true
            claimKeptEdits()
            return
        }
        pendingEdits = PendingEditQueue(
            edits: pendingEdits.edits + snapshot.queue.edits.map { tagged($0, for: session) }
        )
        pendingEditConflicts += snapshot.conflicts.map { tagged($0, for: session) }
        takeBackWidgetCompletions(snapshot.widgetCompletionIDs)
    }

    private func tagged(_ edit: PendingEdit, for session: GoogleAccountSession) -> PendingEdit {
        var edit = edit
        edit.accountID = edit.accountID ?? session.accountID
        return edit
    }

    private func tagged(_ conflict: PendingEditConflict, for session: GoogleAccountSession) -> PendingEditConflict {
        PendingEditConflict(
            edit: tagged(conflict.edit, for: session),
            serverTask: conflict.serverTask,
            reason: conflict.reason
        )
    }

    /// The single queue file saved before accounts goes to the account it
    /// names (the first account when it names none), after any queue that
    /// account already has. It holds unsynced edits, so it is never deleted
    /// unread: with no such account here it stays as it is, and moves when
    /// that account is added. Kept too while no account has an ID yet: it
    /// is still the current file then.
    private func moveSingleQueueFileToItsAccount() {
        guard accountSessions.contains(where: { $0.accountID != nil }),
              var own = pendingEditStore.load(accountID: nil)
        else { return }
        let kept = own.kept ?? []
        own.kept = nil
        var staying: [PendingEditSnapshot] = []
        let saved = kept + (own.isEmpty ? [] : [own])
        for snapshot in saved {
            guard let session = offlineSession(named: snapshot.accountEmail), let accountID = session.accountID else {
                staying.append(snapshot)
                continue
            }
            let existing = pendingEditStore.load(accountID: accountID)
            let edits = snapshot.queue.edits.map { tagged($0, for: session) }
            let conflicts = snapshot.conflicts.map { tagged($0, for: session) }
            pendingEditStore.save(PendingEditSnapshot(
                accountEmail: existing?.accountEmail ?? snapshot.accountEmail ?? offlineEmail(of: session),
                queue: PendingEditQueue(edits: (existing?.queue.edits ?? []) + edits),
                conflicts: (existing?.conflicts ?? []) + conflicts,
                widgetCompletionIDs: (existing?.widgetCompletionIDs ?? []) + (snapshot.widgetCompletionIDs ?? [])
            ), accountID: accountID)
        }
        if staying.isEmpty {
            pendingEditStore.clearQueue(accountID: nil)
        } else if staying.count < saved.count {
            pendingEditStore.save(PendingEditSnapshot(
                accountEmail: nil,
                queue: PendingEditQueue(),
                conflicts: [],
                kept: staying
            ), accountID: nil)
        }
    }

    // MARK: - Offline data per account

    /// The account an edit goes to: its own, else its list's (edits queued
    /// before accounts), else the first. Nil when its account was removed.
    private func session(for edit: PendingEdit) -> GoogleAccountSession? {
        if let accountID = edit.accountID {
            return accountSessions.first { $0.accountID == accountID }
        }
        return offlineSession(forListID: edit.listID)
    }

    /// The account a list belongs to; with one account, that account.
    private func offlineSession(forListID listID: String) -> GoogleAccountSession? {
        guard !isDemoMode else { return nil }
        return session(forListID: listID)
            ?? accountIDByDroppedListID[listID].flatMap { id in accountSessions.first { $0.accountID == id } }
            ?? accountSessions.first
    }

    /// The account named by an offline file saved before accounts: the
    /// first account when it names none.
    private func offlineSession(named email: String?) -> GoogleAccountSession? {
        guard let email else { return accountSessions.first }
        return accountSessions.first { session in
            offlineEmail(of: session).map { $0.caseInsensitiveCompare(email) == .orderedSame } ?? false
        }
    }

    /// The email saved with an account's offline files, to check they are
    /// restored for the same account.
    private func offlineEmail(of session: GoogleAccountSession) -> String? {
        if accountSessions.count == 1, let email = googleAccountProfile?.email {
            return email
        }
        return session.email
    }

    /// Whether a list belongs to `session`; with one account every list does.
    private func list(_ list: TaskList, belongsTo session: GoogleAccountSession) -> Bool {
        accountSessions.count == 1 || list.accountID == session.accountID
    }

    /// An edit whose account works: with several accounts, one that must
    /// sign in again, or was removed, waits. A single account's edits follow
    /// the app's own sign-in.
    private func canReplay(_ edit: PendingEdit) -> Bool {
        guard isMultiAccount else { return true }
        guard let session = session(for: edit) else { return edit.accountID == nil }
        return !session.needsSignIn
    }

    private var replayableEditCount: Int { pendingEdits.edits.filter(canReplay).count }

    private var hasReplayableEdits: Bool { pendingEdits.edits.contains(where: canReplay) }

    // MARK: - Widget completions made offline

    /// Takes completions the widget saved while offline into the queue, and
    /// shows them as completed. A task this app has loaded is queued as an
    /// ordinary update (merging with any edit already queued for it). One it
    /// has not, or that the widget saw in another version, is queued as a
    /// status-only completion: the widget never has a task's notes, and the
    /// app's own copy must not be sent over a change made elsewhere. Called
    /// at launch and sign-in, once the lists are known, when the widget
    /// signals a change, and before "Sync and Sign Out". Returns whether
    /// there is something new to send.
    @discardableResult
    func importWidgetCompletions() -> Bool {
        guard isSignedIn, !isDemoMode, !isDisconnecting else { return false }
        defer { noteOtherAccountEdits() }
        // Those in `keptEdits` come back with them, once their account is known.
        let keptIDs = Set(keptEdits.flatMap { $0.widgetCompletionIDs ?? [] })
        let waiting = widgetPendingCompletions.read().filter {
            takenWidgetCompletions[$0.id] == nil && !keptIDs.contains($0.id)
        }
        guard !waiting.isEmpty else { return false }
        let modifiedAt = currentDate()
        var completedIDs: [String: [String]] = [:]
        for completion in waiting {
            // Another account's wait, as its edits do.
            guard case .session(let session) = owner(of: completion) else { continue }
            let accountID = session.accountID
            let listID = syncedListIDs[completion.listID] ?? completion.listID
            let taskID = currentTaskID(completion.task.id)
            // Settled at once by the save below when nothing gets queued.
            takenWidgetCompletions[completion.id] = completion
            let shown = visiblePanes.first(where: { $0.selectedListId == listID })?.tasks
                ?? taskCacheByListID[listID]
            if let original = shown?.first(where: { $0.id == taskID }) {
                // Already completed here, unless the widget saw it open in a
                // newer version: reopened elsewhere since.
                if original.isCompleted {
                    guard !awaitsCompletion(taskID),
                          let seenAt = completion.task.updated, let shownAt = original.updated, seenAt > shownAt
                    else { continue }
                }
                queueWidgetCompletion(completion.task, of: original, in: listID, accountID: accountID, at: modifiedAt)
            } else if PendingEditQueue.isTemporaryID(taskID) || PendingEditQueue.isTemporaryID(listID) {
                // Created offline and gone since: nothing to complete.
                continue
            } else {
                enqueueAfterOthers(
                    .complete(listID: listID, task: completion.task.taskItem(id: taskID)), accountID: accountID
                )
            }
            completedIDs[listID, default: []].append(taskID)
        }
        savePendingEdits()
        guard !completedIDs.isEmpty else { return false }
        scheduleTaskCacheSave()
        updateReminders(afterCompleting: completedIDs)
        return hasReplayableEdits
    }

    /// Shows `original` completed and queues that. When the widget saw another
    /// version, only the status is sent, checked against the newer of the two
    /// copies.
    private func queueWidgetCompletion(
        _ seen: TaskWidgetTaskSnapshot,
        of original: TaskItem,
        in listID: String,
        accountID: String?,
        at modifiedAt: Date
    ) {
        var isAnotherVersion = false
        var newest = original
        if let seenAt = seen.updated, let shownAt = original.updated, seenAt != shownAt,
           original.isCompleted || !pendingEdits.edits.contains(where: { $0.taskID == original.id }) {
            isAnotherVersion = true
            // Both are Google's stamps, in one format that sorts by time.
            if seenAt > shownAt { newest = seen.taskItem(id: original.id) }
        }
        var completed = isAnotherVersion ? original : original.stampedAsModified(at: modifiedAt)
        completed.isCompleted = true
        commitTaskChange(to: listID) { tasks in
            if let index = tasks.firstIndex(where: { $0.id == completed.id }) {
                tasks[index] = completed
            }
        }
        enqueueAfterOthers(
            isAnotherVersion
                ? .complete(listID: listID, task: newest)
                : .update(listID: listID, before: original, after: completed),
            accountID: accountID
        )
    }

    private enum WidgetCompletionOwner {
        case session(GoogleAccountSession)
        /// Made for an account that is not signed in here; it waits for it.
        case unknown
        /// Made under another email than that of the one sign-in here. It
        /// waits for its account, or for the user to delete it.
        case otherAccount
    }

    /// The account the widget saved `completion` for: by its ID, by the
    /// account key of a sign-in without an ID, or, where those don't tell, by
    /// the list, whose id belongs to one account.
    private func owner(of completion: TaskWidgetPendingCompletion) -> WidgetCompletionOwner {
        if let accountID = completion.accountID,
           let session = accountSessions.first(where: { $0.accountID == accountID }) {
            return .session(session)
        }
        if completion.accountID == nil, let key = completion.accountKey {
            let keys = accountSessions.map { TaskWidgetAccountKey.make(email: offlineEmail(of: $0)) }
            if let index = keys.firstIndex(of: key) { return .session(accountSessions[index]) }
            if !keys.contains(nil) { return .otherAccount }
        }
        let listID = syncedListIDs[completion.listID] ?? completion.listID
        guard taskLists.contains(where: { $0.id == listID }),
              let session = offlineSession(forListID: listID)
        else { return .unknown }
        return .session(session)
    }

    private func isCompletion(_ completion: TaskWidgetPendingCompletion, of session: GoogleAccountSession) -> Bool {
        if case .session(let owner) = owner(of: completion) { return owner === session }
        return false
    }

    /// The widget completions that go when the user signs out of every
    /// account: read before the sessions are gone. One for a sign-in that
    /// can't be told stays, as its edits do.
    private func widgetCompletionIDsOfSignOut() -> Set<UUID> {
        let waiting = widgetPendingCompletions.read().filter { completion in
            if completion.accountID != nil { return true }
            if case .session = owner(of: completion) { return true }
            return false
        }
        return Set(waiting.map(\.id)).union(takenWidgetCompletions.keys)
    }

    /// Notes completions an earlier launch or session took into its queue,
    /// which is back.
    private func takeBackWidgetCompletions(_ ids: [UUID]?) {
        guard let ids, !ids.isEmpty else { return }
        for completion in widgetPendingCompletions.read() where ids.contains(completion.id) {
            takenWidgetCompletions[completion.id] = completion
        }
    }

    /// Whether Google still has to get the completion of `taskID`: it is
    /// queued or waits for review, and the task was not reopened since.
    private func awaitsCompletion(_ taskID: String) -> Bool {
        let id = currentTaskID(taskID)
        if pendingEditConflicts.contains(where: { $0.edit.taskID == id }) { return true }
        for edit in pendingEdits.edits.reversed() where edit.taskID == id {
            switch edit.kind {
            case let .createTask(_, task): return task.isCompleted
            case let .update(_, _, after): return after.isCompleted
            case .complete, .delete: return true
            case .move, .createList: continue
            }
        }
        return false
    }

    /// Stops hiding the tasks of `settled` completions in the widget, and
    /// publishes their lists again: a task reopened here was left out.
    private func showInWidgetAgain(_ settled: [UUID: TaskWidgetPendingCompletion]) {
        guard !settled.isEmpty else { return }
        widgetPendingCompletions.remove(ids: Set(settled.keys))
        let taskIDs = Set(settled.values.map { currentTaskID($0.task.id) })
        for listID in taskLists.map(\.id) where !partiallyCachedListIDs.contains(listID) {
            let shown = tasks(in: listID)
            if shown.contains(where: { taskIDs.contains($0.id) && !$0.isCompleted }) {
                publishListToWidget(listID, tasks: shown)
            }
        }
    }

    /// Completed tasks need no reminder. Removed by id as well, for lists
    /// not loaded, which a sync leaves alone.
    private func updateReminders(afterCompleting taskIDsByListID: [String: [String]]) {
        let service = dueDateNotificationService
        enqueueNotificationWork { [weak self] in
            for (listID, taskIDs) in taskIDsByListID {
                await service.removeNotifications(forTaskIDs: taskIDs, inListID: listID)
                await self?.performDueDateNotificationSync(forListID: listID)
            }
        }
    }

    // MARK: - Pending markers

    /// Whether a queued edit still has to reach Google for this task: the
    /// row shows "Waiting to sync" until Google confirms it. Follows the
    /// temporary-to-real id swap, since it reads the queue.
    func isPending(taskID: String) -> Bool {
        guard !isDemoMode else { return false }
        return pendingEdits.edits.contains { edit in
            switch edit.kind {
            case let .createTask(_, task): task.id == taskID
            case let .update(_, _, after): after.id == taskID
            case let .move(_, task, _, _, _): task.id == taskID
            case let .complete(_, task): task.id == taskID
            // A deleted task has no row; a list creation has no task.
            case .delete, .createList: false
            }
        }
    }

    /// Whether this list was created offline and Google has not created it yet.
    func isPending(listID: String) -> Bool {
        guard !isDemoMode else { return false }
        return pendingEdits.edits.contains { edit in
            if case let .createList(pendingListID, _) = edit.kind { return pendingListID == listID }
            return false
        }
    }

    // MARK: - Sign-out with unsynced changes

    /// "Sync and Sign Out": sends the queue first and signs out (or
    /// disconnects) once it is empty, waiting for the connection if needed.
    /// Signs out at once when nothing is unsynced. Stops instead of signing
    /// out when conflicts remain, so they can be reviewed, and when Google
    /// can't save changes for now, since the sign-out would otherwise come
    /// as a surprise at some later sync.
    func signOutAfterSync(disconnecting: Bool = false) async {
        let kind: PendingSignOut = disconnecting ? .disconnect : .signOut
        // Completions the widget saved while offline are synced too.
        importWidgetCompletions()
        guard isSignedIn, !isDemoMode else {
            await performSignOut(kind)
            return
        }
        pendingSignOut = kind
        let generation = sessionGeneration
        // Requests in flight first: one that fails now joins the queue.
        repeat {
            await flushPendingMoves()
            await waitForUnansweredRequests()
            guard generation == sessionGeneration, pendingSignOut != nil else { return }
        } while moveSender != nil || !unansweredRequests.isEmpty
        // Edits of an account that must sign in again cannot be sent now.
        guard hasReplayableEdits else {
            await finishPendingSignOut()
            return
        }
        // Try now even if the path looked unusable: the replay stops on a
        // network error and the sign-out waits for the next attempt.
        startPendingEditSync()
    }

    /// Abandons a pending "Sync and Sign Out"; the sync itself carries on.
    func cancelPendingSignOut() {
        pendingSignOut = nil
    }

    /// Called once nothing is left to send: signs out as asked, or
    /// stops when conflicts still need a decision.
    private func finishPendingSignOut() async {
        guard let kind = pendingSignOut else { return }
        pendingSignOut = nil
        guard pendingEditConflicts.isEmpty else {
            errorMessage = Self.signOutStoppedByConflictsMessage
            return
        }
        // Edits of an account that must sign in again could not be sent.
        guard pendingEdits.isEmpty else {
            let count = pendingEdits.count
            errorMessage = count == 1
                ? "Not signed out: 1 change waits for its account to sign in again."
                : "Not signed out: \(count) changes wait for their account to sign in again."
            return
        }
        await performSignOut(kind)
    }

    /// Finishes a waiting sign-out when the last change it waited for went
    /// without a sync, such as a completion taken back: no replay comes to do
    /// it, and it must not catch the user at some later sync.
    private func finishSignOutIfNothingWaits() {
        guard pendingSignOut != nil, pendingEditSyncTask == nil, unsentChangeCount == 0 else { return }
        Task { [weak self] in
            guard let self, self.pendingEditSyncTask == nil, self.unsentChangeCount == 0 else { return }
            await self.finishPendingSignOut()
        }
    }

    // Each fits the one-line strip at the popover's normal width.
    static let signOutStoppedByConflictsMessage = "Not signed out: review conflicts first."
    static let signOutStoppedByErrorMessage = "Not signed out: Google can’t save changes now."

    private func performSignOut(_ kind: PendingSignOut) async {
        switch kind {
        case .signOut:
            signOut()
        case .disconnect:
            await disconnectGoogleAccount()
        }
    }

    /// Marks the session signed in after a successful sign-in and loads it.
    /// A queue on disk at that moment was kept by a sign-out the user did not
    /// ask for (their own deletes it). It is sent only for the account that
    /// made it. For another account the sign-in waits, with nothing changed,
    /// until the user answers `otherAccountEdits`.
    func completeSignIn(profile: GoogleAccountProfile?) async {
        // Only for a sign-in whose account ID is not known: the others keep
        // their edits in a file of their own, which waits for them.
        if !isSignedIn, let profile, accountSessions.contains(where: { $0.accountID == nil }) {
            let saved = pendingEditStore.load(accountID: nil)
            if let edits = unsentEdits(ofOthersThan: profile.email, in: (saved?.kept ?? []) + [saved].compactMap { $0 }) {
                heldSignIn = profile
                otherAccountEdits = edits
                return
            }
        }
        isSignedIn = true
        googleAccountProfile = profile
        restorePendingEdits()
        importWidgetCompletions()
        await loadTaskLists()
    }

    /// The unsent edits in `snapshots` and the widget's file that were made by
    /// another account than `email`; nil when there are none, or when that
    /// can't be told.
    private func unsentEdits(ofOthersThan email: String?, in snapshots: [PendingEditSnapshot]) -> OtherAccountEdits? {
        guard let email, let key = TaskWidgetAccountKey.make(email: email) else { return nil }
        let others = snapshots.filter { saved in
            !saved.isEmpty && saved.accountEmail.map { $0.caseInsensitiveCompare(email) != .orderedSame } == true
        }
        // One already taken into a queue counts there.
        let taken = Set(others.flatMap { $0.widgetCompletionIDs ?? [] })
        let taps = widgetPendingCompletions.read().filter { tap in
            tap.accountKey.map { $0 != key } == true && !taken.contains(tap.id)
        }
        let count = others.reduce(taps.count) { $0 + $1.queue.count + $1.conflicts.count }
        guard count > 0 else { return nil }
        // The widget's file names its account only by a hash.
        let owners = Dictionary(
            others.compactMap(\.accountEmail).map { (TaskWidgetAccountKey.make(email: $0), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let ownerKeys = Set(owners.keys).union(taps.map(\.accountKey))
        return OtherAccountEdits(
            count: count,
            ownerEmail: ownerKeys.count == 1 ? owners.values.first : nil,
            currentEmail: email
        )
    }

    /// Asks about another account's edits once the account signed in is known.
    private func noteOtherAccountEdits() {
        let edits = accountSessions.contains { $0.accountID == nil }
            ? unsentEdits(ofOthersThan: googleAccountProfile?.email, in: keptEdits)
            : nil
        if edits != otherAccountEdits { otherAccountEdits = edits }
    }

    /// The answer about `otherAccountEdits`: deletes them and finishes the
    /// sign-in, or signs out and keeps them for their account. The returned
    /// task is the load after a sign-in that waited.
    @discardableResult
    func resolveOtherAccountEdits(deleting: Bool) -> Task<Void, Never>? {
        guard otherAccountEdits != nil, !isDemoMode, !isDisconnecting else { return nil }
        let held = heldSignIn
        heldSignIn = nil
        guard deleting else {
            if held == nil {
                // Signed in already: its own unsent edits are kept as well.
                forceSignOut()
            } else {
                otherAccountEdits = nil
                authService.signOut(includingPendingSignIn: true)
                resetAccountSessions()
            }
            return nil
        }
        if let held {
            isSignedIn = true
            googleAccountProfile = held
            restorePendingEdits()
        }
        deleteOtherAccountsEdits()
        otherAccountEdits = nil
        guard held != nil else { return nil }
        importWidgetCompletions()
        return Task { await loadTaskLists() }
    }

    private func deleteOtherAccountsEdits() {
        let others = keptEdits.filter { hasSameEmail(as: $0) == false }
        keptEdits.removeAll { hasSameEmail(as: $0) == false }
        if !others.isEmpty {
            // Also what could not be read of the other account's.
            pendingEditStore.clear(accountID: nil)
        }
        savePendingEdits()
        let taps = widgetPendingCompletions.read().filter {
            if case .otherAccount = owner(of: $0) { true } else { false }
        }.map(\.id)
        widgetPendingCompletions.remove(ids: Set(others.flatMap { $0.widgetCompletionIDs ?? [] } + taps))
    }

    /// Whether `saved` was made by the account signed in now, going by the
    /// emails; nil when either is unknown.
    private func hasSameEmail(as saved: PendingEditSnapshot) -> Bool? {
        guard let savedEmail = saved.accountEmail, let currentEmail = googleAccountProfile?.email else { return nil }
        return savedEmail.caseInsensitiveCompare(currentEmail) == .orderedSame
    }

    /// Puts the `keptEdits` made by the account signed in now ahead of its
    /// own queue. Where an email is unknown (the profile request failed), a
    /// list the edits use tells: its id belongs to one account. Without an
    /// answer they stay as they are, and so do another account's, which only
    /// the user can delete (`otherAccountEdits`).
    /// Returns whether there is something new to send.
    @discardableResult
    private func claimKeptEdits() -> Bool {
        guard isSignedIn, !isDemoMode, !keptEdits.isEmpty else { return false }
        let listIDs = Set(taskLists.map(\.id))
        var claimed: [PendingEditSnapshot] = []
        var undecided: [PendingEditSnapshot] = []
        for kept in keptEdits {
            let usedListIDs = (kept.queue.edits + kept.conflicts.map(\.edit)).map(\.listID)
            if let isSame = hasSameEmail(as: kept) {
                if isSame { claimed.append(kept) } else { undecided.append(kept) }
            } else if usedListIDs.contains(where: { listIDs.contains($0) }) {
                claimed.append(kept)
            } else {
                undecided.append(kept)
            }
        }
        keptEdits = undecided
        takeBackWidgetCompletions(claimed.flatMap { $0.widgetCompletionIDs ?? [] })
        let accountID = accountSessions.first?.accountID
        let edits = claimed.flatMap(\.queue.edits).map { edit in
            var edit = edit
            edit.accountID = edit.accountID ?? accountID
            return edit
        }
        for (index, edit) in edits.enumerated() {
            pendingEdits.insert(edit, at: index)
        }
        pendingEditConflicts = claimed.flatMap(\.conflicts) + pendingEditConflicts
        savePendingEdits()
        return !edits.isEmpty
    }

    /// Google's IDs for the tasks created offline and sent since sign-in, by
    /// their temporary ID, so an open editor can follow its task.
    private(set) var syncedTaskIDs: [String: String] = [:]
    /// The same for lists.
    private(set) var syncedListIDs: [String: String] = [:]

    // MARK: - Offline edit replay

    /// Sends the queued edits to Google in order, checking each against
    /// Google's copy first. Returns when the queue is empty, the connection
    /// drops again, or the session ends.
    func syncPendingEdits() async {
        startPendingEditSync()
        await waitForPendingEditSync()
    }

    /// Awaits the replay in flight, if any (tests and the testing window).
    func waitForPendingEditSync() async {
        while let task = pendingEditSyncTask {
            await task.value
            if pendingEditSyncTask == task { pendingEditSyncTask = nil }
        }
    }

    /// Starts a replay unless one is running: a single replay at a time keeps
    /// the edits in order.
    private func startPendingEditSync() {
        guard pendingEditSyncTask == nil, isSignedIn, !isDemoMode, !isDisconnecting, hasReplayableEdits
        else { return }
        // Debug "Force Offline": nothing may reach Google until it is turned
        // off, which starts the sync.
        guard !isPathForcedDown else { return }
        pendingEditSyncTaskID += 1
        let taskID = pendingEditSyncTaskID
        let generation = sessionGeneration
        pendingEditSyncTask = Task { [weak self] in
            let isFinished = await self?.replayPendingEdits(generation: generation) ?? false
            guard let self, self.pendingEditSyncTaskID == taskID else { return }
            self.pendingEditSyncTask = nil
            // An edit queued during the final reload, or by the next session
            // while this replay was unwinding, found the slot taken. After
            // an error the next trigger retries instead.
            if isFinished || generation != self.sessionGeneration, !self.isOffline {
                self.startPendingEditSync()
            }
            // The queue emptied while a replay was stopping.
            self.finishSignOutIfNothingWaits()
        }
    }

    private enum ReplayOutcome {
        /// Google has the edit (or, for a delete, the task is already gone).
        case sent
        /// The edit was replaced in the queue by what is left of it.
        case continued
        case conflict(PendingEditConflict.Reason, serverTask: TaskItem?)
        case offline
        /// The edit's account must sign in again (others still work): its
        /// edits stay queued and the replay moves on to the other accounts.
        case accountExpired
        /// This copy of the app has a wrong client ID: stop, keep everything.
        case appNotRecognized
        /// Google failed for now (usage limit, 5xx): stop, keep the edit and
        /// those after it, and try again at the next sync trigger.
        /// `serverError` describes a 5xx, which may be about this very edit.
        case retryLater(serverError: String?)
        /// The session ended (sign-out, expired token): stop without saving.
        case stopped
    }

    /// Google's copy of each list fetched by this replay, for the conflict
    /// check; tasks this replay wrote skip the check.
    private var replayServerTasks: [String: [TaskItem]] = [:]
    /// The id Google knows `id` by: the real one once a task created offline
    /// has been sent.
    private func currentTaskID(_ id: String) -> String {
        syncedTaskIDs[id] ?? id
    }

    /// `task` with its id and parent mapped through `currentTaskID`.
    private func withCurrentTaskIDs(_ task: TaskItem) -> TaskItem {
        task.with(id: currentTaskID(task.id), parent: .some(task.parent.map(currentTaskID)))
    }

    /// The queued edit whose request is in flight: edits made meanwhile are
    /// queued after it, never merged into it (`PendingEditQueue.enqueue`).
    private var pendingEditInFlightID: UUID?
    private var replayWrittenTaskIDs: Set<String> = []

    /// True when it sent or settled every edit and reloaded.
    private func replayPendingEdits(generation: Int) async -> Bool {
        // Requests sent directly before anything was queued are answered
        // first: one that fails now still has to go ahead of newer edits.
        // Changes made from now on join the queue.
        repeat {
            await flushPendingMoves()
            await waitForUnansweredRequests()
            guard generation == sessionGeneration else { return false }
        } while moveSender != nil || !unansweredRequests.isEmpty
        failedRequestOrders = [:]
        replayServerTasks = [:]
        replayWrittenTaskIDs = []
        var completed = 0
        var total = replayableEditCount
        pendingEditSyncProgress = PendingEditSyncProgress(completed: 0, total: total)
        defer {
            if generation == sessionGeneration { pendingEditSyncProgress = nil }
        }

        while true {
            if !hasReplayableEdits {
                // A Move command made during the last request joins the queue.
                enqueuePendingMoveBurst()
            }
            // An account that must sign in again keeps its edits for later.
            guard let edit = pendingEdits.edits.first(where: canReplay) else { break }
            guard generation == sessionGeneration, !Task.isCancelled else { return false }
            pendingEditInFlightID = edit.id
            let outcome = await replay(edit, checkingConflicts: true)
            pendingEditInFlightID = nil
            guard generation == sessionGeneration else { return false }
            // Its account was removed meanwhile, and the edit with it.
            guard isWaiting(edit) else { continue }
            switch outcome {
            case .sent:
                pendingEdits.remove(id: edit.id)
                completed += 1
            case .continued:
                break
            case let .conflict(reason, serverTask):
                // The queue's copy: part of the edit may have been saved.
                let left = pendingEdits.edits.first { $0.id == edit.id } ?? edit
                pendingEdits.remove(id: edit.id)
                pendingEditConflicts.append(PendingEditConflict(edit: left, serverTask: serverTask, reason: reason))
                completed += 1
            case .offline:
                markRequestFailedOffline()
                savePendingEdits()
                return false
            case .accountExpired:
                break
            case .appNotRecognized:
                pendingSignOut = nil
                errorMessage = Self.appNotRecognizedMessage
                savePendingEdits()
                return false
            case let .retryLater(serverError):
                guard let serverError, pendingEdits.noteServerError(id: edit.id, at: currentDate()) else {
                    // Lists are not fetched while edits wait: say why.
                    let stopsSignOut = pendingSignOut != nil
                    pendingSignOut = nil
                    errorMessage = stopsSignOut ? Self.signOutStoppedByErrorMessage : Self.syncDelayedMessage
                    savePendingEdits()
                    return false
                }
                // The queue's copy knows that the edit was sent, and Google
                // may have it.
                var failed = pendingEdits.edits.first { $0.id == edit.id } ?? edit
                failed.failedTries = nil
                failed.failingSince = nil
                pendingEdits.remove(id: edit.id)
                pendingEditConflicts.append(
                    PendingEditConflict(edit: failed, serverTask: nil, reason: .failed(message: serverError))
                )
                completed += 1
            case .stopped:
                return false
            }
            savePendingEdits()
            total = max(total, completed + replayableEditCount)
            pendingEditSyncProgress = PendingEditSyncProgress(completed: completed, total: total)
        }

        lastRequestFailedOffline = false
        if errorMessage == Self.syncDelayedMessage || errorMessage == Self.signOutStoppedByErrorMessage {
            errorMessage = nil
        }
        pendingEditSyncProgress = nil
        replayServerTasks = [:]
        if completed > 0, pendingEdits.isEmpty, pendingEditConflicts.isEmpty {
            showSyncedConfirmation()
        }
        if pendingSignOut != nil {
            await finishPendingSignOut()
            // Stopped by a conflict: carry on and show Google's copy, so
            // Keep Google's leaves that on screen.
            guard generation == sessionGeneration else { return true }
        }
        // Google's copy now includes every edit; show it as Google has it.
        await loadTaskLists()
        return true
    }

    /// Shown while a temporary error at Google holds the queue up.
    static let appNotRecognizedMessage = "Google doesn’t recognize this copy of TaskMenu. Your sign-ins are kept: install TaskMenu again."
    static let syncDelayedMessage = "Google can’t save changes now. Will retry."

    /// Whether `edit` still waits to be sent, in the queue or for review: it
    /// leaves both when its account is removed, during any fetch of a replay.
    private func isWaiting(_ edit: PendingEdit) -> Bool {
        pendingEdits.edits.contains { $0.id == edit.id } || pendingEditConflicts.contains { $0.id == edit.id }
    }

    /// Sends one queued edit. With `checkingConflicts`, an edit to a task
    /// that changed or vanished on Google since it was queued is not sent.
    private func replay(_ edit: PendingEdit, checkingConflicts: Bool) async -> ReplayOutcome {
        // The edit's own account, never the one the panes happen to show.
        let api = session(for: edit)?.api ?? self.api(forListID: edit.listID)
        let generation = sessionGeneration
        // An id still temporary here means the create it depends on failed.
        if edit.dependsOnTemporaryID {
            return .conflict(.failed(message: "It depends on a change that could not be saved."), serverTask: nil)
        }

        if checkingConflicts, let base = edit.serverBase, !replayWrittenTaskIDs.contains(base.id) {
            let serverTasks: [TaskItem]
            do {
                serverTasks = try await replayServerCopy(of: edit.listID, api: api)
            } catch {
                return outcome(for: error, edit: edit)
            }
            if let serverTask = serverTasks.first(where: { $0.id == base.id }) {
                if case .move = edit.kind, serverTask.parent != base.parent,
                   !Self.hasApplied(edit, serverTask: serverTask, in: serverTasks) {
                    // Google does not restamp a task that is nested.
                    return .conflict(.changedElsewhere, serverTask: serverTask)
                }
                if case .delete = edit.kind, hasUnseenSubtasks(edit, in: serverTasks) {
                    return .conflict(.changedElsewhere, serverTask: serverTask)
                }
                if let baseUpdated = base.updated, let serverUpdated = serverTask.updated, serverUpdated != baseUpdated {
                    // Google may have applied this very edit before its
                    // reply was lost: then it is done, not a conflict.
                    if Self.hasApplied(edit, serverTask: serverTask, in: serverTasks) {
                        recordWrite(serverTask, by: edit)
                        return .sent
                    }
                    // A new stamp over the same fields is not a change this
                    // edit would overwrite: Google restamps a task and its
                    // subtasks when they move to another list.
                    if !Self.onlyStampChanged(for: edit, base: base, serverTask: serverTask) {
                        return .conflict(.changedElsewhere, serverTask: serverTask)
                    }
                }
            } else {
                if case let .move(listID, _, _, _, destinationListID?) = edit.kind {
                    // Already in the destination: the move reached Google.
                    do {
                        if let moved = try await replayServerCopy(of: destinationListID, api: api).first(where: { $0.id == base.id }) {
                            recordWrite(moved)
                            replayServerTasks[listID] = nil
                            replayServerTasks[destinationListID] = nil
                            return .sent
                        }
                    } catch {
                        return outcome(for: error, edit: edit)
                    }
                }
                do {
                    if let found = try await findInAnotherList(base.id, than: edit.listID, api: api) {
                        return await replay(edit, ofTaskMovedTo: found.listID, serverTask: found.task, base: base, api: api)
                    }
                } catch {
                    return outcome(for: error, edit: edit)
                }
                if case .delete = edit.kind { return .sent }
                return .conflict(.deletedElsewhere, serverTask: nil)
            }
        }

        if edit.sendAttempted != true {
            // What Google has before a create, so that the retry after a lost
            // reply cannot take an older task or list for the new one.
            var knownIDs: [String]?
            do {
                switch edit.kind {
                case .createList:
                    knownIDs = self.knownIDs(try await api.listTaskLists().map(\.id))
                case let .createTask(listID, _):
                    knownIDs = self.knownIDs(try await replayServerCopy(of: listID, api: api).map(\.id))
                default:
                    break
                }
            } catch {
                return outcome(for: error, edit: edit)
            }
            guard generation == sessionGeneration else { return .stopped }
            // Saved before sending: if no reply comes, even after a relaunch,
            // the retry knows that Google may have the edit.
            pendingEdits.markSendAttempted(id: edit.id, knownIDs: knownIDs)
            savePendingEdits()
        }
        // The other accounts' edits can still be sent.
        guard isWaiting(edit) else { return .continued }
        do {
            switch edit.kind {
            case let .createList(temporaryID, title):
                var existing: TaskList?
                if edit.sendAttempted == true {
                    // Sent before without a reply: Google may have it.
                    existing = try await api.listTaskLists().first { list in
                        list.title == title && !isKnownList(list.id, to: edit)
                    }
                    guard isWaiting(edit) else { return .continued }
                }
                let list: TaskList
                if let existing {
                    list = existing
                } else {
                    list = try await api.createTaskList(title: title)
                }
                guard isSignedIn else { return .stopped }
                guard isWaiting(edit) else { return .continued }
                adoptCreatedList(temporaryID: temporaryID, list: list)
                return .sent

            case let .createTask(listID, task):
                var existing: TaskItem?
                if edit.sendAttempted == true {
                    existing = try await taskCreatedWithoutReply(task, in: listID, knownIDs: edit.knownIDs, api: api)
                    guard isWaiting(edit) else { return .continued }
                }
                let created: TaskItem
                if let existing {
                    created = existing
                } else {
                    created = try await api.createTask(
                        listId: listID,
                        title: task.title,
                        notes: task.notes,
                        due: task.due,
                        parentId: task.parent
                    )
                }
                guard isSignedIn else { return .stopped }
                guard isWaiting(edit) else { return .continued }
                adoptCreatedTask(temporaryID: task.id, created: created, in: listID)
                replayWrittenTaskIDs.insert(created.id)
                // Google creates tasks open and without a deadline; what was
                // set offline is still owed, as an update queued in the
                // create's place. One completed there since stays completed.
                var after = created
                if task.isCompleted { after.isCompleted = true }
                if created.deadlineDate == nil { after.deadline = task.deadline }
                if !PendingEditQueue.hasSameFields(created, after) {
                    pendingEdits.replace(id: edit.id, with: .update(listID: listID, before: created, after: after))
                    return .continued
                }
                return .sent

            case let .update(listID, before, after):
                var sent = after
                if !checkingConflicts, let latest = try await api.listTasks(
                    listId: listID,
                    showCompleted: true,
                    showHidden: true
                ).first(where: { $0.id == after.id }) {
                    // An update sends every field: keeping mine must not put
                    // back those only the other device changed.
                    sent = latest.applyingChanges(from: before, to: after)
                    guard generation == sessionGeneration else { return .stopped }
                }
                guard isWaiting(edit) else { return .continued }
                let changesDeadline = PendingEditQueue.changesDeadline(from: before, to: after)
                let result: TaskItem
                do {
                    result = try await api.updateTask(
                        listId: listID,
                        taskId: after.id,
                        task: sent,
                        changesDeadline: changesDeadline
                    )
                } catch APIError.serverError(400, let body) where changesDeadline && after.deadline != nil {
                    guard generation == sessionGeneration else { return .stopped }
                    guard isWaiting(edit) else { return .continued }
                    return await saveWithoutRefusedDeadline(edit, sent: sent, body: body, api: api)
                }
                guard isSignedIn else { return .stopped }
                recordWrite(result)
                return .sent

            case let .delete(listID, task):
                do {
                    try await api.deleteTask(listId: listID, taskId: task.id)
                } catch APIError.serverError(404, _) {
                    // Already gone: what the delete wanted.
                }
                guard isSignedIn else { return .stopped }
                return .sent

            case let .complete(listID, task):
                // Status only: the widget never had the task's notes.
                let result = try await api.setTaskCompleted(listId: listID, taskId: task.id)
                guard isSignedIn else { return .stopped }
                recordWrite(result, by: edit)
                return .sent

            case let .move(listID, task, parentID, previousID, destinationListID):
                let result = try await api.moveTask(
                    listId: listID,
                    taskId: task.id,
                    parentId: parentID,
                    previousTaskId: previousID,
                    destinationListId: destinationListID
                )
                guard isSignedIn else { return .stopped }
                recordWrite(result)
                if let destinationListID {
                    // The task and its subtasks changed lists: copies of
                    // either list fetched before the move no longer show it.
                    replayServerTasks[listID] = nil
                    replayServerTasks[destinationListID] = nil
                }
                return .sent
            }
        } catch {
            if Self.endsSession(error), edit.sendAttempted != true {
                // Refused, so Google does not have it. Before the sign-out
                // that follows saves the queue.
                pendingEdits.unmarkSendAttempted(id: edit.id)
            }
            if case APIError.serverError(404, _) = error,
               edit.updatesTask(edit.taskID ?? "") || edit.completesTask(edit.taskID ?? "") {
                return .conflict(.deletedElsewhere, serverTask: nil)
            }
            return outcome(for: error, edit: edit)
        }
    }

    /// Another device moved the task of `edit` to `listID`: the edit follows
    /// it there, unless the task was also changed.
    private func replay(
        _ edit: PendingEdit,
        ofTaskMovedTo listID: String,
        serverTask: TaskItem,
        base: TaskItem,
        api: any TasksAPIProtocol
    ) async -> ReplayOutcome {
        if case .move(_, _, _, _, nil) = edit.kind {
            return .conflict(.failed(message: "Another device moved the task to another list."), serverTask: nil)
        }
        pendingEdits.follow(taskID: base.id, from: edit.listID, to: listID)
        savePendingEdits()
        // The move itself gave the task a new parent and stamp.
        let sameFields = switch edit.kind {
        case .move: PendingEditQueue.hasSameFields(serverTask, base)
        default: Self.onlyStampChanged(for: edit, base: base, serverTask: serverTask)
        }
        var followed = edit
        followed.move(toList: listID)
        do {
            let serverTasks = try await replayServerCopy(of: listID, api: api)
            if Self.hasApplied(followed, serverTask: serverTask, in: serverTasks) {
                recordWrite(serverTask, by: followed)
                return .sent
            }
            if !sameFields || hasUnseenSubtasks(followed, in: serverTasks) {
                return .conflict(.changedElsewhere, serverTask: serverTask)
            }
        } catch {
            return outcome(for: error, edit: edit)
        }
        return await replay(followed, checkingConflicts: false)
    }

    /// Google's copy of a task missing from `listID`, if another list has it.
    /// Only its own account's: a task never moves between accounts.
    private func findInAnotherList(
        _ taskID: String,
        than listID: String,
        api: any TasksAPIProtocol
    ) async throws -> (listID: String, task: TaskItem)? {
        let accountID = taskLists.first { $0.id == listID }?.accountID
        for list in taskLists
            where list.id != listID && list.accountID == accountID && !PendingEditQueue.isTemporaryID(list.id) {
            if let task = try await replayServerCopy(of: list.id, api: api).first(where: { $0.id == taskID }) {
                return (list.id, task)
            }
        }
        return nil
    }

    /// Whether Google would delete, with the task of `edit`, a subtask the
    /// user did not see, or saw before another device changed it.
    private func hasUnseenSubtasks(_ edit: PendingEdit, in serverTasks: [TaskItem]) -> Bool {
        guard case let .delete(_, task) = edit.kind, let seen = edit.knownSubtasks else { return false }
        let beneath = Set(taskIDsIncludingDescendants(of: task.id, in: serverTasks)).subtracting([task.id])
        return serverTasks.contains { subtask in
            guard beneath.contains(subtask.id), !replayWrittenTaskIDs.contains(subtask.id) else { return false }
            guard let known = seen.first(where: { $0.id == subtask.id }) else { return true }
            return known.updated != subtask.updated && !PendingEditQueue.hasSameFields(known, subtask)
        }
    }

    /// Google refused `edit`, an update that sets a deadline, as it does for
    /// one on a repeating task. Its other changes are sent without it, so that
    /// only the deadline is left for review.
    private func saveWithoutRefusedDeadline(
        _ edit: PendingEdit,
        sent: TaskItem,
        body: String?,
        api: any TasksAPIProtocol
    ) async -> ReplayOutcome {
        let refusal = PendingEditConflict.Reason.failed(message: Self.deadlineRefusalMessage(body))
        guard case let .update(listID, before, after) = edit.kind else { return .conflict(refusal, serverTask: nil) }
        var others = after
        others.deadline = before.deadline
        guard !PendingEditQueue.hasSameFields(before, others) else { return .conflict(refusal, serverTask: nil) }
        let generation = sessionGeneration
        var rest = sent
        rest.deadline = before.deadline
        do {
            let result = try await api.updateTask(listId: listID, taskId: after.id, task: rest, changesDeadline: false)
            guard generation == sessionGeneration else { return .stopped }
            recordWrite(result)
            var withDeadline = result
            withDeadline.deadline = after.deadline
            let left = PendingEdit.Kind.update(listID: listID, before: result, after: withDeadline)
            pendingEdits.replace(id: edit.id, with: left)
            if let index = pendingEditConflicts.firstIndex(where: { $0.id == edit.id }) {
                pendingEditConflicts[index] = PendingEditConflict(
                    edit: PendingEdit(id: edit.id, kind: left, accountID: edit.accountID),
                    serverTask: nil,
                    reason: refusal
                )
                savePendingEdits()
            }
            return .conflict(refusal, serverTask: nil)
        } catch {
            guard generation == sessionGeneration else { return .stopped }
            return outcome(for: error, edit: edit)
        }
    }

    /// Google's copy of `listID` for this replay: fetched once, then reused
    /// until a move to another list changes it. A missing list has no tasks.
    private func replayServerCopy(of listID: String, api: any TasksAPIProtocol) async throws -> [TaskItem] {
        if let fetched = replayServerTasks[listID] { return fetched }
        do {
            let tasks = try await api.listTasks(listId: listID, showCompleted: true, showHidden: true)
            replayServerTasks[listID] = tasks
            return tasks
        } catch APIError.serverError(404, _) {
            replayServerTasks[listID] = []
            return []
        }
    }

    /// Whether `listID` is one Google had before `edit`, a list creation, was
    /// first sent, or that this device knows otherwise.
    private func isKnownList(_ listID: String, to edit: PendingEdit) -> Bool {
        guard let knownIDs = edit.knownIDs else { return taskLists.contains { $0.id == listID } }
        return self.knownIDs(knownIDs).contains(listID)
    }

    /// A task on Google that a create sent before, whose reply never came,
    /// made: same title, notes, due date and parent, and not one Google had
    /// before that request (`knownIDs`) or this device created or changed
    /// otherwise. Where it is not known what Google had, only an open task
    /// counts: that is how Google creates them.
    private func taskCreatedWithoutReply(
        _ task: TaskItem,
        in listID: String,
        knownIDs: [String]?,
        api: any TasksAPIProtocol
    ) async throws -> TaskItem? {
        let known = Set(self.knownIDs(knownIDs ?? (taskCacheByListID[listID] ?? []).map(\.id)))
            .union(syncedTaskIDs.values)
            .union(replayWrittenTaskIDs)
        func normalizedNotes(_ notes: String?) -> String? { notes?.isEmpty == true ? nil : notes }
        return try await replayServerCopy(of: listID, api: api).first { candidate in
            !known.contains(candidate.id)
                && (knownIDs != nil || !candidate.isCompleted)
                && candidate.title == task.title
                && normalizedNotes(candidate.notes) == normalizedNotes(task.notes)
                && candidate.due?.prefix(10) == task.due?.prefix(10)
                && candidate.parent == task.parent
        }
    }

    /// Whether Google's copy already shows what `edit` asks for: the same
    /// fields for an update, the same place for a move within a list.
    private static func hasApplied(_ edit: PendingEdit, serverTask: TaskItem, in serverTasks: [TaskItem]) -> Bool {
        switch edit.kind {
        case let .update(_, before, after):
            // Whatever else changed there, every field this edit changes
            // already has its new value.
            return PendingEditQueue.hasSameFields(serverTask, serverTask.applyingChanges(from: before, to: after))
        case .complete:
            return serverTask.isCompleted
        case let .move(_, _, parentID, previousID, nil):
            guard serverTask.parent == parentID else { return false }
            let siblings = serverTasks
                .filter { $0.parent == parentID }
                .sorted { ($0.position ?? "") < ($1.position ?? "") }
            guard let index = siblings.firstIndex(where: { $0.id == serverTask.id }) else { return false }
            return (index > 0 ? siblings[index - 1].id : nil) == previousID
        default:
            return false
        }
    }

    /// Whether Google's copy differs from the one an edit was made on only by
    /// its `updated` stamp: the same title, notes, status and dates, and for
    /// a move also the same parent. Google restamps the subtasks of a task
    /// that moves to another list.
    private static func onlyStampChanged(for edit: PendingEdit, base: TaskItem, serverTask: TaskItem) -> Bool {
        switch edit.kind {
        case .update, .delete:
            return PendingEditQueue.hasSameFields(serverTask, base)
        case .complete:
            // The widget never has the notes and the deadline, and the
            // completion leaves them.
            var seen = base
            seen.notes = serverTask.notes
            seen.deadline = serverTask.deadline
            return PendingEditQueue.hasSameFields(serverTask, seen)
        case .move:
            return serverTask.parent == base.parent && PendingEditQueue.hasSameFields(serverTask, base)
        case .createList, .createTask:
            return false
        }
    }

    /// What a failed request means for the replay: offline stops it and
    /// keeps the edit, and so does a temporary error at Google (a timeout,
    /// a usage limit, a 5xx), without marking the app offline; the next
    /// sync trigger (a refresh, opening the menu, a new edit, a network
    /// change) tries again. An expired session goes through the usual
    /// sign-out; anything else is reported for review and the replay moves on.
    private func outcome(for error: Error, edit: PendingEdit) -> ReplayOutcome {
        guard isWaiting(edit) else { return .continued }
        if Self.isNetworkError(error) { return .offline }
        if Self.isAppNotRecognized(error) { return .appNotRecognized }
        if case let APIError.serverError(status, body) = error {
            if status >= 500 {
                return .retryLater(serverError: "Google could not save this change (error \(status)).")
            }
            if status == 408 || status == 429 || GoogleTasksErrorResponse.isUsageLimit(status: status, body: body) {
                return .retryLater(serverError: nil)
            }
        }
        if let apiError = error as? APIError {
            switch apiError {
            case .unauthorized, .insufficientScope:
                // With several accounts only this one signs out; the others
                // keep syncing.
                if isMultiAccount, let session = session(for: edit) {
                    expireAccount(session, error: error)
                    return isSignedIn ? .accountExpired : .stopped
                }
                handleError(error)
                return .stopped
            default:
                break
            }
        }
        let message = if case let APIError.serverError(status, body) = error {
            status == 404
                ? "The task, its parent or its list no longer exists."
                : GoogleErrorText.message(in: body) ?? "Error \(status)."
        } else {
            (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        return .conflict(.failed(message: message), serverTask: nil)
    }

    /// Notes Google's new stamp for a task this device just wrote, for the
    /// rest of this replay and for edits a later replay sends.
    private func recordWrite(_ result: TaskItem) {
        replayWrittenTaskIDs.insert(result.id)
        pendingEdits.rebase(taskID: result.id, updated: result.updated)
    }

    private func replaceIDInReminders(_ temporaryID: String, with id: String) {
        let dueDateNotificationService = dueDateNotificationService
        enqueueNotificationWork {
            await dueDateNotificationService.replaceID(temporaryID, with: id)
        }
    }

    /// As `recordWrite(_:)`, for `edit`, unless that would hide another
    /// device's change from an edit queued after it. A widget completion may
    /// have been made on a newer copy than the app's, and an edit that Google
    /// already had may have come with other changes.
    private func recordWrite(_ result: TaskItem, by edit: PendingEdit) {
        if case let .complete(listID, seen) = edit.kind,
           pendingEdits.edits.contains(where: { later in
               later.id != edit.id && later.taskID == result.id
                   && later.serverBase.map { $0.updated != seen.updated } == true
           }) {
            // Fetched before the completion.
            replayServerTasks[listID] = nil
            return
        }
        if case let .update(_, _, after) = edit.kind, !PendingEditQueue.hasSameFields(result, after) { return }
        recordWrite(result)
    }

    /// Swaps a list's temporary id for Google's everywhere it is used.
    private func adoptCreatedList(temporaryID: String, list: TaskList) {
        syncedListIDs[temporaryID] = list.id
        replaceIDInReminders(temporaryID, with: list.id)
        noteCreatedHere(list.id)
        pendingEdits.replaceListID(temporaryID, with: list.id)
        for index in pendingEditConflicts.indices {
            pendingEditConflicts[index].edit.replaceListID(temporaryID, with: list.id)
        }
        if let index = taskLists.firstIndex(where: { $0.id == temporaryID }) {
            var list = list
            list.accountID = taskLists[index].accountID
            taskLists[index] = list
            // Fetched before the reply was known to be lost: not twice.
            taskLists = taskLists.enumerated().filter { $0.offset == index || $0.element.id != list.id }.map(\.element)
        }
        if let cached = taskCacheByListID.removeValue(forKey: temporaryID) {
            taskCacheByListID[list.id] = cached
        }
        for pane in allPanes where pane.selectedListId == temporaryID {
            setSelectedList(list.id, in: pane)
        }
        for index in savedViews.indices {
            savedViews[index].replaceListIDs([temporaryID: list.id])
        }
        if newTaskListID == temporaryID { setNewTaskList(list.id) }
        persistSavedViews()
        // Their tasks must not point at the temporary list any more.
        for pane in allPanes where pane.selectedViewID != nil { rebuildView(in: pane) }
        publishCatalogToWidget()
        scheduleTaskCacheSave()
    }

    /// Swaps a task's temporary id for Google's, in the queue, the list, and
    /// its subtasks' parent links.
    private func adoptCreatedTask(temporaryID: String, created: TaskItem, in listID: String) {
        syncedTaskIDs[temporaryID] = created.id
        replaceIDInReminders(temporaryID, with: created.id)
        noteCreatedHere(created.id)
        pendingEdits.replaceTaskID(temporaryID, with: created.id)
        for index in pendingEditConflicts.indices {
            pendingEditConflicts[index].edit.replaceTaskID(temporaryID, with: created.id)
        }
        pendingEdits.rebase(taskID: created.id, updated: created.updated)
        // A queued move may have it on screen in another list already.
        let holdingListIDs = taskCacheByListID.filter { id, tasks in
            id != listID && tasks.contains { $0.id == temporaryID || $0.parent == temporaryID }
        }.keys
        for listID in [listID] + holdingListIDs {
            commitTaskChange(to: listID) { tasks in
                // Google's copy may be on screen already: not twice.
                if tasks.contains(where: { $0.id == temporaryID }) {
                    tasks.removeAll { $0.id == created.id }
                }
                tasks = tasks.map { task in
                    if task.id == temporaryID {
                        return task.with(id: created.id, updated: .some(created.updated))
                    }
                    if task.parent == temporaryID {
                        return task.with(parent: .some(created.id))
                    }
                    return task
                }
            }
        }
    }

    /// Settles a conflict: `keepingMine` sends the queued edit without the
    /// conflict check, an update as Google's copy with only the fields it
    /// changed; otherwise it is discarded and Google's copy stays.
    /// A task or list to create goes back through the queue instead, which
    /// knows how to follow it with a completion and how to retry it without
    /// creating it twice when the reply is lost.
    func resolveConflict(_ id: UUID, keepingMine: Bool) async {
        guard !isDisconnecting else { return }
        guard let index = pendingEditConflicts.firstIndex(where: { $0.id == id }) else { return }
        let conflict = pendingEditConflicts[index]
        guard keepingMine else {
            pendingEditConflicts.remove(at: index)
            savePendingEdits()
            return
        }

        if let create = createEdit(for: conflict) {
            let generation = sessionGeneration
            let placed = await placedWhereItCanBeCreated(create)
            guard generation == sessionGeneration,
                  let index = pendingEditConflicts.firstIndex(where: { $0.id == id })
            else { return }
            pendingEditConflicts.remove(at: index)
            await createAgain(placed)
            return
        }

        let generation = sessionGeneration
        replayWrittenTaskIDs = []
        let outcome: ReplayOutcome
        if conflict.reason == .deletedElsewhere {
            // A move or delete of a task Google no longer has: nothing to send.
            outcome = .sent
        } else {
            outcome = await replay(conflict.edit, checkingConflicts: false)
        }
        guard generation == sessionGeneration else { return }

        switch outcome {
        case .sent, .continued:
            pendingEditConflicts.removeAll { $0.id == id }
            savePendingEdits()
            await syncPendingEdits()
            await loadTaskLists()
        case .offline:
            markRequestFailedOffline()
            handleError(APIError.networkError(URLError(.notConnectedToInternet)))
        case .retryLater:
            // The conflict stays in the list for another try.
            errorMessage = "Google couldn't save this change right now. Try again in a moment."
        case .appNotRecognized:
            errorMessage = Self.appNotRecognizedMessage
        case .conflict(let reason, _):
            if case let .failed(message) = reason {
                errorMessage = message
            } else if let index = pendingEditConflicts.firstIndex(where: { $0.id == id }) {
                // Deleted there since: the next Review says so.
                pendingEditConflicts[index] = PendingEditConflict(edit: conflict.edit, serverTask: nil, reason: reason)
                savePendingEdits()
            }
        case .accountExpired, .stopped:
            return
        }
    }

    /// The create that keeping mine in `conflict` comes down to, if any: one
    /// that failed, or a new copy, as edited, of a task Google no longer has.
    private func createEdit(for conflict: PendingEditConflict) -> PendingEdit? {
        switch conflict.edit.kind {
        case .createList, .createTask:
            return conflict.edit
        case let .update(listID, _, after) where conflict.reason == .deletedElsewhere:
            let copy = after.with(id: PendingEditQueue.makeTemporaryID(), parent: .some(nil))
            return PendingEdit(kind: .createTask(listID: listID, task: copy), accountID: conflict.edit.accountID)
        default:
            return nil
        }
    }

    /// `edit`, a create, out from under a parent that is gone, and in the
    /// first list when its own is gone: Google would refuse it for good. One
    /// whose parent or list is itself waiting to be created stays as it is.
    private func placedWhereItCanBeCreated(_ edit: PendingEdit) async -> PendingEdit {
        guard case let .createTask(listID, task) = edit.kind else { return edit }
        let api = session(for: edit)?.api ?? self.api(forListID: listID)
        let waiting = pendingEdits.edits + pendingEditConflicts.map(\.edit)
        var placedListID = listID
        var parentID = task.parent
        if !waiting.contains(where: { if case .createList(listID, _) = $0.kind { true } else { false } }) {
            guard let lists = try? await api.listTaskLists(), let first = lists.first else { return edit }
            if !lists.contains(where: { $0.id == listID }) {
                placedListID = first.id
                parentID = nil
            }
        }
        if let id = parentID, !waiting.contains(where: { $0.createsTask(id) }) {
            guard let tasks = try? await api.listTasks(listId: placedListID, showCompleted: true, showHidden: true)
            else { return edit }
            if !tasks.contains(where: { $0.id == id }) { parentID = nil }
        }
        guard placedListID != listID || parentID != task.parent else { return edit }
        return PendingEdit(kind: .createTask(listID: placedListID, task: task.with(parent: .some(parentID))), accountID: edit.accountID)
    }

    /// Queues `edit`, a create the reload after the replay took off the
    /// screen, shows what it creates again, and sends it.
    private func createAgain(_ edit: PendingEdit) async {
        pendingEdits.insert(edit, at: pendingEdits.count)
        savePendingEdits()
        switch edit.kind {
        case let .createList(listID, title) where !taskLists.contains { $0.id == listID }:
            var list = TaskList(id: listID, title: title, selfLink: nil, updated: nil)
            list.accountID = edit.accountID
            taskLists.append(list)
            sortTaskListsByAccount()
            taskCacheByListID[listID] = []
        case let .createTask(listID, task) where taskLists.contains { $0.id == listID }:
            commitTaskChange(to: listID) { tasks in
                if !tasks.contains(where: { $0.id == task.id }) { tasks.insert(task, at: 0) }
            }
        default:
            break
        }
        scheduleTaskCacheSave()
        await syncPendingEdits()
    }

    // MARK: - Widget snapshot publishing

    /// Publishes the current list catalog (titles, membership, default list,
    /// sign-in state) to the shared widget snapshot. Called after
    /// `loadTaskLists()` replaces `taskLists` — which covers sign-in/
    /// bootstrap once lists are known, an explicit refresh, and the
    /// missing-list 404 recovery's re-fetch — and after `createTaskList`
    /// appends a new list. Demo mode never reaches the publisher, so sample
    /// lists cannot leak into a production widget snapshot.
    private func publishCatalogToWidget() {
        guard !isDemoMode else { return }
        publishAccountKeyToWidget()
        widgetSnapshotPublisher.publishCatalog(
            authentication: isSignedIn ? .signedIn : .signedOut,
            lists: ordinaryLists,
            defaultListID: widgetDefaultListID(primaryPane.selectedListId)
        )
        publishAccountLooksToWidget(force: true)
        publishSavedViewsToWidget(force: true)
    }

    /// Lists name their account by its ID. Until it is known, the widget gets
    /// a key made from the email instead.
    private func publishAccountKeyToWidget() {
        let session = accountSessions.first { $0.accountID == nil }
        widgetSnapshotPublisher.setAccountKey(
            TaskWidgetAccountKey.make(email: session.flatMap { offlineEmail(of: $0) })
        )
    }

    /// The last looks handed to the widget, so unchanged ones are not
    /// rewritten on every appearance or session change.
    @ObservationIgnored private var publishedWidgetAccountLooks: [TaskWidgetAccountLook]?
    @ObservationIgnored private var publishedWidgetViews: [TaskWidgetViewSnapshot]?

    /// Shares the saved views' definitions with the widget: names, lists,
    /// filter text and sort, never emails or short names.
    private func publishSavedViewsToWidget(force: Bool = false) {
        guard !isDemoMode else { return }
        let views = (savedViews + changedFixedViews).map(TaskWidgetViewSnapshot.init)
        guard force || views != publishedWidgetViews else { return }
        publishedWidgetViews = views
        widgetSnapshotPublisher.publishSavedViews(views)
    }

    /// Each account's color and icon for the widget header, in account
    /// order; none with one account (the header then needs no account).
    private func publishAccountLooksToWidget(force: Bool = false) {
        guard !isDemoMode else { return }
        let accountIDs = accountSessions.compactMap(\.accountID)
        let looks: [TaskWidgetAccountLook] = accountIDs.count < 2 ? [] : accountIDs.compactMap { accountID in
            guard let appearance = accountAppearances[accountID] else { return nil }
            return TaskWidgetAccountLook(
                accountID: accountID,
                colorHex: appearance.colorHex,
                iconName: AccountIcon.resolved(appearance.iconName)
            )
        }
        guard force || looks != publishedWidgetAccountLooks else { return }
        publishedWidgetAccountLooks = looks
        widgetSnapshotPublisher.publishAccountLooks(looks)
    }

    /// Publishes one list's current open-task content: every accepted
    /// `cacheFetchedTasks` result (a foreground load or the account-wide/
    /// menu-bar sweep) and every `commitTaskChange` result (a local
    /// mutation, including a rollback). `requestStartedAt` defaults to now,
    /// which is correct for a local commit; a network fetch passes the
    /// wall-clock time its request began so
    /// `TaskWidgetSnapshotStore.replaceList`'s stale-write protection can
    /// reject an older in-flight response that completes later. No-ops in
    /// demo mode, or when `listId` is not (yet) known in `taskLists` (its
    /// title is unavailable — this can only happen for a
    /// `moveTask(_:toList:)` destination cache seed before the account's
    /// lists have ever loaded, which is not a state a signed-in session can
    /// reach).
    private func publishListToWidget(_ listId: String, tasks: [TaskItem], requestStartedAt: Date = Date()) {
        guard !isDemoMode, !settingsSync.isSettingsList(listId), let title = taskLists.first(where: { $0.id == listId })?.title else { return }
        widgetSnapshotPublisher.publishList(id: listId, title: title, tasks: tasks, requestStartedAt: requestStartedAt)
    }

    /// Publishes a primary-pane selection change as the widget's default
    /// list. Secondary-pane selection changes never call this — only the
    /// primary pane's list stands in for "the" list the widget's default
    /// configuration falls back to.
    private func publishDefaultListIDToWidget(_ listId: String?) {
        guard !isDemoMode else { return }
        widgetSnapshotPublisher.setDefaultListID(widgetDefaultListID(listId))
    }

    /// The last ordinary list handed to the widget as its default.
    @ObservationIgnored private var lastWidgetDefaultListID: String?

    /// `listID`; for a settings list, which no widget shows, the one before.
    private func widgetDefaultListID(_ listID: String?) -> String? {
        guard let listID, settingsSync.isSettingsList(listID) else {
            lastWidgetDefaultListID = listID
            return listID
        }
        let lists = ordinaryLists
        return (lists.first { $0.id == lastWidgetDefaultListID } ?? lists.first)?.id
    }
}

// MARK: - Settings sync

/// Applies through the same setters Settings and the popover use, so the UI
/// and side effects (counter refresh, view reloads) follow.
extension AppState: SettingsSyncHost {
    var currentAppSettings: AppSettings {
        var settings = AppSettings(
            menuBarCounter: menuBarCounterMode,
            reduceTransparency: reduceTransparency,
            windowKeepsOnTop: windowKeepsOnTop,
            globalShortcut: globalShortcut.map(GlobalShortcutSetting.shortcut) ?? GlobalShortcutSetting.none,
            notesPreviewEnabled: notesPreviewEnabled,
            markdownNotesEnabled: markdownNotesEnabled,
            windowTextScale: windowTextScale
        )
        if !isDemoMode {
            settings.accounts = accountAppearances.isEmpty ? nil : accountAppearances
            let views = savedViews + changedFixedViews
            settings.views = views.isEmpty ? nil : views
        }
        #if DIRECT_DOWNLOAD_BUILD
        settings.automaticUpdateChecks = SoftwareUpdateService.shared.automaticallyChecksForUpdates
        #endif
        return settings
    }

    /// Where each setting is kept, by its key in `SettingsText.fields`.
    private static let settingKeys = [
        "notesPreviewEnabled": Constants.UserDefaults.notesPreviewEnabledKey,
        "markdownNotesEnabled": Constants.UserDefaults.markdownNotesEnabledKey,
        "menuBarCounter": Constants.UserDefaults.menuBarCounterModeKey,
        "reduceTransparency": Constants.UserDefaults.reduceTransparencyKey,
        "windowKeepsOnTop": Constants.UserDefaults.windowKeepsOnTopKey,
        "windowTextScale": Constants.UserDefaults.windowTextScaleKey,
        "globalShortcut": Constants.UserDefaults.globalShortcutKey
    ]

    var untouchedSettings: Set<String> {
        var untouched = Set(Self.settingKeys.filter { userDefaults.object(forKey: $0.value) == nil }.keys)
        #if DIRECT_DOWNLOAD_BUILD
        // Sparkle's own key.
        if UserDefaults.standard.object(forKey: "SUEnableAutomaticChecks") == nil { untouched.insert("automaticUpdateChecks") }
        #endif
        return untouched
    }

    /// Once, after an older version, which stored settings as the sync brought
    /// them, chosen or not: those that are as TaskMenu comes with them count
    /// as never set, so that an update can change them.
    private func forgetStoredDefaults() {
        guard !userDefaults.bool(forKey: Constants.UserDefaults.settingsFollowDefaultsKey) else { return }
        userDefaults.set(true, forKey: Constants.UserDefaults.settingsFollowDefaultsKey)
        let defaults = SettingsText.syncValues(of: SettingsDefaults.settings, includingMacs: true)
        let same = SettingsText.syncValues(of: currentAppSettings, includingMacs: true)
            .filter { $0.key.hasPrefix("setting/") && defaults[$0.key] == $0.value }
        for key in settingsSync.forgettingDefaults(same) {
            guard let stored = Self.settingKeys[String(key.dropFirst("setting/".count))] else { continue }
            userDefaults.removeObject(forKey: stored)
        }
    }

    /// Writes every non-nil field; nil fields are left alone. Accounts and
    /// views are added or changed, never removed.
    func applyAppSettings(_ settings: AppSettings) {
        if let value = settings.menuBarCounter { menuBarCounterMode = value }
        if let value = settings.reduceTransparency { reduceTransparency = value }
        if let value = settings.windowKeepsOnTop { windowKeepsOnTop = value }
        if let value = settings.notesPreviewEnabled { notesPreviewEnabled = value }
        if let value = settings.markdownNotesEnabled { markdownNotesEnabled = value }
        if let value = settings.windowTextScale { windowTextScale = value }
        if let value = settings.accounts {
            accountAppearances.merge(value) { $1 }
            AccountAppearanceStore.save(accountAppearances, to: userDefaults)
        }
        for view in settings.views ?? [] { saveView(view) }
        switch settings.globalShortcut {
        case .none?: setGlobalShortcut(nil)
        case let .shortcut(shortcut)?: setGlobalShortcut(shortcut)
        case nil: break
        }
        #if DIRECT_DOWNLOAD_BUILD
        if let value = settings.automaticUpdateChecks {
            SoftwareUpdateService.shared.automaticallyChecksForUpdates = value
        }
        #endif
    }

    var settingsNames: SettingsNames {
        SettingsNames(
            listTitles: Dictionary(taskLists.map { ($0.id, $0.title) }) { $1 },
            listAccounts: Dictionary(taskLists.compactMap { list in list.accountID.map { (list.id, $0) } }) { $1 }
        )
    }

    var canReachGoogleForSettings: Bool {
        isSignedIn && !isDemoMode && !isDisconnecting && isNetworkPathSatisfied
    }

    func settingsSyncAPI(forAccountID accountID: String) -> (any TasksAPIProtocol)? {
        guard !isDemoMode else { return nil }
        return accountSessions.first { $0.accountID == accountID && !$0.needsSignIn }?.api
    }

    /// Shows or hides the settings lists beside the lists already here, whose
    /// own fetch brings them otherwise. Panes on one that goes move to
    /// another list; what is still being typed or sent there is not lost:
    /// `session(forListID:)` knows a hidden one's account, and its tasks stay
    /// in the cache for a screen still open on one.
    func settingsListsChanged() {
        guard isSignedIn, !isDemoMode, !taskLists.isEmpty else { return }
        var shown: [TaskList] = []
        for session in accountSessions where settingsSync.showsList && !session.needsSignIn {
            guard let accountID = session.accountID, taskLists.contains(where: { $0.accountID == accountID }) else { continue }
            shown += (settingsSync.foundLists[accountID] ?? []).map { list in
                var list = list
                list.accountID = accountID
                return list
            }
        }
        let gone = taskLists.filter { list in
            (settingsSync.isSettingsList(list.id) || SettingsSync.isReserved(title: list.title))
                && !isDefaultTaskList(list.id) && !shown.contains { $0.id == list.id }
        }.map(\.id)
        var isNew = false
        for list in shown {
            if let index = taskLists.firstIndex(where: { $0.id == list.id }) {
                if taskLists[index].title != list.title { taskLists[index].title = list.title }
            } else {
                taskLists.append(list)
                isNew = true
            }
        }
        if isNew { sortTaskListsByAccount() }
        guard isNew || !gone.isEmpty else { return }
        let hasToLoad = visiblePanes.contains { pane in pane.selectedListId.map(gone.contains) ?? false }
        let stillOnGoogle = taskCacheByListID.filter { listID, _ in
            gone.contains(listID) && settingsSync.isSettingsList(listID) && !partiallyCachedListIDs.contains(listID)
        }
        dropLists(gone)
        taskCacheByListID.merge(stillOnGoogle) { $1 }
        scheduleTaskCacheSave()
        if hasToLoad { Task { [weak self] in await self?.refreshTasks() } }
    }

    /// Whether `listID` is a settings list that was open here and no longer
    /// shows: what was typed there can still be saved.
    func isHiddenSettingsList(_ listID: String) -> Bool {
        settingsSync.isSettingsList(listID) && !taskLists.contains { $0.id == listID }
    }

    func settingsListSaved(_ listID: String) {
        guard settingsSync.showsList, visiblePanes.contains(where: { $0.selectedListId == listID }) else { return }
        Task { [weak self] in await self?.refreshShownQuietly() }
    }

    var accountOrder: [String] { isDemoMode ? [] : accountSessions.compactMap(\.accountID) }

    /// Accounts `accountIDs` doesn't name go last, in the order they have.
    func applyAccountOrder(_ accountIDs: [String]) {
        guard !isDemoMode else { return }
        let rank = { (session: GoogleAccountSession) in
            session.accountID.flatMap { accountIDs.firstIndex(of: $0) } ?? accountIDs.count
        }
        let sessions = accountSessions.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
        guard !zip(sessions, accountSessions).allSatisfy({ $0 === $1 }) else { return }
        reorderAccounts(sessions)
    }

    var settingsSyncAccountIDs: [String] {
        let usable = accounts.filter { $0.id != AccountSummary.pendingID && !$0.needsSignIn }
        return (usable.filter(\.isDefault) + usable.filter { !$0.isDefault }).map(\.id)
    }

    /// The accounts that can hold the settings list. The one that already
    /// has it comes first, else the default account.
    var settingsSyncAccounts: [AccountSummary] {
        let usable = accounts.filter { $0.id != AccountSummary.pendingID && !$0.needsSignIn }
        let preferred = usable.first { settingsSync.foundLists[$0.id]?.isEmpty == false } ?? usable.first { $0.isDefault }
        return (preferred.map { [$0] } ?? []) + usable.filter { $0.id != preferred?.id }
    }
}
