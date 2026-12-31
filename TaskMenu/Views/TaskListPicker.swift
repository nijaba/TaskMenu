import Foundation

/// One row of the list picker menu.
enum TaskListPickerEntry: Equatable {
    /// An account's email above its lists (two or more accounts only).
    /// With a short name set, `toolTip` is the email; `colorHex` is the
    /// account's color.
    case header(String, toolTip: String? = nil, colorHex: String? = nil, iconName: String? = nil)
    case list(id: String, title: String)
    case separator
    /// "New List…"; with two or more accounts, one per account.
    case newList(accountID: String?, title: String)
    /// A saved combined view.
    case view(id: UUID, title: String)
    /// "New View…".
    case newView(title: String)
}

enum TaskListPicker {
    /// The picker's rows: today's flat list and one "New List…" with a
    /// single account; grouped under each account's email with two or more.
    /// With `savedViews` (nil leaves them out) a "Saved Views" group with
    /// "New View…" comes first.
    static func entries(
        taskLists: [TaskList],
        accounts: [AccountSummary],
        savedViews: [SavedView]? = nil
    ) -> [TaskListPickerEntry] {
        // Saved views come first, as their own group.
        guard let savedViews else { return listEntries(taskLists: taskLists, accounts: accounts) }
        var entries: [TaskListPickerEntry] = [.header(SavedViewPresentation.pickerHeader)]
        entries += savedViews.map { .view(id: $0.id, title: $0.name) }
        entries += [.newView(title: SavedViewPresentation.newViewTitle), .separator]
        return entries + listEntries(taskLists: taskLists, accounts: accounts)
    }

    private static func listEntries(taskLists: [TaskList], accounts: [AccountSummary]) -> [TaskListPickerEntry] {
        guard accounts.count > 1 else {
            var entries = taskLists.map { TaskListPickerEntry.list(id: $0.id, title: $0.title) }
            if !entries.isEmpty { entries.append(.separator) }
            entries.append(.newList(accountID: nil, title: "New List…"))
            return entries
        }

        var entries: [TaskListPickerEntry] = []
        for account in accounts {
            let lists = taskLists.filter { ($0.accountID ?? AccountSummary.pendingID) == account.id }
            guard !lists.isEmpty else { continue }
            // A short name replaces the email, which moves to the tooltip.
            entries.append(.header(
                displayName(of: account),
                toolTip: account.shortName == nil ? nil : account.email,
                colorHex: account.colorHex,
                iconName: AccountIcon.resolved(account.iconName)
            ))
            entries += lists.map { .list(id: $0.id, title: $0.title) }
        }
        if !entries.isEmpty { entries.append(.separator) }
        for account in accounts where !account.needsSignIn {
            entries.append(.newList(accountID: account.id, title: "New List in \(displayName(of: account))…"))
        }
        return entries
    }

    static func displayName(of account: AccountSummary) -> String {
        account.displayName
    }
}
