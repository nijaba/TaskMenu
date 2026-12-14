import Foundation

/// How a saved view orders its root tasks.
enum SavedViewSort: String, Codable, Sendable, CaseIterable {
    case dueDate
    case title
    case list
    case byList

    var displayName: String {
        switch self {
        case .dueDate: "Due date"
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
    func resolve(taskLists: [TaskList], knownAccountIDs: Set<String>) -> SavedViewResolution {
        SavedViewResolution(lists: [], missingListCount: 0, missingAccountCount: 0, spansAccounts: false)
    }

    func defaultList(in resolution: SavedViewResolution) -> TaskList? {
        nil
    }
}

/// Root-task ordering in a saved view.
enum SavedViewSorting {
    static func sorted(
        _ tasks: [TaskItem],
        by sort: SavedViewSort,
        listIDByTaskID: [String: String],
        lists: [TaskList],
        calendar: Calendar = .current
    ) -> [TaskItem] {
        tasks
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
        .refuse
    }
}

enum SavedViewPresentation {
    static let pickerHeader = "Saved Views"
    static let newViewTitle = "New View…"

    static func rowTag(listTitle: String, accountEmail: String?, spansAccounts: Bool) -> String {
        ""
    }

    static func note(missingListCount: Int, missingAccountCount: Int) -> String? {
        nil
    }
}

/// Saved views in the app's preferences.
enum SavedViewStore {
    static func load(from userDefaults: UserDefaults) -> [SavedView] {
        []
    }

    static func save(_ views: [SavedView], to userDefaults: UserDefaults) {}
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
    var defaultListID: String?
    let taskLists: [TaskList]
    private(set) var wholeAccountIDs: Set<String?> = []
    private(set) var chosenListIDs: Set<String> = []

    init(view: SavedView?, taskLists: [TaskList]) {
        name = view?.name ?? ""
        searchText = view?.searchText ?? ""
        showsCompleted = view?.showsCompleted ?? true
        sort = view?.sort ?? .byList
        defaultListID = view?.defaultListID
        self.taskLists = taskLists
    }

    /// Accounts in the order their lists come.
    var accountIDs: [String?] { [] }

    func lists(of accountID: String?) -> [TaskList] { [] }

    func includes(_ listID: String) -> Bool { false }

    func check(of accountID: String?) -> Check { .off }

    mutating func setAccount(_ accountID: String?, included: Bool) {}

    mutating func setList(_ listID: String, included: Bool) {}

    var chosenLists: [TaskList] { [] }

    /// The chosen default, else the first chosen list.
    var resolvedDefaultListID: String? { nil }

    var canSave: Bool { false }

    func makeView(id: UUID) -> SavedView {
        SavedView(id: id, name: name, members: [], searchText: searchText, showsCompleted: showsCompleted, sort: sort, defaultListID: nil)
    }
}
