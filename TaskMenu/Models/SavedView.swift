import Foundation

/// How a saved view orders its root tasks.
enum SavedViewSort: String, Codable, Sendable, CaseIterable {
    case dueDate
    case title
    case list
    case byList
    case lastModified

    var displayName: String {
        switch self {
        case .lastModified: "Last modified"
        case .dueDate: "Scheduled"
        case .title: "Title"
        case .list: "List"
        case .byList: "By list"
        }
    }
}

/// The lists one account brings into a saved view.
struct SavedViewAccountMember: Codable, Sendable, Equatable {
    /// The Google account ID; nil for lists without an account (demo mode,
    /// or a sign-in from before accounts).
    var accountID: String?
    /// Every list of the account, including lists created later.
    var includesAllLists: Bool
    /// The chosen lists when `includesAllLists` is false.
    var listIDs: [String]
}

/// A saved combined view: settings only, never task data.
struct SavedView: Codable, Sendable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var members: [SavedViewAccountMember]
    var searchText: String
    var showsCompleted: Bool
    var sort: SavedViewSort
    /// Where tasks added in the view go.
    var defaultListID: String?
    /// Reverse order, as in a list's sort menu.
    var isSortReversed = false
    /// Which tasks of its lists it shows.
    var show = SavedViewFilter.all
    /// Every list of every account, also of ones added later; `members` then
    /// says nothing.
    var includesEveryAccount = false
}

extension SavedView {
    private enum CodingKeys: String, CodingKey {
        case id, name, members, searchText, showsCompleted, sort, defaultListID, isSortReversed, show, includesEveryAccount
    }

    /// Views saved before Reverse order load unreversed.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        members = try container.decode([SavedViewAccountMember].self, forKey: .members)
        searchText = try container.decode(String.self, forKey: .searchText)
        showsCompleted = try container.decode(Bool.self, forKey: .showsCompleted)
        sort = try container.decode(SavedViewSort.self, forKey: .sort)
        defaultListID = try container.decodeIfPresent(String.self, forKey: .defaultListID)
        isSortReversed = try container.decodeIfPresent(Bool.self, forKey: .isSortReversed) ?? false
        show = try container.decodeIfPresent(SavedViewFilter.self, forKey: .show) ?? .all
        includesEveryAccount = try container.decodeIfPresent(Bool.self, forKey: .includesEveryAccount) ?? false
    }

    /// The last two only where they say something, so that a view without
    /// them is stored, compared and synced exactly as before they existed.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(members, forKey: .members)
        try container.encode(searchText, forKey: .searchText)
        try container.encode(showsCompleted, forKey: .showsCompleted)
        try container.encode(sort, forKey: .sort)
        try container.encodeIfPresent(defaultListID, forKey: .defaultListID)
        try container.encode(isSortReversed, forKey: .isSortReversed)
        if show != .all { try container.encode(show, forKey: .show) }
        if includesEveryAccount { try container.encode(true, forKey: .includesEveryAccount) }
    }
}

extension SavedView {
    /// Swaps the temporary IDs of lists created offline for Google's.
    mutating func replaceListIDs(_ newIDs: [String: String]) {
        for index in members.indices {
            members[index].listIDs = members[index].listIDs.map { newIDs[$0] ?? $0 }
        }
        defaultListID = defaultListID.map { newIDs[$0] ?? $0 }
    }
}

/// What a saved view shows right now.
struct SavedViewResolution: Equatable {
    var lists: [TaskList]
    var missingListCount: Int
    var missingAccountCount: Int
    var spansAccounts: Bool

    var note: String? {
        SavedViewPresentation.note(missingListCount: missingListCount, missingAccountCount: missingAccountCount)
    }
}

extension SavedView {
    /// The lists the view shows, in `taskLists` (picker) order. A member
    /// naming an account that is not signed in here counts as a removed
    /// account; a chosen list that is gone counts as a missing list. Lists
    /// without an account belong to a member whose `accountID` is nil.
    func resolve(taskLists: [TaskList], knownAccountIDs: Set<String>) -> SavedViewResolution {
        if includesEveryAccount {
            return SavedViewResolution(
                lists: taskLists, missingListCount: 0, missingAccountCount: 0,
                spansAccounts: Set(taskLists.map(\.accountID)).count > 1
            )
        }
        var shownIDs: Set<String> = []
        var missingLists = 0
        var missingAccounts = 0
        for member in members {
            let accountLists = taskLists.filter { $0.accountID == member.accountID }
            if let accountID = member.accountID, !knownAccountIDs.contains(accountID), accountLists.isEmpty {
                missingAccounts += 1
                continue
            }
            if member.includesAllLists {
                shownIDs.formUnion(accountLists.map(\.id))
            } else {
                let available = Set(accountLists.map(\.id))
                for listID in member.listIDs {
                    if available.contains(listID) {
                        shownIDs.insert(listID)
                    } else {
                        missingLists += 1
                    }
                }
            }
        }
        let lists = taskLists.filter { shownIDs.contains($0.id) }
        return SavedViewResolution(
            lists: lists,
            missingListCount: missingLists,
            missingAccountCount: missingAccounts,
            spansAccounts: Set(lists.map(\.accountID)).count > 1
        )
    }

    /// The chosen default list while it is shown, else the first list.
    func defaultList(in resolution: SavedViewResolution) -> TaskList? {
        resolution.lists.first { $0.id == defaultListID } ?? resolution.lists.first
    }
}

/// Root-task ordering in a saved view.
enum SavedViewSorting {
    static func sorted(
        _ tasks: [TaskItem],
        by sort: SavedViewSort,
        reversed: Bool = false,
        listIDByTaskID: [String: String],
        lists: [TaskList],
        calendar: Calendar = .current
    ) -> [TaskItem] {
        let listIndex = Dictionary(lists.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        let listTitle = Dictionary(lists.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        // Google's order first, so every comparison can fall back on it.
        let keyed = tasksSortedByGooglePosition(tasks).enumerated().map { offset, task in
            let listID = listIDByTaskID[task.id] ?? ""
            return (
                offset: offset,
                task: task,
                list: listIndex[listID] ?? Int.max,
                listTitle: listTitle[listID] ?? "",
                due: task.dueDate(in: calendar),
                updated: task.updated.flatMap(DateFormatting.parseRFC3339)
            )
        }
        typealias Entry = (offset: Int, task: TaskItem, list: Int, listTitle: String, due: Date?, updated: Date?)
        /// Dated first in the given direction; undated last either way.
        func byDate(_ left: Date?, _ right: Date?, newestFirst: Bool) -> Bool? {
            switch (left, right) {
            case let (leftDate?, rightDate?) where leftDate != rightDate:
                return newestFirst ? leftDate > rightDate : leftDate < rightDate
            case (_?, nil): return true
            case (nil, _?): return false
            default: return nil
            }
        }
        func byDue(_ left: Entry, _ right: Entry) -> Bool? {
            byDate(left.due, right.due, newestFirst: false)
        }
        func byText(_ left: String, _ right: String) -> Bool? {
            let order = left.localizedStandardCompare(right)
            guard order != .orderedSame else { return nil }
            return (order == .orderedAscending) != reversed
        }
        func byList(_ left: Entry, _ right: Entry) -> Bool? {
            left.list == right.list ? nil : left.list < right.list
        }
        return keyed.sorted { left, right in
            let decided: Bool?
            switch sort {
            case .dueDate:
                decided = byDate(left.due, right.due, newestFirst: reversed) ?? byList(left, right)
            case .lastModified:
                decided = byDate(left.updated, right.updated, newestFirst: !reversed) ?? byList(left, right)
            case .title:
                decided = byText(left.task.title, right.task.title) ?? byList(left, right)
            case .list:
                decided = byText(left.listTitle, right.listTitle) ?? byList(left, right) ?? byDue(left, right)
            case .byList:
                // Reversed: the whole view bottom to top, as My order does.
                let order = byList(left, right) ?? (left.offset < right.offset)
                return order != reversed
            }
            return decided ?? (left.offset < right.offset)
        }
        .map(\.task)
    }
}

/// Where a drag in a view sorted "By list" may land: only inside the dragged
/// task's own list group.
enum SavedViewDropTarget: Equatable {
    case refuse
    /// Move directly after this task of the same list (first when nil).
    case after(String?)
}

enum SavedViewDrop {
    struct Neighbor: Equatable {
        let taskID: String
        let listID: String
    }

    static func target(
        draggedListID: String,
        parentListID: String?,
        previous: Neighbor?,
        next: Neighbor?
    ) -> SavedViewDropTarget {
        if let parentListID, parentListID != draggedListID { return .refuse }
        if let previous {
            if previous.listID == draggedListID { return .after(previous.taskID) }
            // The gap between the last task of the group above and the
            // first of the dragged task's own group: first in its list.
            return next?.listID == draggedListID ? .after(nil) : .refuse
        }
        if parentListID != nil { return .after(nil) }
        return next == nil || next?.listID == draggedListID ? .after(nil) : .refuse
    }
}

enum SavedViewPresentation {
    static let pickerHeader = "Saved Views"
    static let newViewTitle = "New View…"
    static let editMenuTitle = "Edit View…"
    static let deleteMenuTitle = "Delete View…"
    static let deleteDetail = "Only the view is deleted. Its lists and tasks stay as they are."

    static func deleteTitle(_ view: SavedView) -> String {
        "Delete the view “\(view.name)”?"
    }

    /// "Projects · Work" with a short name, else "Projects · W" from the
    /// email; the bare list title when the view keeps to one account.
    static func rowTag(listTitle: String, accountName: String?, accountEmail: String?, spansAccounts: Bool) -> String {
        guard spansAccounts, let accountName else {
            return rowTag(listTitle: listTitle, accountEmail: accountEmail, spansAccounts: spansAccounts)
        }
        return "\(listTitle) · \(accountName)"
    }

    static func rowTag(listTitle: String, accountEmail: String?, spansAccounts: Bool) -> String {
        guard spansAccounts, let initial = accountEmail?.first else { return listTitle }
        return "\(listTitle) · \(String(initial).uppercased())"
    }

    /// In a view of every account: the list, and its account only when
    /// another account has a list of the same name.
    static func rowTag(for list: TaskList, among lists: [TaskList], accountName: String?) -> String {
        let isShared = lists.contains { $0.title == list.title && $0.accountID != list.accountID }
        guard isShared, let accountName else { return list.title }
        return "\(list.title) · \(accountName)"
    }

    static func note(missingListCount: Int, missingAccountCount: Int) -> String? {
        var parts: [String] = []
        if missingListCount == 1 {
            parts.append("1 list in this view no longer exists.")
        } else if missingListCount > 1 {
            parts.append("\(missingListCount) lists in this view no longer exist.")
        }
        if missingAccountCount == 1 {
            parts.append("1 account in this view is not signed in here.")
        } else if missingAccountCount > 1 {
            parts.append("\(missingAccountCount) accounts in this view are not signed in here.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

/// The editor's working copy of a view.
struct SavedViewDraft: Equatable {
    enum Check: Equatable {
        case on
        case off
        case mixed
    }

    var name: String
    var searchText: String
    var showsCompleted: Bool
    var sort: SavedViewSort
    var isSortReversed: Bool
    var defaultListID: String?
    /// Accounts of the view with no lists right now (they have to sign in
    /// again, or only other devices have them); kept as they are.
    private let unloadedMembers: [SavedViewAccountMember]
    /// Lists of the accounts here that this device doesn't know, which
    /// another device may have just made; kept with their account.
    private var unknownListIDs: [String?: [String]] = [:]
    /// Accounts of which only unknown lists were in the view.
    private var accountsWithOnlyUnknownLists: Set<String?> = []
    /// What only the settings list can change.
    private let show: SavedViewFilter
    /// The view has every account, also ones added later.
    private let includesEveryAccount: Bool
    let taskLists: [TaskList]
    private(set) var wholeAccountIDs: Set<String?> = []
    private(set) var chosenListIDs: Set<String> = []

    /// `isShared`: other devices use the view too, so what this one can't
    /// show isn't gone and stays in it.
    init(view: SavedView?, taskLists: [TaskList], knownAccountIDs: Set<String> = [], isShared: Bool = false) {
        name = view?.name ?? ""
        searchText = view?.searchText ?? ""
        showsCompleted = view?.showsCompleted ?? true
        sort = view?.sort ?? .byList
        isSortReversed = view?.isSortReversed ?? false
        defaultListID = view?.defaultListID
        unloadedMembers = (view?.members ?? []).filter { member in
            guard let accountID = member.accountID, isShared || knownAccountIDs.contains(accountID) else { return false }
            return !taskLists.contains { $0.accountID == accountID }
        }
        self.taskLists = taskLists
        show = view?.show ?? .all
        includesEveryAccount = view?.includesEveryAccount ?? false
        if let view, !view.includesEveryAccount {
            let known = Set(taskLists.map(\.id))
            for member in view.members where !unloadedMembers.contains(member) {
                if member.includesAllLists {
                    wholeAccountIDs.insert(member.accountID)
                } else {
                    let shown = member.listIDs.filter(known.contains)
                    chosenListIDs.formUnion(shown)
                    let unknown = isShared ? member.listIDs.filter { !known.contains($0) } : []
                    if !unknown.isEmpty {
                        unknownListIDs[member.accountID] = unknown
                        if shown.isEmpty { accountsWithOnlyUnknownLists.insert(member.accountID) }
                    }
                }
            }
        } else {
            // A new view starts with everything ticked.
            wholeAccountIDs = Set(taskLists.map(\.accountID))
        }
    }

    /// Accounts in the order their lists come.
    var accountIDs: [String?] {
        var seen: [String?] = []
        for list in taskLists where !seen.contains(list.accountID) {
            seen.append(list.accountID)
        }
        return seen
    }

    func lists(of accountID: String?) -> [TaskList] {
        taskLists.filter { $0.accountID == accountID }
    }

    func includes(_ listID: String) -> Bool {
        guard let list = taskLists.first(where: { $0.id == listID }) else { return false }
        return wholeAccountIDs.contains(list.accountID) || chosenListIDs.contains(listID)
    }

    func check(of accountID: String?) -> Check {
        if wholeAccountIDs.contains(accountID) { return .on }
        let lists = lists(of: accountID)
        let chosen = lists.filter { chosenListIDs.contains($0.id) }.count
        if chosen == 0 { return .off }
        return chosen == lists.count ? .on : .mixed
    }

    mutating func setAccount(_ accountID: String?, included: Bool) {
        let listIDs = Set(lists(of: accountID).map(\.id))
        chosenListIDs.subtract(listIDs)
        if included {
            wholeAccountIDs.insert(accountID)
        } else {
            wholeAccountIDs.remove(accountID)
        }
    }

    /// Unticking a list of a whole account keeps the rest picked one by
    /// one, so new lists stop joining; ticking the last one back makes the
    /// account whole again.
    mutating func setList(_ listID: String, included: Bool) {
        guard let list = taskLists.first(where: { $0.id == listID }) else { return }
        let accountID = list.accountID
        let accountListIDs = Set(lists(of: accountID).map(\.id))
        if wholeAccountIDs.contains(accountID) {
            guard !included else { return }
            wholeAccountIDs.remove(accountID)
            chosenListIDs.formUnion(accountListIDs)
        }
        if included {
            chosenListIDs.insert(listID)
        } else {
            chosenListIDs.remove(listID)
        }
        if accountListIDs.isSubset(of: chosenListIDs) {
            chosenListIDs.subtract(accountListIDs)
            wholeAccountIDs.insert(accountID)
        }
    }

    var chosenLists: [TaskList] {
        taskLists.filter { includes($0.id) }
    }

    /// The chosen default, else the first chosen list.
    var resolvedDefaultListID: String? {
        let chosen = chosenLists
        return chosen.first { $0.id == defaultListID }?.id ?? chosen.first?.id
    }

    var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !(chosenLists.isEmpty && unloadedMembers.isEmpty && accountsWithOnlyUnknownLists.isEmpty)
    }

    private var isDefaultUnknown: Bool {
        defaultListID.map { id in unknownListIDs.values.contains { $0.contains(id) } } ?? false
    }

    /// The view as edited. Accounts and lists that are gone are dropped.
    func makeView(id: UUID) -> SavedView {
        // Until an account or list of it is unticked.
        let keepsEveryAccount = includesEveryAccount && wholeAccountIDs == Set(accountIDs)
        let members = accountIDs.compactMap { accountID -> SavedViewAccountMember? in
            if wholeAccountIDs.contains(accountID) {
                return SavedViewAccountMember(accountID: accountID, includesAllLists: true, listIDs: [])
            }
            var listIDs = lists(of: accountID).map(\.id).filter(chosenListIDs.contains)
            // Unticking all of an account's lists removes the account.
            if !listIDs.isEmpty || accountsWithOnlyUnknownLists.contains(accountID) {
                listIDs += unknownListIDs[accountID] ?? []
            }
            guard !listIDs.isEmpty else { return nil }
            return SavedViewAccountMember(accountID: accountID, includesAllLists: false, listIDs: listIDs)
        }
        return SavedView(
            id: id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            members: keepsEveryAccount ? [] : members + unloadedMembers,
            searchText: searchText,
            showsCompleted: showsCompleted,
            sort: sort,
            // A default list that isn't loaded right now stays the default.
            defaultListID: (unloadedMembers.isEmpty && !isDefaultUnknown) || taskLists.contains { $0.id == defaultListID }
                ? resolvedDefaultListID : defaultListID,
            isSortReversed: isSortReversed,
            show: show,
            includesEveryAccount: keepsEveryAccount
        )
    }
}
