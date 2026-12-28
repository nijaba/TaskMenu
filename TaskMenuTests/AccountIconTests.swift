import AppKit
import XCTest
@testable import TaskMenu

/// Account icons: 12 preset symbols tinted with the account color, person by
/// default, chosen in Settings > Accounts, and shown (with two or more
/// accounts) in the list picker headers and the pane header.
@MainActor
final class AccountIconTests: XCTestCase {
    private typealias D = AccountTestData

    private var userDefaults: UserDefaults!
    private var suiteName: String!

    override func setUp() async throws {
        suiteName = "dev.crazytan.TaskMenu.tests.icons.\(UUID().uuidString)"
        userDefaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() async throws {
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    private func makeState() -> AppState {
        let apiA = AccountFakeTasksAPI(lists: [D.list("a1", "Work")])
        let apiB = AccountFakeTasksAPI(lists: [D.list("b1", "Home")])
        return AppState(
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

    func testThereAreTwelvePresetsStartingWithPerson() {
        XCTAssertEqual(AccountIcon.presets, [
            "person", "briefcase", "house", "building.2", "graduationcap", "heart",
            "star", "cart", "airplane", "hammer", "leaf", "sparkles",
        ])
        XCTAssertEqual(AccountIcon.defaultName, "person")
        for name in AccountIcon.presets {
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name)
        }
    }

    func testAnUnknownIconFallsBackToPerson() {
        XCTAssertEqual(AccountIcon.resolved(nil), "person")
        XCTAssertEqual(AccountIcon.resolved("not.a.preset"), "person")
        XCTAssertEqual(AccountIcon.resolved("leaf"), "leaf")
    }

    func testOlderSavedLooksWithoutAnIconStillLoad() throws {
        let json = ##"{"\##(D.accountA)":{"colorHex":"#0A84FF","shortName":"Work"}}"##
        userDefaults.set(Data(json.utf8), forKey: Constants.UserDefaults.accountAppearancesKey)
        let loaded = AccountAppearanceStore.load(from: userDefaults)
        XCTAssertEqual(loaded[D.accountA]?.shortName, "Work")
        XCTAssertNil(loaded[D.accountA]?.iconName)
    }

    func testTheIconIsSavedAndShownOnTheAccount() {
        let state = makeState()
        XCTAssertEqual(state.accounts.map(\.iconName), ["person", "person"])

        state.setAccountIcon("briefcase", for: D.accountA)
        state.setAccountIcon("not.a.preset", for: D.accountB)

        XCTAssertEqual(state.accounts.map(\.iconName), ["briefcase", "person"])
        XCTAssertEqual(makeState().accounts.first?.iconName, "briefcase")
    }

    func testPickerHeadersCarryTheIcon() {
        var work = AccountSummary(id: D.accountA, email: D.emailA, isDefault: true, needsSignIn: false)
        work.iconName = "briefcase"
        work.colorHex = "#0A84FF"
        let home = AccountSummary(id: D.accountB, email: D.emailB, isDefault: false, needsSignIn: false)
        var a1 = D.list("a1", "Inbox")
        a1.accountID = D.accountA
        var b1 = D.list("b1", "Chores")
        b1.accountID = D.accountB

        let headers = TaskListPicker.entries(taskLists: [a1, b1], accounts: [work, home]).compactMap { entry in
            if case .header(_, _, _, let iconName) = entry { return iconName }
            return nil
        }
        XCTAssertEqual(headers, ["briefcase", "person"])
    }

    func testSettingsOffersThePresetsForEachAccount() throws {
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
        let buttons = views(of: AccountIconButton.self, in: content.view)
        XCTAssertEqual(buttons.count, 2)
        let button = try XCTUnwrap(buttons.first)
        XCTAssertEqual(button.iconName, "person")

        let grid = button.makePresetGrid()
        XCTAssertEqual(grid.presetButtons.map(\.identifier?.rawValue), AccountIcon.presets)
        grid.presetButtons[1].performClick(nil)
        XCTAssertEqual(state.accounts.first?.iconName, "briefcase")
    }

    func testThePaneHeaderBadgeIsTheIcon() throws {
        let header = TaskListHeaderView()
        var home = AccountSummary(id: D.accountB, email: D.emailB, isDefault: false, needsSignIn: false)
        home.iconName = "house"
        home.colorHex = "#FF9F0A"
        var chores = D.list("b1", "Chores")
        chores.accountID = D.accountB

        header.render(listTitle: "Chores", taskLists: [chores], selectedListID: "b1", sortOrder: .myOrder,
                      isLoading: false, paneAccount: home)

        let badge = try XCTUnwrap(views(of: NSImageView.self, in: header).first {
            $0.identifier == TaskListHeaderView.accountBadgeIdentifier
        })
        XCTAssertEqual(badge.image?.accessibilityDescription, "house")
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
