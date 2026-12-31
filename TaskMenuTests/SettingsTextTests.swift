import XCTest
@testable import TaskMenu

/// The text of the synced settings, one `Name: value` per line. Runs on the
/// Mac and on iOS.
@MainActor
final class SettingsTextTests: XCTestCase {
    private var userDefaults: UserDefaults!
    private var suiteName: String!
    private let viewID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

    override func setUp() async throws {
        suiteName = "dev.crazytan.TaskMenu.tests.settingstext.\(UUID().uuidString)"
        userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDown() async throws {
        userDefaults.removePersistentDomain(forName: suiteName)
        userDefaults = nil
        suiteName = nil
    }

    // MARK: Helpers

    private func makeView() -> SavedView {
        SavedView(
            id: viewID,
            name: "This week",
            members: [
                SavedViewAccountMember(accountID: "100", includesAllLists: false, listIDs: ["list-a", "list-b"]),
                SavedViewAccountMember(accountID: "200", includesAllLists: true, listIDs: [])
            ],
            searchText: "plan: b",
            showsCompleted: true,
            sort: .lastModified,
            defaultListID: "list-b",
            isSortReversed: true
        )
    }

    private func current() -> AppSettings {
        AppSettings(
            accounts: [
                "100": AccountAppearance(colorHex: "#0A84FF", shortName: "Home"),
                "200": AccountAppearance(colorHex: "#FF9F0A", shortName: "Work", iconName: "briefcase")
            ],
            views: [makeView()]
        )
    }

    private func read(
        _ text: String, current: AppSettings = AppSettings(), names: SettingsNames = SettingsNames()
    ) -> (settings: AppSettings, skipped: [String]) {
        SettingsText.parsePage(
            text, keys: Set(SettingsSyncPage.allDevicesKeys + SettingsSyncPage.macKeys), current: current, names: names, viewID: nil
        )
    }

    private func makeAppState() -> AppState {
        AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService()),
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService()
        )
    }

    // MARK: Writing

    /// The app says "Scheduled", but lists synced by other versions have the
    /// old words, and those versions must read what this one writes.
    func testTextKeepsItsWordsForTheScheduledDate() {
        var view = makeView()
        view.sort = .dueDate
        let lines = SettingsText.lines(of: view, names: SettingsNames())
        XCTAssertTrue(lines.contains("Sort: Due date"), "\(lines)")
        XCTAssertEqual(read(lines.joined(separator: "\n")).settings.views, [view])

        #if os(macOS)
        let values = SettingsText.syncValues(of: AppSettings(menuBarCounter: .dueToday), includingMacs: true)
        XCTAssertEqual(values["setting/menuBarCounter"], "Due today")
        XCTAssertEqual(read("Show in menu bar: Due today").settings.menuBarCounter, .dueToday)
        #endif
    }

    func testAViewIsWrittenOnePartPerLineAndReadBack() {
        let names = SettingsNames(listTitles: ["list-a": "Groceries (home)", "list-b": "Bills\nand more"])
        let text = SettingsText.lines(of: makeView(), names: names).joined(separator: "\n")

        XCTAssertEqual(text, """
        View: This week
        ID: 11111111-2222-3333-4444-555555555555
        Sort: Last modified
        Reverse order: on
        Show completed: on
        Search: plan: b
        List: Groceries (home) (id list-a, account 100)
        List: Bills and more (id list-b, account 100)
        All lists of account: 200
        New tasks go to: Bills and more (id list-b)
        """)
        for text in [text, text.replacingOccurrences(of: "\n", with: "\r\n")] {
            XCTAssertEqual(read(text).settings.views, [makeView()])
            XCTAssertEqual(read(text).skipped, [])
        }
    }

    func testListsWaitingForGoogleAreNotWritten() {
        var view = makeView()
        view.members[0].listIDs = [PendingEditQueue.makeTemporaryID(), "list-b"]

        let value = SettingsText.syncValues(of: AppSettings(views: [view]), includingMacs: false)["view/\(viewID.uuidString)"]

        XCTAssertEqual(value?.contains(PendingEditQueue.temporaryIDPrefix), false)
        XCTAssertEqual(value?.contains("list-b"), true)
    }

    // MARK: Editing by hand

    func testCapitalsSpacesQuotesAndYesAreUnderstood() {
        let page = read("""

        SHOW  NOTES in the task list :  No
        format notes as markdown: \u{201C}Off\u{201D}
        """)

        XCTAssertEqual(page.skipped, [])
        XCTAssertEqual(page.settings.notesPreviewEnabled, false)
        XCTAssertEqual(page.settings.markdownNotesEnabled, false)
    }

    func testAMistakeSkipsOnlyItsLineAndNamesIt() {
        let page = read("""
        Format notes as Markdown: sideways
        Show notes in the task list: off
        Colour of the sky: blue
        nonsense
        """)

        XCTAssertEqual(page.settings, AppSettings(notesPreviewEnabled: false))
        XCTAssertEqual(page.skipped, [
            "line 1: Format notes as Markdown (\u{201C}sideways\u{201D} is not a valid value)",
            "line 3: \u{201C}Colour of the sky\u{201D} (unknown setting)",
            "line 4: \u{201C}nonsense\u{201D} (needs \u{201C}name: value\u{201D})"
        ])
    }

    func testAViewLineThatIsMissingOrWrongKeepsItsValue() {
        let page = read("""
        View: Next week
        ID: \(viewID.uuidString)
        Sort: sideways
        Show completed: off
        """, current: current())

        var expected = makeView()
        expected.name = "Next week"
        expected.showsCompleted = false
        XCTAssertEqual(page.settings.views, [expected])
        XCTAssertEqual(page.skipped, ["line 3: Sort (\u{201C}sideways\u{201D} is not a valid value)"])
    }

    func testListLinesReplaceAViewsLists() {
        let view = read("View: This week\nList: anything (id list-b, account 100)", current: current()).settings.views?.first

        XCTAssertEqual(view?.id, viewID, "found by its name")
        XCTAssertEqual(view?.members, [SavedViewAccountMember(accountID: "100", includesAllLists: false, listIDs: ["list-b"])])
    }

    func testAnUnreadableListLineKeepsTheViewsLists() {
        for lines in ["List: A (id list-a, account 100)\nList: B (id list-b, account 100",
                      "List: A (id list-a, account 100)\nAll lists of account:"] {
            let page = read("View: this WEEK\nID: \(viewID.uuidString)\nSearch: x\n" + lines, current: current())
            XCTAssertEqual(page.skipped.count, 1)
            XCTAssertEqual(page.settings.views?.first?.members, makeView().members)
        }
    }

    func testAViewIsFoundByItsNameWhateverTheCapitals() {
        XCTAssertEqual(read("View: this WEEK\nSort: Title", current: current()).settings.views?.first?.id, viewID)
    }

    func testASyncedViewKeepsTheListsThatWaitForGoogle() {
        let waiting = PendingEditQueue.makeTemporaryID()
        var view = makeView()
        view.members[0].listIDs = ["list-b", waiting]
        view.defaultListID = waiting
        var synced = view.forTransfer
        synced.sort = .title
        XCTAssertNil(synced.defaultListID)

        view.sort = .title
        XCTAssertEqual(synced.keepingListsWithoutID(of: view), view)
    }

    func testANoDefaultListIsCarriedOver() {
        var view = makeView()
        view.defaultListID = nil
        let text = SettingsText.lines(of: view, names: SettingsNames()).joined(separator: "\n")
        XCTAssertEqual(read(text, current: current()).settings.views, [view])
    }

    func testAListLineWithoutItsAccountFindsIt() {
        let page = read("View: Food\nList: Groceries (id list-a)", names: SettingsNames(listAccounts: ["list-a": "100"]))
        XCTAssertEqual(page.settings.views?.first?.members.first?.accountID, "100")
    }

    func testANewViewNeedsLists() {
        XCTAssertEqual(read("View: Empty").skipped, ["line 1: View \u{201C}Empty\u{201D} (a new view needs its lists)"])
        XCTAssertEqual(read("View: Everything\nAll lists of account: 100").settings.views?.map(\.name), ["Everything"])
    }

    func testAccountLinesChangeOnlyWhatTheySay() {
        let page = read("""
        Account: 200
        Name: Office
        Color: green
        Account: 300
        Name: A very long account name
        colour: ff375f
        Icon: Heart
        Account:
        Name: Nobody
        Account: 200
        Icon: \u{201C}Star\u{201D}
        """, current: current())

        XCTAssertEqual(page.settings.accounts, [
            "200": AccountAppearance(colorHex: "#FF9F0A", shortName: "Office", iconName: "star"),
            "300": AccountAppearance(colorHex: "#FF375F", shortName: "A very long", iconName: "heart")
        ])
        XCTAssertEqual(page.skipped, [
            "line 3: Color (\u{201C}green\u{201D} is not a valid value)",
            "line 8: Account (\u{201C}\u{201D} is not a valid value)"
        ])
    }

    // MARK: The running app

    func testApplyingThroughAppStateShowsAndSavesViewsAndLooks() {
        let appState = makeAppState()
        let other = SavedView(
            id: UUID(), name: "Everything", members: [.init(accountID: "200", includesAllLists: true, listIDs: [])],
            searchText: "", showsCompleted: false, sort: .title, defaultListID: nil
        )
        appState.saveView(other)
        var settings = current()
        settings.markdownNotesEnabled = false

        appState.applyAppSettings(settings)

        XCTAssertFalse(appState.markdownNotesEnabled)
        XCTAssertTrue(appState.notesPreviewEnabled, "a missing setting stays")
        XCTAssertEqual(appState.savedViews, [other, makeView()])
        XCTAssertEqual(SavedViewStore.load(from: userDefaults), [other, makeView()])
        XCTAssertEqual(AccountAppearanceStore.load(from: userDefaults), current().accounts)
        XCTAssertEqual(appState.currentAppSettings.views, [other, makeView()])
        XCTAssertEqual(appState.currentAppSettings.accounts, current().accounts)
    }

    func testTheDemoKeepsRealAccountsAndViewsToItself() {
        let appState = makeAppState()
        appState.applyAppSettings(current())
        appState.enterDemoMode()

        XCTAssertNil(appState.currentAppSettings.accounts)
        XCTAssertNil(appState.currentAppSettings.views)
    }

    // MARK: Per platform

    private let macLines = """
    Show in menu bar: open tasks
    Keep on Top: off
    Text size: 118 %
    Window shortcut: control Option J (key 38)
    """

    #if os(iOS)
    func testMacSettingsAreNeitherWrittenNorRead() {
        let page = read(macLines)
        XCTAssertEqual(page.settings, AppSettings())
        XCTAssertEqual(page.skipped, [], "another device uses them")

        let values = SettingsText.syncValues(of: makeAppState().currentAppSettings, includingMacs: true)
        XCTAssertEqual(Set(values.keys), Set(SettingsSyncPage.allDevicesKeys.map { "setting/\($0)" }))
    }
    #else
    func testMacSettingsAreRead() {
        let page = read(macLines)

        XCTAssertEqual(page.skipped, [])
        XCTAssertEqual(page.settings.menuBarCounter, .openTasks)
        XCTAssertEqual(page.settings.windowKeepsOnTop, false)
        XCTAssertEqual(page.settings.windowTextScale, 1.15, "the nearest size")
        guard case let .shortcut(shortcut)? = page.settings.globalShortcut else { return XCTFail("no shortcut") }
        XCTAssertEqual(shortcut.displayString, "⌃⌥J")
        XCTAssertEqual(shortcut.keyCode, 38)

        for wrong in ["T", "Shift T (key 17)", "Option T (key 900)", "Option (key 17"] {
            XCTAssertEqual(read("Window shortcut: \(wrong)").skipped.count, 1, wrong)
        }
        XCTAssertEqual(read("Window shortcut: None").settings.globalShortcut, GlobalShortcutSetting.none)
        XCTAssertEqual(read("Text size: 500%").skipped.count, 1)
    }

    func testMacSettingsAreAppliedToTheRunningApp() {
        let appState = makeAppState()
        appState.applyAppSettings(AppSettings(
            menuBarCounter: .openTasks, reduceTransparency: true, windowKeepsOnTop: false, windowTextScale: 1.15
        ))

        XCTAssertEqual(appState.menuBarCounterMode, .openTasks)
        XCTAssertTrue(appState.reduceTransparency)
        XCTAssertFalse(appState.windowKeepsOnTop)
        XCTAssertEqual(appState.windowTextScale, 1.15)
        XCTAssertTrue(userDefaults.bool(forKey: Constants.UserDefaults.reduceTransparencyKey))
    }
    #endif
}
