import Foundation

/// One row of the list picker menu.
enum TaskListPickerEntry: Equatable {
    /// An account's email above its lists (two or more accounts only).
    case header(String)
    case list(id: String, title: String)
    case separator
    /// "New List…"; with two or more accounts, one per account.
    case newList(accountID: String?, title: String)
}

enum TaskListPicker {
    /// The picker's rows: today's flat list and one "New List…" with a
    /// single account; grouped under each account's email with two or more.
    static func entries(taskLists: [TaskList], accounts: [GoogleAccount]) -> [TaskListPickerEntry] {
        [] // stub
    }
}
