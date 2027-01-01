import Foundation

/// What the task side shows.
enum Selection: Hashable {
    case list(String)
    case view(UUID)

    /// How the last one on screen is kept until the next launch.
    var stored: String {
        switch self {
        case .list(let id): "list:" + id
        case .view(let id): "view:" + id.uuidString
        }
    }
}

/// A task found by the search on the home screen.
struct FoundTask: Identifiable {
    var task: TaskItem
    var list: TaskList
    /// Its list's title, with the account if another list has the same one.
    var listTag: String
    /// The account `listTag` names.
    var tagAccount: AccountSummary?
    var id: String { list.id + "/" + task.id }
}

extension AppState {
    /// The tasks of every list whose title or notes have `text`, open ones
    /// first.
    func findTasks(_ text: String) -> [FoundTask] {
        let query = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return [] }
        let found = ordinaryLists.flatMap { list in
            let tag = SavedViewPresentation.rowTag(
                for: list, among: ordinaryLists, accountName: list.accountID.flatMap(accountDisplayName(forAccountID:))
            )
            return tasks(in: list.id).filter { taskMatchesQuery($0, query: query) }
                .map { FoundTask(task: $0, list: list, listTag: tag, tagAccount: accountNamed(with: list)) }
        }
        return found.filter { !$0.task.isCompleted } + found.filter(\.task.isCompleted)
    }

    /// Nil until the lists are loaded, or when there are none.
    var selection: Selection? { selection(in: primaryPane) }

    func selection(in pane: TaskListPane) -> Selection? {
        if let list = selectedList(in: pane) { return .list(list.id) }
        guard !taskLists.isEmpty else { return nil }
        return savedView(in: pane).map { .view($0.id) }
    }

    /// Whether the last launch ended on what `AppState` came back with. Not
    /// when the lists screen was showing, or when that list is gone and
    /// another one took its place.
    func reopens(_ stored: String?) -> Bool { stored != nil && stored == selection?.stored }

    /// The saved view on screen; nil on a list.
    var shownView: SavedView? { savedView(in: primaryPane) }

    /// Coming back to what is already shown: a search typed there is over.
    func resetSearch() { searchText = shownView?.searchText ?? "" }

    func show(_ selection: Selection, in pane: TaskListPane? = nil) async {
        let pane = pane ?? primaryPane
        pane.searchText = ""
        switch selection {
        case .list(let id): await selectList(id, in: pane)
        case .view(let id): await selectView(id, in: pane)
        }
    }

    /// With the tasks as last loaded.
    func showSaved(_ selection: Selection) {
        searchText = ""
        switch selection {
        case .list(let id): selectListWithoutRefresh(id)
        case .view(let id): selectViewWithoutRefresh(id)
        }
    }

    /// The open task and its list, by the ID it was opened with.
    func openTask(_ id: String, in pane: TaskListPane? = nil) -> (task: TaskItem, listID: String)? {
        let id = syncedTaskIDs[id] ?? id
        guard let listID = listID(ofTaskID: id, in: pane ?? primaryPane), let task = currentTask(id, inList: listID)
        else { return nil }
        return (task, listID)
    }

    /// The lists a new task can go to here: a view's own, else all, of the
    /// settings lists only the one on screen.
    func listsForNewTask(in pane: TaskListPane) -> [TaskList] {
        viewResolution(in: pane)?.lists
            ?? taskLists.filter { !settingsSync.isSettingsList($0.id) || $0.id == pane.selectedListId }
    }

    /// "My Tasks · Work" where lists of several accounts mix.
    func title(of list: TaskList, namesAccount: Bool) -> String {
        guard namesAccount, let account = list.accountID.flatMap(accountDisplayName(forAccountID:)) else {
            return list.title
        }
        return "\(list.title) · \(account)"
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
        guard fixedView(in: pane) != nil, let listID = pane.viewListIDByTaskID[task.id] else { return nil }
        return taskLists.first { $0.id == listID }.flatMap(accountNamed(with:))
    }

    /// Whose icon goes beside the title: nil with one account, in a view
    /// across accounts and in a fixed view.
    func titleAccount(in pane: TaskListPane) -> AccountSummary? {
        fixedView(in: pane) == nil ? paneAccount(pane) : nil
    }

    /// Under a saved view's name: "4 lists in 2 accounts", or "2 lists in
    /// Work". A fixed view always has them all.
    func viewSummary(in pane: TaskListPane) -> String? {
        guard fixedView(in: pane) == nil, let lists = viewResolution(in: pane)?.lists else { return nil }
        let count = lists.count == 1 ? "1 list" : "\(lists.count) lists"
        let accountCount = Set(lists.map(\.accountID)).count
        if accountCount > 1 { return "\(count) in \(accountCount) accounts" }
        return paneAccount(pane).map { "\(count) in \($0.displayName)" } ?? count
    }
}
