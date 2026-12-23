import Foundation

/// What the task side shows.
enum Selection: Hashable {
    case list(String)
    case view(UUID)
}

extension AppState {
    /// Nil until the lists are loaded, or when there are none.
    var selection: Selection? {
        if let list = selectedList { return .list(list.id) }
        guard !taskLists.isEmpty else { return nil }
        return shownView.map { .view($0.id) }
    }

    /// The saved view on screen; nil on a list.
    var shownView: SavedView? { savedView(in: primaryPane) }

    /// Coming back to what is already shown: a search typed there is over.
    func resetSearch() { searchText = shownView?.searchText ?? "" }

    func show(_ selection: Selection) async {
        searchText = ""
        switch selection {
        case .list(let id): await selectList(id)
        case .view(let id): await selectView(id)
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
    func openTask(_ id: String) -> (task: TaskItem, listID: String)? {
        let id = syncedTaskIDs[id] ?? id
        guard let listID = listID(ofTaskID: id, in: primaryPane), let task = currentTask(id, inList: listID)
        else { return nil }
        return (task, listID)
    }

    /// Subtasks in Google's order, also those a saved view hides.
    func subtasks(of taskID: String, inList listID: String) -> [TaskItem] {
        tasksSortedByGooglePosition(tasks(in: listID).filter { $0.parent == taskID })
    }

    /// The lists a new task can go to here: a view's own, else all.
    var listsForNewTask: [TaskList] {
        viewResolution(in: primaryPane)?.lists ?? taskLists
    }

    /// "My Tasks · Work" where lists of several accounts mix.
    func title(of list: TaskList, namesAccount: Bool) -> String {
        guard namesAccount, let account = list.accountID.flatMap(accountDisplayName(forAccountID:)) else {
            return list.title
        }
        return "\(list.title) · \(account)"
    }

    /// Under a view's name: "4 lists in 2 accounts", or "2 lists in Work".
    var viewSummary: String? {
        guard let lists = viewResolution(in: primaryPane)?.lists else { return nil }
        let count = lists.count == 1 ? "1 list" : "\(lists.count) lists"
        let accountCount = Set(lists.map(\.accountID)).count
        if accountCount > 1 { return "\(count) in \(accountCount) accounts" }
        return paneAccount(primaryPane).map { "\(count) in \($0.displayName)" } ?? count
    }
}
