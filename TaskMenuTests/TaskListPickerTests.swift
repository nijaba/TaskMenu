import XCTest
@testable import TaskMenu

/// The list picker's rows: today's flat menu with one account, grouped
/// under each account's email with two or more.
final class TaskListPickerTests: XCTestCase {
    private typealias D = AccountTestData

    private func list(_ id: String, _ title: String, _ accountID: String?) -> TaskList {
        var list = D.list(id, title)
        list.accountID = accountID
        return list
    }

    private func account(_ id: String, _ email: String, needsSignIn: Bool = false) -> AccountSummary {
        AccountSummary(id: id, email: email, isDefault: false, needsSignIn: needsSignIn)
    }

    func testOneAccountKeepsTodaysMenu() {
        let entries = TaskListPicker.entries(
            taskLists: [list("a1", "Work", D.accountA), list("a2", "Errands", D.accountA)],
            accounts: [account(D.accountA, D.emailA)]
        )

        XCTAssertEqual(entries, [
            .list(id: "a1", title: "Work"),
            .list(id: "a2", title: "Errands"),
            .separator,
            .newList(accountID: nil, title: "New List…"),
        ])
    }

    func testOneAccountWithoutListsOffersOnlyNewList() {
        XCTAssertEqual(
            TaskListPicker.entries(taskLists: [], accounts: [account(D.accountA, D.emailA)]),
            [.newList(accountID: nil, title: "New List…")]
        )
    }

    func testListsWithoutAnAccountKeepTodaysMenu() {
        // Demo mode and the testing window have no accounts.
        XCTAssertEqual(
            TaskListPicker.entries(taskLists: [list("x", "Inbox", nil)], accounts: []),
            [.list(id: "x", title: "Inbox"), .separator, .newList(accountID: nil, title: "New List…")]
        )
    }

    func testTwoAccountsAreGroupedUnderTheirEmails() {
        let entries = TaskListPicker.entries(
            taskLists: [
                list("a1", "Work", D.accountA),
                list("b1", "Home", D.accountB),
                list("a2", "Errands", D.accountA),
            ],
            accounts: [account(D.accountA, D.emailA), account(D.accountB, D.emailB)]
        )

        XCTAssertEqual(entries, [
            .header(D.emailA, iconName: AccountIcon.defaultName),
            .list(id: "a1", title: "Work"),
            .list(id: "a2", title: "Errands"),
            .header(D.emailB, iconName: AccountIcon.defaultName),
            .list(id: "b1", title: "Home"),
            .separator,
            .newList(accountID: D.accountA, title: "New List in \(D.emailA)…"),
            .newList(accountID: D.accountB, title: "New List in \(D.emailB)…"),
        ])
    }

    func testAnAccountThatNeedsSignInGetsNoNewListItem() {
        let entries = TaskListPicker.entries(
            taskLists: [list("a1", "Work", D.accountA)],
            accounts: [account(D.accountA, D.emailA), account(D.accountB, D.emailB, needsSignIn: true)]
        )

        XCTAssertEqual(entries, [
            .header(D.emailA, iconName: AccountIcon.defaultName),
            .list(id: "a1", title: "Work"),
            .separator,
            .newList(accountID: D.accountA, title: "New List in \(D.emailA)…"),
        ])
    }
}
