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
}

extension TaskWidgetViewSnapshot {
    init(_ view: SavedView) {
        self.init(id: "", name: "", members: [], searchText: "", sort: "", isSortReversed: false)
    }
}

/// What a widget shows: one list or one saved view.
enum TaskWidgetSource: Sendable, Equatable {
    case list(String)
    case view(String)

    init?(identifier: String) {
        return nil
    }

    var identifier: String { "" }
}

/// One item of the widget's "Show" menu.
struct TaskWidgetSourceCatalogEntry: Sendable, Equatable, Identifiable {
    enum Section: Sendable, Equatable {
        case views
        /// An account's lists; nil for lists without an account.
        case account(String?)
    }

    /// A `TaskWidgetSource.identifier`.
    let id: String
    let title: String
    let section: Section
}

enum TaskWidgetSourceCatalog {
    static func entries(in snapshot: TaskWidgetSnapshot, accountOrder: [String], defaultAccountID: String?) -> [TaskWidgetSourceCatalogEntry] {
        []
    }

    static func entries(for identifiers: [String], in snapshot: TaskWidgetSnapshot, defaultAccountID: String?) -> [TaskWidgetSourceCatalogEntry] {
        []
    }

    static func defaultEntry(
        in snapshot: TaskWidgetSnapshot,
        legacyListID: String?,
        accountOrder: [String],
        defaultAccountID: String?
    ) -> TaskWidgetSourceCatalogEntry? {
        nil
    }
}

extension TaskWidgetTimelineLoader {
    static func viewContent(
        viewID: String,
        viewTitle: String?,
        snapshot: TaskWidgetSnapshot,
        liveTasksByListID: [String: [TaskWidgetTaskSnapshot]] = [:],
        accountOrder: [String],
        defaultAccountID: String?,
        rowBudget: Int,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> TaskWidgetEntryContent {
        TaskWidgetEntryContent(status: .noCache, listID: nil, listTitle: nil, sortOrder: .myOrder, projection: nil)
    }

    static func loadLiveView(
        viewID: String,
        viewTitle: String?,
        store: TaskWidgetSnapshotStore,
        keychain: any KeychainServiceProtocol,
        accountOrder: [String],
        defaultAccountID: String?,
        makeAPI: @Sendable (String?) -> any TasksAPIProtocol,
        rowBudget: Int,
        now: Date = Date(),
        calendar: Calendar = .current
    ) async -> TaskWidgetEntryContent {
        TaskWidgetEntryContent(status: .noCache, listID: nil, listTitle: nil, sortOrder: .myOrder, projection: nil)
    }
}
