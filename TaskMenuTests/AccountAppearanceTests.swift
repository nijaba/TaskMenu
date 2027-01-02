import AppKit
import XCTest
@testable import TaskMenu

/// Account colors and short names: the palette and default for new
/// accounts, the short-name limit, saving, and where they show (only with
/// two or more accounts): the list picker, the pane header, Settings rows
/// and reminders.
@MainActor
final class AccountAppearanceTests: XCTestCase {
    private typealias D = AccountTestData

    private var userDefaults: UserDefaults!
    private var suiteName: String!
    private var notifications: TestDueDateNotificationService!
    private var apiA: AccountFakeTasksAPI!
    private var apiB: AccountFakeTasksAPI!

    override func setUp() async throws {
        suiteName = "dev.crazytan.TaskMenu.tests.appearance.\(UUID().uuidString)"
        userDefaults = UserDefaults(suiteName: suiteName)
        notifications = TestDueDateNotificationService()
        apiA = AccountFakeTasksAPI(lists: [D.list("a1", "Work")], tasksByListID: ["a1": [D.task("a1-t1")]])
        apiB = AccountFakeTasksAPI(lists: [D.list("b1", "Home")], tasksByListID: ["b1": [D.task("b1-t1")]])
    }

    override func tearDown() async throws {
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    private func sessionA() -> GoogleAccountSession {
        GoogleAccountSession(accountID: D.accountA, email: D.emailA, api: apiA)
    }

    private func sessionB() -> GoogleAccountSession {
        GoogleAccountSession(accountID: D.accountB, email: D.emailB, api: apiB)
    }

    private func makeState(
        sessions: [GoogleAccountSession]? = nil,
        provider: FakeGoogleAccountProvider? = nil
    ) -> AppState {
        AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService(), legacyKeychain: InMemoryKeychainService()),
            api: apiA,
            userDefaults: userDefaults,
            dueDateNotificationService: notifications,
            accountProvider: provider ?? FakeGoogleAccountProvider(
                accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA
            ),
            accountSessions: sessions ?? [sessionA(), sessionB()]
        )
    }

    private func waitUntilAsync(_ condition: @escaping () async -> Bool) async {
        for _ in 0..<100 {
            if await condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    // MARK: - Palette and short names

    func testThePaletteHasEightDistinctColors() {
        XCTAssertEqual(AccountPalette.colors.count, 8)
        XCTAssertEqual(Set(AccountPalette.colors).count, 8)
        for color in AccountPalette.colors {
            XCTAssertNotNil(color.range(of: "^#[0-9A-F]{6}$", options: .regularExpression), color)
        }
    }

    func testTheNextColorIsTheFirstUnused() {
        let colors = AccountPalette.colors
        XCTAssertEqual(AccountPalette.nextColor(used: []), colors.first)
        XCTAssertEqual(AccountPalette.nextColor(used: [colors[0], colors[2]]), colors[1])
        XCTAssertEqual(AccountPalette.nextColor(used: colors), colors.first, "starts over once all are taken")
    }

    func testShortNamesAreTrimmedCutToTwelveAndEmptyMeansNone() {
        XCTAssertEqual(AccountShortName.maxLength, 12)
        XCTAssertEqual(AccountShortName.normalized("  Work "), "Work")
        XCTAssertEqual(AccountShortName.normalized("A name far too long"), "A name far t")
        XCTAssertNil(AccountShortName.normalized("   "))
    }

    func testAppearancesRoundTripThroughPreferences() {
        let appearances = [D.accountA: AccountAppearance(colorHex: "#0A84FF", shortName: "Work")]
        AccountAppearanceStore.save(appearances, to: userDefaults)
        XCTAssertEqual(AccountAppearanceStore.load(from: userDefaults), appearances)
        XCTAssertNotNil(userDefaults.data(forKey: Constants.UserDefaults.accountAppearancesKey))
    }

    func testTheDisplayNameIsTheShortNameElseTheEmail() {
        var account = AccountSummary(id: D.accountA, email: D.emailA, isDefault: true, needsSignIn: false)
        XCTAssertEqual(account.displayName, D.emailA)
        account.shortName = "Work"
        XCTAssertEqual(account.displayName, "Work")
    }

    // MARK: - AppState

    func testEveryAccountGetsADistinctColorThatIsSaved() {
        let state = makeState()

        let colors = state.accounts.compactMap(\.colorHex)
        XCTAssertEqual(colors, Array(AccountPalette.colors.prefix(2)))
        XCTAssertEqual(AccountAppearanceStore.load(from: userDefaults).count, 2, "defaults are saved, so they never shift")
    }

    func testAnAddedAccountTakesTheFirstUnusedColor() async {
        let provider = FakeGoogleAccountProvider(accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA)
        provider.nextSignIn = GoogleAccountSession(
            accountID: D.accountC, email: D.emailC, api: AccountFakeTasksAPI(lists: [D.list("c1", "Club")])
        )
        AccountAppearanceStore.save([D.accountA: AccountAppearance(colorHex: AccountPalette.colors[1])], to: userDefaults)
        let state = makeState(provider: provider)
        await state.loadTaskLists()

        await state.addAccount()

        XCTAssertEqual(state.accounts.map(\.colorHex), [
            AccountPalette.colors[1], AccountPalette.colors[0], AccountPalette.colors[2],
        ])
    }

    func testShortNameAndColorAreSavedAndShown() {
        let state = makeState()

        state.setAccountShortName("  Work  ", for: D.accountA)
        state.setAccountColor("#FF375F", for: D.accountB)

        XCTAssertEqual(state.accounts.first?.shortName, "Work")
        XCTAssertEqual(state.accounts.last?.colorHex, "#FF375F")
        XCTAssertEqual(state.accountDisplayName(forAccountID: D.accountA), "Work")
        XCTAssertEqual(state.accountDisplayName(forAccountID: D.accountB), D.emailB)

        let relaunched = makeState()
        XCTAssertEqual(relaunched.accounts.first?.shortName, "Work")
        XCTAssertEqual(relaunched.accounts.last?.colorHex, "#FF375F")

        state.setAccountShortName("", for: D.accountA)
        XCTAssertNil(state.accounts.first?.shortName)
    }

    func testRemovingAnAccountForgetsItsLook() async {
        let state = makeState()
        await state.loadTaskLists()
        state.setAccountShortName("Home", for: D.accountB)

        await state.removeAccount(D.accountB)

        XCTAssertNil(AccountAppearanceStore.load(from: userDefaults)[D.accountB])
    }

    func testThePaneAccountIsShownOnlyWithTwoAccounts() async {
        let state = makeState()
        await state.loadTaskLists()
        await state.selectList("b1")
        state.setAccountShortName("Home", for: D.accountB)
        XCTAssertEqual(state.paneAccount(state.primaryPane)?.id, D.accountB)
        XCTAssertEqual(state.paneAccount(state.primaryPane)?.shortName, "Home")

        let single = makeState(sessions: [sessionA()])
        await single.loadTaskLists()
        XCTAssertNil(single.paneAccount(single.primaryPane))
    }

    func testRemindersUseTheShortName() async {
        let state = makeState()
        state.setAccountShortName("Home", for: D.accountB)
        await state.loadTaskLists()
        await state.selectList("b1")

        await waitUntilAsync { [notifications] in
            await notifications!.latestSyncCall()?.list.id == "b1"
        }
        let call = await notifications.latestSyncCall()
        XCTAssertEqual(call?.accountName, "Home")
    }

    // MARK: - List picker

    func testPickerHeadersShowTheShortNameWithTheEmailAsToolTip() {
        var work = AccountSummary(id: D.accountA, email: D.emailA, isDefault: true, needsSignIn: false)
        work.shortName = "Work"
        work.colorHex = "#0A84FF"
        var home = AccountSummary(id: D.accountB, email: D.emailB, isDefault: false, needsSignIn: false)
        home.colorHex = "#FF9F0A"
        var a1 = D.list("a1", "Inbox")
        a1.accountID = D.accountA
        var b1 = D.list("b1", "Chores")
        b1.accountID = D.accountB

        let entries = TaskListPicker.entries(taskLists: [a1, b1], accounts: [work, home])

        XCTAssertEqual(entries, [
            .header("Work", toolTip: D.emailA, colorHex: "#0A84FF", iconName: "person"),
            .list(id: "a1", title: "Inbox"),
            .header(D.emailB, toolTip: nil, colorHex: "#FF9F0A", iconName: "person"),
            .list(id: "b1", title: "Chores"),
            .separator,
            .newList(accountID: D.accountA, title: "New List in Work…"),
            .newList(accountID: D.accountB, title: "New List in \(D.emailB)…"),
        ])
    }

    // MARK: - Pane header

    func testThePaneHeaderShowsTheAccountOnlyWhenGiven() throws {
        let header = TaskListHeaderView()
        var home = AccountSummary(id: D.accountB, email: D.emailB, isDefault: false, needsSignIn: false)
        home.shortName = "Home"
        home.colorHex = "#FF9F0A"
        var chores = D.list("b1", "Chores")
        chores.accountID = D.accountB
        let popup = try XCTUnwrap(popUpButton(in: header))

        header.render(listTitle: "Chores", taskLists: [chores], selectedListID: "b1", sortOrder: .myOrder,
                      isLoading: false, paneAccount: home)
        let badge = try XCTUnwrap(views(of: NSImageView.self, in: header).first {
            $0.identifier == TaskListHeaderView.accountBadgeIdentifier
        })
        XCTAssertFalse(badge.isHidden)
        XCTAssertNotNil(badge.image)
        XCTAssertEqual(badge.toolTip, "Home (\(D.emailB))")
        XCTAssertEqual(popup.toolTip, "Home (\(D.emailB))")

        header.render(listTitle: "Chores", taskLists: [chores], selectedListID: "b1", sortOrder: .myOrder,
                      isLoading: false)
        XCTAssertTrue(badge.isHidden)
        XCTAssertEqual(popup.toolTip, "Switch task list")
    }

    // MARK: - Settings

    func testSettingsRowsEditTheShortNameAndColor() throws {
        let state = makeState()
        let controller = SettingsWindowController(appState: state)
        defer { controller.window?.close() }
        let content = try XCTUnwrap(controller.window?.contentViewController)
        content.loadViewIfNeeded()
        controller.select(.account)

        // A table only makes the rows it shows; with more General rows
        // above, the second account sits below the fold.
        for table in views(of: NSTableView.self, in: content.view) {
            for row in 0..<table.numberOfRows {
                _ = table.view(atColumn: 0, row: row, makeIfNecessary: true)
            }
        }
        let fields = views(of: NSTextField.self, in: content.view).filter { $0.placeholderString == "Short name" }
        let wells = views(of: NSColorWell.self, in: content.view)
        XCTAssertEqual(fields.count, 2)
        XCTAssertEqual(wells.count, 2)

        let field = try XCTUnwrap(fields.first)
        field.stringValue = "Work"
        _ = field.sendAction(field.action, to: field.target)
        XCTAssertEqual(state.accountDisplayName(forAccountID: D.accountA), "Work")

        let well = try XCTUnwrap(wells.last)
        well.color = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        _ = well.sendAction(well.action, to: well.target)
        XCTAssertEqual(state.accounts.last?.colorHex, "#FF0000")
    }

    // MARK: - Helpers

    private func popUpButton(in view: NSView) -> NSPopUpButton? {
        views(of: NSPopUpButton.self, in: view).first
    }

    private func views<T: NSView>(of type: T.Type, in view: NSView) -> [T] {
        var found: [T] = []
        if let match = view as? T { found.append(match) }
        for subview in view.subviews {
            found += views(of: type, in: subview)
        }
        return found
    }
}
