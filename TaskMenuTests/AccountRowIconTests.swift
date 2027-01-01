import AppKit
import XCTest
@testable import TaskMenu

/// In a view that mixes accounts, every row shows its account's icon before
/// the checkbox, and its list tag names the account by short name
/// ("Projects · Work"). A view of one account (with two or more signed in)
/// shows the icon once, in the header.
@MainActor
final class AccountRowIconTests: XCTestCase {
    private typealias D = AccountTestData

    private var userDefaults: UserDefaults!
    private var suiteName: String!
    private var apiA: AccountFakeTasksAPI!
    private var apiB: AccountFakeTasksAPI!

    override func setUp() async throws {
        suiteName = "dev.crazytan.TaskMenu.tests.rowicons.\(UUID().uuidString)"
        userDefaults = UserDefaults(suiteName: suiteName)
        apiA = AccountFakeTasksAPI(
            lists: [D.list("a1", "Inbox")],
            tasksByListID: ["a1": [D.task("a1-t1")]]
        )
        apiB = AccountFakeTasksAPI(
            lists: [D.list("b1", "Projects")],
            tasksByListID: ["b1": [D.task("b1-t1")]]
        )
    }

    override func tearDown() async throws {
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    private func makeState() -> AppState {
        AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService(), legacyKeychain: InMemoryKeychainService()),
            api: apiA,
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService(),
            accountProvider: FakeGoogleAccountProvider(accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA),
            accountSessions: [
                GoogleAccountSession(accountID: D.accountA, email: D.emailA, api: apiA),
                GoogleAccountSession(accountID: D.accountB, email: D.emailB, api: apiB),
            ]
        )
    }

    private func view(_ members: [SavedViewAccountMember]) -> SavedView {
        SavedView(
            id: UUID(), name: "Mixed", members: members, searchText: "",
            showsCompleted: true, sort: .byList, defaultListID: "a1"
        )
    }

    private var bothAccounts: [SavedViewAccountMember] {
        [
            SavedViewAccountMember(accountID: D.accountA, includesAllLists: true, listIDs: []),
            SavedViewAccountMember(accountID: D.accountB, includesAllLists: true, listIDs: []),
        ]
    }

    private func showing(_ members: [SavedViewAccountMember]) async -> AppState {
        let state = makeState()
        state.setAccountShortName("Work", for: D.accountB)
        state.setAccountIcon("briefcase", for: D.accountB)
        await state.loadTaskLists()
        let saved = view(members)
        state.saveView(saved)
        await state.selectView(saved.id)
        return state
    }

    private func task(_ id: String, in state: AppState) throws -> TaskItem {
        try XCTUnwrap(state.primaryPane.tasks.first { $0.id == id })
    }

    // MARK: Tag

    func testTheTagUsesTheShortNameElseTheInitial() {
        XCTAssertEqual(
            SavedViewPresentation.rowTag(listTitle: "Projects", accountName: "Work", accountEmail: D.emailB, spansAccounts: true),
            "Projects · Work"
        )
        XCTAssertEqual(
            SavedViewPresentation.rowTag(listTitle: "Inbox", accountName: nil, accountEmail: D.emailA, spansAccounts: true),
            "Inbox · F"
        )
        XCTAssertEqual(
            SavedViewPresentation.rowTag(listTitle: "Inbox", accountName: "Home", accountEmail: D.emailA, spansAccounts: false),
            "Inbox"
        )
    }

    func testRowsInAMixedViewNameTheirAccountByShortName() async throws {
        let state = await showing(bothAccounts)
        XCTAssertEqual(state.listTag(for: try task("b1-t1", in: state), in: state.primaryPane), "Projects · Work")
        XCTAssertEqual(state.listTag(for: try task("a1-t1", in: state), in: state.primaryPane), "Inbox · F")
    }

    // MARK: Row account

    func testEachRowOfAMixedViewKnowsItsAccount() async throws {
        let state = await showing(bothAccounts)
        let pane = state.primaryPane

        XCTAssertEqual(state.rowAccount(for: try task("b1-t1", in: state), in: pane)?.iconName, "briefcase")
        XCTAssertEqual(state.rowAccount(for: try task("a1-t1", in: state), in: pane)?.iconName, "person")
    }

    func testAOneAccountViewShowsTheIconInTheHeaderNotTheRows() async throws {
        let state = await showing([SavedViewAccountMember(accountID: D.accountB, includesAllLists: true, listIDs: [])])
        let pane = state.primaryPane

        XCTAssertNil(state.rowAccount(for: try task("b1-t1", in: state), in: pane))
        XCTAssertEqual(state.paneAccount(pane)?.iconName, "briefcase")
    }

    func testTheAddFieldHasTheIconOfTheAccountItNames() async throws {
        let mixed = await showing(bothAccounts)
        let list = try XCTUnwrap(mixed.taskLists.first { $0.accountID == D.accountB })
        let account = mixed.addTargetAccount(in: mixed.primaryPane, selectedTaskIDs: [], pickedListID: list.id)
        XCTAssertEqual(account?.iconName, "briefcase")
        let field = TaskQuickAddView()
        field.render(listTitle: "Inbox")
        XCTAssertNil(field.targetAccountIcon)
        field.accountForTarget = { _ in account }
        field.refreshPlaceholder()
        XCTAssertEqual(field.targetAccountIcon?.accessibilityDescription, "briefcase")

        let single = await showing([SavedViewAccountMember(accountID: D.accountB, includesAllLists: true, listIDs: [])])
        XCTAssertNil(single.addTargetAccount(in: single.primaryPane, selectedTaskIDs: []), "it names only the list")
    }

    func testNewListInAnAccountHasItsIcon() throws {
        var home = AccountSummary(id: D.accountB, email: D.emailB, isDefault: false, needsSignIn: false)
        home.iconName = "house"
        let other = AccountSummary(id: D.accountA, email: D.emailA, isDefault: true, needsSignIn: false)
        let header = TaskListHeaderView()
        header.render(listTitle: "Chores", taskLists: [], selectedListID: nil, sortOrder: .myOrder,
                      isLoading: false, accounts: [other, home])
        let items = try XCTUnwrap(header.listPickerMenu).items.filter { $0.title.hasPrefix("New List in") }
        XCTAssertEqual(items.map { $0.image?.accessibilityDescription }, ["person", "house"])
    }

    func testAMixedViewShowsNoAccountInTheHeader() async {
        let state = await showing(bothAccounts)
        XCTAssertNil(state.paneAccount(state.primaryPane))
    }

    func testAPlainListShowsNoRowIcon() async throws {
        let state = await showing(bothAccounts)
        await state.selectList("b1")

        XCTAssertNil(state.rowAccount(for: try task("b1-t1", in: state), in: state.primaryPane))
    }

    // MARK: Rendering

    func testTheIconSitsBeforeTheCheckboxOnEveryMixedRow() async throws {
        let state = await showing(bothAccounts)
        let content = TaskListContentView()
        content.frame = NSRect(x: 0, y: 0, width: 360, height: 400)
        content.render(appState: state, showCompleted: false, expandedCompletedSubtaskParentIDs: [])
        let outline = try XCTUnwrap(descendants(of: content).compactMap { $0 as? NSOutlineView }.first)

        var icons: [String] = []
        for row in 0..<outline.numberOfRows {
            guard let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: true) else { continue }
            // Off screen nothing lays the row out; do it so frames compare.
            cell.frame = NSRect(x: 0, y: 0, width: 360, height: max(outline.rect(ofRow: row).height, 34))
            cell.layoutSubtreeIfNeeded()
            let views = descendants(of: cell)
            guard let check = views.first(where: { ($0.accessibilityLabel() ?? "").hasPrefix("Mark ") }) else { continue }
            let icon = try XCTUnwrap(
                views.compactMap { $0 as? NSImageView }.first { $0.identifier == TaskListRowLayout.accountIconIdentifier },
                "row \(row) has an account icon"
            )
            let iconX = icon.convert(icon.bounds, to: cell).minX
            let checkX = check.convert(check.bounds, to: cell).minX
            XCTAssertLessThan(iconX, checkX, "the icon comes before the checkbox")
            icons.append(icon.image?.accessibilityDescription ?? "")
        }
        XCTAssertEqual(icons.sorted(), ["briefcase", "person"])
    }

    func testAPlainListRendersNoRowIcon() async throws {
        let state = await showing(bothAccounts)
        await state.selectList("b1")
        let content = TaskListContentView()
        content.frame = NSRect(x: 0, y: 0, width: 360, height: 400)
        content.render(appState: state, showCompleted: false, expandedCompletedSubtaskParentIDs: [])
        let outline = try XCTUnwrap(descendants(of: content).compactMap { $0 as? NSOutlineView }.first)

        for row in 0..<outline.numberOfRows {
            guard let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: true) else { continue }
            XCTAssertFalse(descendants(of: cell).contains { $0.identifier == TaskListRowLayout.accountIconIdentifier })
        }
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(descendants)
    }
}
