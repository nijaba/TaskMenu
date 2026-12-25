import XCTest
@testable import TaskMenu

/// Settings as text, one `Name: value` per line, and saved views and account
/// looks in both the text and the JSON. Runs on the Mac and on iOS.
@MainActor
final class SettingsTextTests: XCTestCase {
    private var userDefaults: UserDefaults!
    private var suiteName: String!
    private let now = Date(timeIntervalSince1970: 1_767_323_045)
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

    private func makeStore() -> UserDefaultsSettingsStore { UserDefaultsSettingsStore(userDefaults: userDefaults) }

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

    private func seed() {
        SavedViewStore.save([makeView()], to: userDefaults)
        AccountAppearanceStore.save([
            "100": AccountAppearance(colorHex: "#0A84FF", shortName: "Home"),
            "200": AccountAppearance(colorHex: "#FF9F0A", shortName: "Work", iconName: "briefcase")
        ], to: userDefaults)
        userDefaults.set(false, forKey: Constants.UserDefaults.markdownNotesEnabledKey)
        userDefaults.set("dueDate", forKey: Constants.UserDefaults.taskSortOrderKey)
    }

    private func file(_ lines: String) -> String { "TaskMenu settings\nVersion: 1\n\n" + lines }

    private func preview(_ lines: String) throws -> SettingsImportPreview {
        try SettingsTransfer.preview(file(lines), against: makeStore())
    }

    /// The app says "Scheduled", but texts saved or synced by other versions
    /// have the old words, and those versions must read what this one writes.
    func testTextKeepsItsWordsForTheScheduledDate() throws {
        var settings = AppSettings()
        settings.dueDateNotifications = true
        settings.primarySortOrder = .dueDate
        settings.menuBarCounter = .dueToday
        var view = makeView()
        view.sort = .dueDate
        settings.views = [view]

        let text = SettingsText.export(settings, names: SettingsNames(), now: now)

        var lines = ["Due date notifications: on", "Sort order: Due date", "Sort: Due date"]
        #if os(macOS)
        lines.append("Show in menu bar: Due today")
        #endif
        for line in lines {
            XCTAssertTrue(text.contains("\n\(line)\n"), "\(line) missing in \(text)")
        }
        let read = try SettingsTransfer.parse(text)
        XCTAssertEqual(read.skipped, [])
        XCTAssertEqual(read.app.dueDateNotifications, true)
        XCTAssertEqual(read.app.primarySortOrder, .dueDate)
        #if os(macOS)
        XCTAssertEqual(read.app.menuBarCounter, .dueToday)
        #endif
        XCTAssertEqual(read.app.views?.first?.sort, .dueDate)
    }

    // MARK: Export

    func testExportWritesOneSettingPerLineWithAccountsAndViews() {
        seed()
        let names = SettingsNames(listTitles: ["list-a": "Groceries (home)", "list-b": "Bills\nand more"])

        let text = SettingsText.export(makeStore().currentAppSettings, names: names, now: now)

        XCTAssertTrue(text.hasPrefix("TaskMenu settings\nVersion: 1\nExported: 2026-01-02T03:04:05Z\n\n"), text)
        XCTAssertTrue(text.contains("\nFormat notes as Markdown: off\n"), text)
        XCTAssertTrue(text.contains("\nSort order: Due date\n"), text)
        XCTAssertTrue(text.hasSuffix("""


        Account: 100
        Name: Home
        Color: #0A84FF
        Icon: person

        Account: 200
        Name: Work
        Color: #FF9F0A
        Icon: briefcase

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
        """), text)
    }

    func testTextAndJSONRoundTripIntoAnotherDevice() throws {
        seed()
        let settings = makeStore().currentAppSettings
        for exported in [
            SettingsText.export(settings, names: SettingsNames(), now: now),
            SettingsText.export(settings, names: SettingsNames(), now: now).replacingOccurrences(of: "\n", with: "\r\n"),
            SettingsTransfer.exportJSON(settings, now: now)
        ] {
            let otherSuite = suiteName + ".other"
            let other = try XCTUnwrap(UserDefaults(suiteName: otherSuite))
            defer { other.removePersistentDomain(forName: otherSuite) }
            let store = UserDefaultsSettingsStore(userDefaults: other)

            let preview = try SettingsTransfer.preview(exported, against: store)
            XCTAssertEqual(preview.skipped, [])
            SettingsTransfer.apply(preview, to: store)

            XCTAssertEqual(store.currentAppSettings, settings)
            XCTAssertTrue(try SettingsTransfer.preview(exported, against: store).changes.isEmpty)
        }
    }

    func testListsWaitingForGoogleAreNotExported() {
        var view = makeView()
        view.members[0].listIDs = [PendingEditQueue.makeTemporaryID(), "list-b"]
        SavedViewStore.save([view], to: userDefaults)
        userDefaults.set(PendingEditQueue.makeTemporaryID(), forKey: Constants.UserDefaults.primarySelectedListIdKey)

        for text in [
            SettingsText.export(makeStore().currentAppSettings, names: SettingsNames(), now: now),
            SettingsTransfer.exportJSON(makeStore().currentAppSettings, now: now)
        ] {
            XCTAssertFalse(text.contains(PendingEditQueue.temporaryIDPrefix), text)
            XCTAssertTrue(text.contains("list-b"))
        }
    }

    // MARK: Editing by hand

    func testCapitalsSpacesQuotesAndYesAreUnderstood() throws {
        let preview = try SettingsTransfer.preview("""

          taskmenu   SETTINGS
        version:1
        SHOW  NOTES in the task list :  No
        format notes as markdown: \u{201C}Off\u{201D}
        Sort order: due DATE
        """, against: makeStore())

        XCTAssertEqual(preview.skipped, [])
        XCTAssertEqual(preview.settingsToApply.notesPreviewEnabled, false)
        XCTAssertEqual(preview.settingsToApply.markdownNotesEnabled, false)
        XCTAssertEqual(preview.settingsToApply.primarySortOrder, .dueDate)
    }

    func testAMistakeSkipsOnlyItsLineAndNamesIt() throws {
        let preview = try preview("""
        Sort order: alphabetical
        Show notes in the task list: off
        Colour of the sky: blue
        nonsense
        """)

        XCTAssertEqual(preview.changes.map(\.setting), ["Notes in the task list"])
        XCTAssertEqual(preview.skipped, [
            "line 4: Sort order (\u{201C}alphabetical\u{201D} is not a valid value)",
            "line 6: \u{201C}Colour of the sky\u{201D} (unknown setting)",
            "line 7: \u{201C}nonsense\u{201D} (needs \u{201C}name: value\u{201D})"
        ])
    }

    func testAViewLineThatIsMissingOrWrongKeepsItsValue() throws {
        seed()
        let preview = try preview("""
        View: Next week
        ID: \(viewID.uuidString)
        Sort: sideways
        Show completed: off
        """)

        var expected = makeView()
        expected.name = "Next week"
        expected.showsCompleted = false
        XCTAssertEqual(preview.settingsToApply.views, [expected])
        XCTAssertEqual(preview.skipped, ["line 6: Sort (\u{201C}sideways\u{201D} is not a valid value)"])
        XCTAssertEqual(
            preview.changes,
            [SettingChange(setting: "View This week", oldValue: "This week, completed shown", newValue: "Next week, completed hidden")]
        )
        XCTAssertEqual(SettingsTransfer.apply(preview, to: makeStore()), 1)
        XCTAssertEqual(SavedViewStore.load(from: userDefaults), [expected])
    }

    func testListLinesReplaceAViewsLists() throws {
        seed()
        let preview = try preview("""
        View: This week
        List: anything (id list-b, account 100)
        """)

        XCTAssertEqual(preview.settingsToApply.views?.first?.id, viewID, "found by its name")
        XCTAssertEqual(
            preview.settingsToApply.views?.first?.members,
            [SavedViewAccountMember(accountID: "100", includesAllLists: false, listIDs: ["list-b"])]
        )
    }

    func testAnUnreadableListLineKeepsTheViewsLists() throws {
        seed()
        for lines in ["List: A (id list-a, account 100)\nList: B (id list-b, account 100",
                      "List: A (id list-a, account 100)\nAll lists of account:"] {
            let preview = try preview("View: this WEEK\nID: \(viewID.uuidString)\nSearch: x\n" + lines)
            XCTAssertEqual(preview.skipped.count, 1)
            XCTAssertEqual(preview.settingsToApply.views?.first?.members, makeView().members)
        }
    }

    func testAViewIsFoundByItsNameWhateverTheCapitals() throws {
        seed()
        XCTAssertEqual(try preview("View: this WEEK\nSort: Title").settingsToApply.views?.first?.id, viewID)
    }

    func testImportKeepsAViewsListsThatWaitForGoogle() throws {
        let waiting = PendingEditQueue.makeTemporaryID()
        var view = makeView()
        view.members[0].listIDs = ["list-b", waiting]
        view.defaultListID = waiting
        SavedViewStore.save([view], to: userDefaults)

        SettingsTransfer.apply(try preview("View: This week\nSort: Title"), to: makeStore())

        view.sort = .title
        XCTAssertEqual(SavedViewStore.load(from: userDefaults), [view])
    }

    func testANoDefaultListIsCarriedOver() throws {
        var view = makeView()
        view.defaultListID = nil
        let text = SettingsText.export(AppSettings(views: [view]), names: SettingsNames(), now: now)
        seed()

        XCTAssertEqual(try SettingsTransfer.preview(text, against: makeStore()).settingsToApply.views, [view])
    }

    func testAListLineWithoutItsAccountFindsIt() throws {
        let imported = try SettingsTransfer.parse(
            file("View: Food\nList: Groceries (id list-a)"),
            names: SettingsNames(listAccounts: ["list-a": "100"])
        )
        XCTAssertEqual(imported.app.views?.first?.members.first?.accountID, "100")
    }

    func testTheDemoLeavesRealAccountsAndViewsAlone() throws {
        seed()
        let before = makeStore().currentAppSettings
        let appState = AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService()),
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService()
        )
        appState.enterDemoMode()

        let preview = try appState.previewSettingsImport(file("Account: 200\nName: Office\nView: This week\nAll lists of account: 200"))

        XCTAssertTrue(preview.changes.isEmpty)
        XCTAssertEqual(preview.skipped, ["accounts and views (not in the demo)"])
        XCTAssertFalse(appState.exportSettingsText().contains("This week"))
        XCTAssertEqual(makeStore().currentAppSettings.views, before.views)
    }

    func testANewViewNeedsListsAndKeepsTheOthers() throws {
        seed()
        XCTAssertEqual(
            try preview("View: Empty").skipped,
            ["line 4: View \u{201C}Empty\u{201D} (a new view needs its lists)"]
        )

        let preview = try preview("View: Everything\nAll lists of account: 100")
        SettingsTransfer.apply(preview, to: makeStore())

        XCTAssertEqual(SavedViewStore.load(from: userDefaults).map(\.name), ["This week", "Everything"])
    }

    func testAccountLinesChangeOnlyWhatTheySay() throws {
        seed()
        let preview = try preview("""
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
        """)
        SettingsTransfer.apply(preview, to: makeStore())

        XCTAssertEqual(AccountAppearanceStore.load(from: userDefaults), [
            "100": AccountAppearance(colorHex: "#0A84FF", shortName: "Home"),
            "200": AccountAppearance(colorHex: "#FF9F0A", shortName: "Office", iconName: "star"),
            "300": AccountAppearance(colorHex: "#FF375F", shortName: "A very long", iconName: "heart")
        ])
        XCTAssertEqual(preview.changes.first, SettingChange(setting: "Account Work", oldValue: "Work, briefcase", newValue: "Office, star"))
        XCTAssertEqual(preview.skipped, [
            "line 6: Color (\u{201C}green\u{201D} is not a valid value)",
            "line 11: Account (\u{201C}\u{201D} is not a valid value)"
        ])
    }

    func testVersionIsNeededAndANewerOneIsNoted() throws {
        XCTAssertThrowsError(try SettingsTransfer.parse("TaskMenu settings\nSort order: Due date")) {
            XCTAssertEqual($0 as? SettingsTransferError, .invalidVersion)
        }
        let newer = try SettingsTransfer.parse("TaskMenu settings\nVersion: 2\nSort order: Due date")
        XCTAssertEqual(newer.app.primarySortOrder, .dueDate)
        XCTAssertEqual(newer.skipped.count, 1)
    }

    // MARK: JSON

    func testInvalidViewsAndAccountsInJSONAreSkipped() throws {
        let preview = try SettingsTransfer.preview("""
        {"format": "TaskMenu settings", "version": 1,
         "accounts": {"100": {"colorHex": "blue"}, "200": {"colorHex": "#ff9f0a", "iconName": "rocket"}},
         "views": [{"name": "No lists"}, 3]}
        """, against: makeStore())

        XCTAssertEqual(preview.settingsToApply.accounts, ["200": AccountAppearance(colorHex: "#FF9F0A")])
        XCTAssertNil(preview.settingsToApply.views)
        XCTAssertEqual(preview.skipped, [
            "accounts.100 (not a valid account)", "views[0] (not a valid view)", "views[1] (not a valid view)"
        ])
    }

    // MARK: The running app

    func testImportThroughAppStateShowsAndSavesViewsAndLooks() throws {
        let appState = AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService()),
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService()
        )
        let preview = try appState.previewSettingsImport(file("""
        Format notes as Markdown: off
        Account: 200
        Name: Work
        View: Everything
        All lists of account: 200
        """))

        XCTAssertEqual(appState.applySettingsImport(preview), 3)

        XCTAssertFalse(appState.markdownNotesEnabled)
        XCTAssertEqual(appState.savedViews.map(\.name), ["Everything"])
        XCTAssertEqual(appState.accountAppearances["200"]?.shortName, "Work")
        XCTAssertEqual(makeStore().currentAppSettings, appState.currentAppSettings)
        XCTAssertTrue(try appState.previewSettingsImport(appState.exportSettingsText()).changes.isEmpty)
    }

    // MARK: Per platform

    private let macLines = """
    Show in menu bar: open tasks
    Keep on Top: off
    Text size: 118 %
    Window shortcut: control Option J (key 38)
    """

    #if os(iOS)
    func testMacSettingsAreNeitherExportedNorImported() throws {
        let preview = try preview(macLines)
        XCTAssertTrue(preview.changes.isEmpty)
        XCTAssertEqual(preview.skipped.first, "line 4: Show in menu bar (only for the Mac app)")
        XCTAssertEqual(preview.skipped.count, 4)

        for text in [
            SettingsText.export(makeStore().currentAppSettings, names: SettingsNames(), now: now),
            SettingsTransfer.exportJSON(makeStore().currentAppSettings, now: now)
        ] {
            for name in ["Keep on Top", "windowKeepsOnTop", "Text size", "windowTextScale", "Window shortcut", "globalShortcut"] {
                XCTAssertFalse(text.contains(name), "\(name) in \(text)")
            }
        }
    }
    #else
    func testMacSettingsAreRead() throws {
        let preview = try preview(macLines)

        XCTAssertEqual(preview.skipped, [])
        XCTAssertEqual(preview.settingsToApply.menuBarCounter, .openTasks)
        XCTAssertEqual(preview.settingsToApply.windowKeepsOnTop, false)
        XCTAssertEqual(preview.settingsToApply.windowTextScale, 1.15, "the nearest size")
        guard case let .shortcut(shortcut)? = preview.settingsToApply.globalShortcut else { return XCTFail("no shortcut") }
        XCTAssertEqual(shortcut.displayString, "⌃⌥J")
        XCTAssertEqual(shortcut.keyCode, 38)

        for wrong in ["T", "Shift T (key 17)", "Option T (key 900)", "Option (key 17"] {
            XCTAssertEqual(try self.preview("Window shortcut: \(wrong)").skipped.count, 1, wrong)
        }
        XCTAssertEqual(try self.preview("Window shortcut: None").settingsToApply.globalShortcut, GlobalShortcutSetting.none)
        XCTAssertEqual(try self.preview("Text size: 500%").skipped.count, 1)
    }

    func testADraggedEditorWidthIsNotAChangeOfItsOwnExport() throws {
        userDefaults.set(0.4567, forKey: Constants.UserDefaults.windowEditorFractionKey)
        let text = SettingsText.export(makeStore().currentAppSettings, names: SettingsNames(), now: now)

        XCTAssertTrue(text.contains("Editor width: 46%"))
        XCTAssertTrue(try SettingsTransfer.preview(text, against: makeStore()).changes.isEmpty)
    }
    #endif
}
