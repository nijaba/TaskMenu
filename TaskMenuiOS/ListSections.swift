import Foundation

/// One account's lists on the lists screen.
struct ListSection: Identifiable, Equatable {
    let id: String
    /// The account's email or short name; nil in demo mode.
    var title: String?
    /// Set with two or more accounts, where the title has its icon.
    var account: AccountSummary?
    var colorHex: String?
    var iconName: String?
    var needsSignIn = false
    var lists: [TaskList]
}

enum ListSections {
    /// Lists grouped under their account, in the accounts' order. An account
    /// that has to sign in again stays, with no lists, so it can offer that.
    static func make(taskLists: [TaskList], accounts: [AccountSummary]) -> [ListSection] {
        guard accounts.count > 1 else {
            // A lone account's lists may have been fetched before Google said
            // which account it is, so they are not matched by ID.
            let account = accounts.first
            return [ListSection(
                id: account?.id ?? "lists",
                title: account?.displayName,
                needsSignIn: account?.needsSignIn ?? false,
                lists: taskLists
            )]
        }
        return accounts.map { account in
            ListSection(
                id: account.id,
                title: account.displayName,
                account: account,
                colorHex: account.colorHex,
                iconName: AccountIcon.resolved(account.iconName),
                needsSignIn: account.needsSignIn,
                lists: taskLists.filter { ($0.accountID ?? AccountSummary.pendingID) == account.id }
            )
        }
    }
}
