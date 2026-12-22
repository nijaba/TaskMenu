import Foundation

/// One account's lists on the lists screen.
struct ListSection: Identifiable, Equatable {
    let id: String
    /// The account's email or short name; nil in demo mode.
    var title: String?
    var colorHex: String?
    var iconName: String?
    var needsSignIn = false
    var lists: [TaskList]
}

enum ListSections {
    /// Lists grouped under their account, in the accounts' order. An account
    /// that has to sign in again stays, with no lists, so it can offer that.
    static func make(taskLists: [TaskList], accounts: [GoogleAccount]) -> [ListSection] {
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
                colorHex: account.colorHex,
                iconName: AccountIcon.resolved(account.iconName),
                needsSignIn: account.needsSignIn,
                lists: taskLists.filter { ($0.accountID ?? GoogleAccount.pendingID) == account.id }
            )
        }
    }

    /// Open tasks in a list, subtasks included; nil until it has been fetched.
    @MainActor
    static func openTaskCount(ofListID listID: String, in state: AppState) -> Int? {
        state.cachedTasks(forListID: listID).map { pendingTaskCount(in: $0, mode: .openTasks) }
    }
}
