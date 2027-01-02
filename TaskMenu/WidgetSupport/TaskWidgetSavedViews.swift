import Foundation

/// One account's part of a saved view, as the widget reads it.
struct TaskWidgetViewMember: Codable, Sendable, Equatable {
    var accountID: String?
    var includesAllLists: Bool
    var listIDs: [String]
}

/// A saved view's definition for the widget: its name, lists, filter text
/// and sort. Never task data, account emails or short names.
struct TaskWidgetViewSnapshot: Codable, Sendable, Equatable, Identifiable {
    let id: String
    var name: String
    var members: [TaskWidgetViewMember]
    var searchText: String
    /// A `SavedViewSort` raw value.
    var sort: String
    var isSortReversed: Bool
    /// A `SavedViewFilter` raw value; nil for every task.
    var show: String? = nil
    /// Every list of every account; nil when `members` says which.
    var includesEveryAccount: Bool? = nil
}

extension TaskWidgetSnapshot {
    /// A saved view the app shared, or one of the views every account has,
    /// which are shared only when someone changed them.
    func view(withID id: String) -> TaskWidgetViewSnapshot? {
        views?.first { $0.id == id }
            ?? UUID(uuidString: id).flatMap(FixedView.init(id:)).map { TaskWidgetViewSnapshot($0.view) }
    }
}

extension TaskWidgetViewSnapshot {
    init(_ view: SavedView) {
        self.init(
            id: view.id.uuidString,
            name: view.name,
            members: view.members.map {
                TaskWidgetViewMember(accountID: $0.accountID, includesAllLists: $0.includesAllLists, listIDs: $0.listIDs)
            },
            searchText: view.searchText,
            sort: view.sort.rawValue,
            isSortReversed: view.isSortReversed,
            show: view.show == .all ? nil : view.show.rawValue,
            includesEveryAccount: view.includesEveryAccount ? true : nil
        )
    }

    /// The view as the app's `SavedView`, so the widget resolves and sorts
    /// it with the app's own code. An unknown sort reads as By list.
    var savedView: SavedView? {
        guard let id = UUID(uuidString: id) else { return nil }
        return SavedView(
            id: id,
            name: name,
            members: members.map {
                SavedViewAccountMember(accountID: $0.accountID, includesAllLists: $0.includesAllLists, listIDs: $0.listIDs)
            },
            searchText: searchText,
            showsCompleted: false,
            sort: SavedViewSort(rawValue: sort) ?? .byList,
            defaultListID: nil,
            isSortReversed: isSortReversed,
            show: show.flatMap(SavedViewFilter.init(rawValue:)) ?? .all,
            includesEveryAccount: includesEveryAccount ?? false
        )
    }
}

/// What a widget shows: one list or one saved view.
enum TaskWidgetSource: Sendable, Equatable {
    case list(String)
    case view(String)

    private static let listPrefix = "list:"
    private static let viewPrefix = "view:"

    init?(identifier: String) {
        if identifier.hasPrefix(Self.listPrefix) {
            let id = String(identifier.dropFirst(Self.listPrefix.count))
            guard !id.isEmpty else { return nil }
            self = .list(id)
        } else if identifier.hasPrefix(Self.viewPrefix) {
            let id = String(identifier.dropFirst(Self.viewPrefix.count))
            guard !id.isEmpty else { return nil }
            self = .view(id)
        } else {
            return nil
        }
    }

    /// "list:<Google list id>" or "view:<saved view id>".
    var identifier: String {
        switch self {
        case .list(let id): Self.listPrefix + id
        case .view(let id): Self.viewPrefix + id
        }
    }

    /// Identifiers of views start with this, so the widget's settings can
    /// hide the sort options a view keeps for itself.
    static var viewIdentifierPrefix: String { viewPrefix }
}

/// One item of the widget's "Show" menu.
struct TaskWidgetSourceCatalogEntry: Sendable, Equatable, Identifiable {
    enum Section: Sendable, Equatable {
        /// The views of every account, such as Today.
        case fixedViews
        case views
        /// An account's lists; nil for lists without an account.
        case account(String?)
    }

    /// A `TaskWidgetSource.identifier`.
    let id: String
    let title: String
    let section: Section
}

/// The widget's "Show" menu, read from the shared snapshot only: the fixed
/// views asked for and the saved views first, then each account's lists in TaskMenu's account order (a
/// list saved without an account belongs to the default account).
enum TaskWidgetSourceCatalog {
    static func entries(
        in snapshot: TaskWidgetSnapshot, fixedViews: [FixedView] = [], accountOrder: [String], defaultAccountID: String?
    ) -> [TaskWidgetSourceCatalogEntry] {
        let views = (snapshot.views ?? [])
            .filter { UUID(uuidString: $0.id).flatMap(FixedView.init(id:)) == nil }.map(viewEntry)
        let lists = TaskWidgetViewLists.ordered(snapshot.lists, accountOrder: accountOrder, defaultAccountID: defaultAccountID)
            .map { listEntry($0, defaultAccountID: defaultAccountID) }
        return fixedViews.map { fixedEntry($0, in: snapshot) } + views + lists
    }

    /// The entries still there, in the order asked; gone ones are dropped.
    /// Without an entry the system leaves the choice empty and the widget
    /// shows something else, so a picked list whose account may have to sign
    /// in again (`mayNeedSignIn`) stays too.
    static func entries(
        for identifiers: [String], in snapshot: TaskWidgetSnapshot, defaultAccountID: String?,
        mayNeedSignIn: (String) -> Bool = { _ in false }
    ) -> [TaskWidgetSourceCatalogEntry] {
        identifiers.compactMap { identifier in
            switch TaskWidgetSource(identifier: identifier) {
            case .view(let id):
                if let fixed = UUID(uuidString: id).flatMap(FixedView.init(id:)) { return fixedEntry(fixed, in: snapshot) }
                return snapshot.view(withID: id).map(viewEntry)
            case .list(let id):
                if let list = snapshot.lists.first(where: { $0.id == id }) {
                    return listEntry(list, defaultAccountID: defaultAccountID)
                }
                guard mayNeedSignIn(id) else { return nil }
                return TaskWidgetSourceCatalogEntry(
                    id: identifier, title: TaskWidgetAccounts.signedOutListTitle, section: .account(nil)
                )
            case nil:
                return nil
            }
        }
    }

    /// A new widget's choice: an older widget's list when it still exists,
    /// else TaskMenu's selected list, else the first list.
    static func defaultEntry(
        in snapshot: TaskWidgetSnapshot,
        legacyListID: String?,
        accountOrder: [String],
        defaultAccountID: String?
    ) -> TaskWidgetSourceCatalogEntry? {
        let lists = TaskWidgetViewLists.ordered(snapshot.lists, accountOrder: accountOrder, defaultAccountID: defaultAccountID)
        let match = lists.first { $0.id == legacyListID }
            ?? lists.first { $0.id == snapshot.defaultListID }
            ?? lists.first
        return match.map { listEntry($0, defaultAccountID: defaultAccountID) }
    }

    static func fixedEntry(_ view: FixedView, in snapshot: TaskWidgetSnapshot? = nil) -> TaskWidgetSourceCatalogEntry {
        TaskWidgetSourceCatalogEntry(
            id: TaskWidgetSource.view(view.id.uuidString).identifier, 
            title: snapshot?.view(withID: view.id.uuidString)?.name ?? view.name, section: .fixedViews
        )
    }

    private static func viewEntry(_ view: TaskWidgetViewSnapshot) -> TaskWidgetSourceCatalogEntry {
        TaskWidgetSourceCatalogEntry(id: TaskWidgetSource.view(view.id).identifier, title: view.name, section: .views)
    }

    private static func listEntry(_ list: TaskWidgetListSnapshot, defaultAccountID: String?) -> TaskWidgetSourceCatalogEntry {
        TaskWidgetSourceCatalogEntry(
            id: TaskWidgetSource.list(list.id).identifier,
            title: list.title,
            section: .account(list.accountID ?? defaultAccountID)
        )
    }
}

/// The shared lists in TaskMenu's picker order.
enum TaskWidgetViewLists {
    /// Grouped by account in `accountOrder`, each account's lists in stored
    /// order; lists of accounts not in `accountOrder` come last.
    static func ordered(_ lists: [TaskWidgetListSnapshot], accountOrder: [String], defaultAccountID: String?) -> [TaskWidgetListSnapshot] {
        let rank = Dictionary(accountOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return lists.enumerated().sorted { left, right in
            let leftRank = (left.element.accountID ?? defaultAccountID).flatMap { rank[$0] } ?? Int.max
            let rightRank = (right.element.accountID ?? defaultAccountID).flatMap { rank[$0] } ?? Int.max
            return leftRank == rightRank ? left.offset < right.offset : leftRank < rightRank
        }
        .map(\.element)
    }

    /// The shared lists as `TaskList`s carrying their account.
    static func taskLists(_ lists: [TaskWidgetListSnapshot], defaultAccountID: String?) -> [TaskList] {
        lists.map { list in
            var taskList = TaskList(id: list.id, title: list.title, selfLink: nil, updated: nil)
            taskList.accountID = list.accountID ?? defaultAccountID
            return taskList
        }
    }
}

extension TaskWidgetTimelineLoader {
    /// A saved view's content from the shared snapshot, with `liveTasksByListID`
    /// standing in for the lists just fetched from Google: the view's lists
    /// merged, filtered by its text and sorted by its sort, exactly as the
    /// app shows it (open tasks only, as every widget). Live when every list
    /// was fetched, else stale since the oldest saved list.
    static func viewContent(
        viewID: String,
        viewTitle: String?,
        snapshot: TaskWidgetSnapshot,
        liveTasksByListID: [String: [TaskWidgetTaskSnapshot]] = [:],
        accountOrder: [String],
        defaultAccountID: String?,
        accountNames: [String: String] = [:],
        rowBudget: Int,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> TaskWidgetEntryContent {
        func empty(_ status: TaskWidgetTimelineStatus, title: String?) -> TaskWidgetEntryContent {
            var content = TaskWidgetEntryContent(status: status, listID: nil, listTitle: title, sortOrder: .myOrder, projection: nil)
            content.viewID = viewID
            return content
        }
        guard snapshot.authentication == .signedIn else { return empty(.signedOut, title: viewTitle) }
        guard let shared = snapshot.view(withID: viewID), let view = shared.savedView else {
            return empty(.viewDeleted, title: viewTitle)
        }
        let lists = resolvedLists(of: view, in: snapshot, accountOrder: accountOrder, defaultAccountID: defaultAccountID)
        let taskLists = TaskWidgetViewLists.taskLists(lists, defaultAccountID: defaultAccountID)

        var tasks: [TaskWidgetTaskSnapshot] = []
        var listIDByTaskID: [String: String] = [:]
        var savedRefreshes: [Date?] = []
        for list in lists {
            let listTasks: [TaskWidgetTaskSnapshot]
            if let live = liveTasksByListID[list.id] {
                listTasks = live
            } else {
                listTasks = list.tasks
                savedRefreshes.append(list.refreshedAt)
            }
            for task in listTasks where task.status == .needsAction {
                tasks.append(task)
                listIDByTaskID[task.id] = list.id
            }
        }

        let accountByListID = Dictionary(taskLists.map { ($0.id, $0.accountID) }, uniquingKeysWith: { first, _ in first })
        let spansAccounts = Set(taskLists.map(\.accountID)).count > 1
        let looks = spansAccounts ? (snapshot.accountLooks ?? []) : []
        let projected = TaskWidgetProjection.projectView(
            tasks: filtered(tasks, by: view.searchText),
            show: view.show,
            sort: view.sort,
            reversed: view.isSortReversed,
            listIDByTaskID: listIDByTaskID,
            lists: taskLists,
            look: { taskID in
                guard let listID = listIDByTaskID[taskID], let accountID = accountByListID[listID] ?? nil else { return nil }
                return looks.first { $0.accountID == accountID }
            },
            accountNames: accountNames,
            rowBudget: rowBudget,
            now: now,
            calendar: calendar
        )
        let status: TaskWidgetTimelineStatus = savedRefreshes.isEmpty
            ? .live
            : .stale(lastUpdated: savedRefreshes.contains(nil) ? nil : savedRefreshes.compactMap { $0 }.min())
        var content = TaskWidgetEntryContent(
            status: status, listID: nil, listTitle: shared.name, sortOrder: .myOrder, projection: projected.list
        )
        content.viewID = viewID
        content.taskCount = projected.total
        return content
    }

    /// Fetches each of the view's lists with its own account, saving what
    /// arrives for next time. A list that cannot be fetched (offline, gone,
    /// a server error) shows its saved tasks; an account Google turns away
    /// is signed out of the widget and its lists leave the view.
    static func loadLiveView(
        viewID: String,
        viewTitle: String?,
        store: TaskWidgetSnapshotStore,
        keychain: any KeychainServiceProtocol,
        accountOrder: [String],
        defaultAccountID: String?,
        accountNames: [String: String] = [:],
        makeAPI: @Sendable (String?) -> any TasksAPIProtocol,
        rowBudget: Int,
        isOffline: Bool = false,
        now: Date = Date(),
        calendar: Calendar = .current
    ) async -> TaskWidgetEntryContent {
        let snapshot = store.read()
        var live: [String: [TaskWidgetTaskSnapshot]] = [:]
        if snapshot.authentication == .signedIn, !isOffline,
           let view = snapshot.view(withID: viewID)?.savedView {
            let lists = resolvedLists(of: view, in: snapshot, accountOrder: accountOrder, defaultAccountID: defaultAccountID)
            // One clock for the whole load: `now` (the real time outside tests).
            let requestStartedAt = now
            let fetches = lists.map { list in
                (list: list, api: makeAPI(list.accountID ?? defaultAccountID))
            }
            enum Fetch: Sendable {
                case tasks([TaskWidgetTaskSnapshot])
                case rejected
                case failed
            }
            var rejectedAccountIDs: [String?] = []
            await withTaskGroup(of: (TaskWidgetListSnapshot, Fetch).self) { group in
                for fetch in fetches {
                    group.addTask {
                        // As in `loadLive`: read before and after the request.
                        var waiting = store.pendingCompletions.pendingTaskIDs(inList: fetch.list.id)
                        do {
                            let tasks = try await fetch.api.listTasks(listId: fetch.list.id, showCompleted: false, showHidden: false)
                            waiting.formUnion(store.pendingCompletions.pendingTaskIDs(inList: fetch.list.id))
                            return (fetch.list, .tasks(minimize(tasks).filter { !waiting.contains($0.id) }))
                        } catch APIError.unauthorized {
                            return (fetch.list, .rejected)
                        } catch {
                            // Offline, a gone list, a server error: show what was saved.
                            return (fetch.list, .failed)
                        }
                    }
                }
                for await (list, result) in group {
                    switch result {
                    case .tasks(let tasks):
                        live[list.id] = tasks
                        let refreshed = TaskWidgetListSnapshot(
                            id: list.id, title: list.title, refreshedAt: now, refreshStartedAt: requestStartedAt,
                            tasks: tasks, accountID: list.accountID
                        )
                        _ = try? store.replaceList(refreshed, requestStartedAt: requestStartedAt)
                    case .rejected:
                        let accountID = list.accountID ?? defaultAccountID
                        if !rejectedAccountIDs.contains(accountID) { rejectedAccountIDs.append(accountID) }
                    case .failed:
                        break
                    }
                }
            }
            // As a list widget does: an account Google turned away is signed
            // out here and its saved tasks dropped; the view shows the rest.
            for accountID in rejectedAccountIDs {
                _ = TaskWidgetAccounts.handleRejection(accountID: accountID, keychain: keychain, store: store)
            }
        }
        return viewContent(
            viewID: viewID, viewTitle: viewTitle, snapshot: store.read(), liveTasksByListID: live,
            accountOrder: accountOrder, defaultAccountID: defaultAccountID, accountNames: accountNames,
            rowBudget: rowBudget, now: now, calendar: calendar
        )
    }

    /// The shared lists the view shows, in picker order. An account
    /// TaskMenu no longer has, and a list that is gone, are left out.
    private static func resolvedLists(
        of view: SavedView,
        in snapshot: TaskWidgetSnapshot,
        accountOrder: [String],
        defaultAccountID: String?
    ) -> [TaskWidgetListSnapshot] {
        let ordered = TaskWidgetViewLists.ordered(snapshot.lists, accountOrder: accountOrder, defaultAccountID: defaultAccountID)
        let resolution = view.resolve(
            taskLists: TaskWidgetViewLists.taskLists(ordered, defaultAccountID: defaultAccountID),
            knownAccountIDs: Set(accountOrder)
        )
        let shown = Set(resolution.lists.map(\.id))
        return ordered.filter { shown.contains($0.id) }
    }

    /// The view's filter text, as the app's search: matching titles (the
    /// widget has no notes) plus the parents of matching subtasks.
    private static func filtered(_ tasks: [TaskWidgetTaskSnapshot], by searchText: String) -> [TaskWidgetTaskSnapshot] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return tasks }
        let matches = Set(tasks.filter { $0.title.localizedCaseInsensitiveContains(query) }.map(\.id))
        var visible = matches
        for task in tasks where matches.contains(task.id) {
            if let parent = task.parent { visible.insert(parent) }
        }
        return tasks.filter { visible.contains($0.id) }
    }
}
