import AppKit
import Carbon.HIToolbox
import XCTest
@testable import TaskMenu

/// The settings that came after export/import: reverse order per pane, Keep
/// on Top, and the window shortcut (a cleared shortcut exports as null).
@MainActor
final class SettingsTransferWindowTests: XCTestCase {
    private var userDefaults: UserDefaults!
    private var suiteName: String!
    private let fixedNow = Date(timeIntervalSince1970: 1_767_323_045)
    private let controlOptionK = GlobalShortcut(keyCode: UInt16(kVK_ANSI_K), modifiers: [.control, .option], keyLabel: "K")

    override func setUp() async throws {
        suiteName = "dev.crazytan.TaskMenu.tests.settingswindow.\(UUID().uuidString)"
        userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDown() async throws {
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    private func store(_ defaults: UserDefaults? = nil) -> UserDefaultsSettingsStore {
        UserDefaultsSettingsStore(userDefaults: defaults ?? userDefaults)
    }

    private func file(_ app: String) -> String {
        #"{"format": "TaskMenu settings", "version": 1, "app": "# + app + "}"
    }

    private func appSection(_ json: String) throws -> [String: Any] {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        return try XCTUnwrap(object["app"] as? [String: Any])
    }

    func testDefaultsExportUnreversedOnTopWithTheDefaultShortcut() throws {
        let settings = store().currentAppSettings
        XCTAssertEqual(settings.primarySortReversed, false)
        XCTAssertEqual(settings.secondarySortReversed, false)
        XCTAssertEqual(settings.windowKeepsOnTop, true)
        XCTAssertEqual(settings.globalShortcut, .shortcut(.defaultShortcut))

        let app = try appSection(SettingsTransfer.exportJSON(settings, now: fixedNow))
        let shortcut = try XCTUnwrap(app["globalShortcut"] as? [String: Any])
        XCTAssertEqual(shortcut["keyCode"] as? Int, kVK_ANSI_T)
        XCTAssertEqual(shortcut["keyLabel"] as? String, "T")
        XCTAssertEqual(app["windowKeepsOnTop"] as? Bool, true)
        XCTAssertEqual(app["primarySortReversed"] as? Bool, false)
    }

    func testAClearedShortcutExportsAsNull() throws {
        let state = AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService()),
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService()
        )
        state.setGlobalShortcut(nil)

        let app = try appSection(state.exportSettingsJSON(now: fixedNow))
        XCTAssertTrue(app["globalShortcut"] is NSNull)
        XCTAssertEqual(store().currentAppSettings.globalShortcut, GlobalShortcutSetting.none)
    }

    func testTheNewSettingsRoundTripThroughAnotherDomain() throws {
        let state = AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService()),
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService()
        )
        state.setSortReversed(true, in: state.primaryPane)
        state.setSortReversed(true, in: state.secondaryPane)
        state.windowKeepsOnTop = false
        state.setGlobalShortcut(controlOptionK)
        let exported = state.exportSettingsJSON(now: fixedNow)

        let otherSuite = suiteName + ".other"
        let other = try XCTUnwrap(UserDefaults(suiteName: otherSuite))
        defer { other.removePersistentDomain(forName: otherSuite) }
        let preview = try SettingsTransfer.preview(exported, against: store(other))
        SettingsTransfer.apply(preview, to: store(other))

        let imported = store(other).currentAppSettings
        XCTAssertEqual(imported.primarySortReversed, true)
        XCTAssertEqual(imported.secondarySortReversed, true)
        XCTAssertEqual(imported.windowKeepsOnTop, false)
        XCTAssertEqual(imported.globalShortcut, .shortcut(controlOptionK))
        // The app reads them back on its next launch.
        let relaunched = AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService()),
            userDefaults: other,
            dueDateNotificationService: TestDueDateNotificationService()
        )
        XCTAssertTrue(relaunched.isTaskSortReversed)
        XCTAssertFalse(relaunched.windowKeepsOnTop)
        XCTAssertEqual(relaunched.globalShortcut, controlOptionK)
    }

    func testThePreviewNamesTheNewSettings() throws {
        let preview = try SettingsTransfer.preview(
            file(#"{"primarySortReversed": true, "windowKeepsOnTop": false, "globalShortcut": null}"#),
            against: store()
        )
        XCTAssertEqual(preview.text, """
        Will change: Reverse order: Off → On
        Will change: Keep on Top: On → Off
        Will change: Window shortcut: ⌥⇧⌘T → None
        """)
    }

    func testAShortcutWithoutCommandOptionOrControlIsSkipped() throws {
        let preview = try SettingsTransfer.preview(
            file(#"{"globalShortcut": {"keyCode": 17, "modifierFlagsRawValue": 131072, "keyLabel": "T"}, "windowKeepsOnTop": "yes"}"#),
            against: store()
        )
        XCTAssertTrue(preview.changes.isEmpty)
        XCTAssertEqual(preview.skipped.count, 2)
        XCTAssertTrue(preview.skipped.contains { $0.hasPrefix("app.globalShortcut") })
    }

    func testApplyingThroughAppStateUpdatesTheRunningApp() throws {
        let state = AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService()),
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService()
        )
        let preview = try state.previewSettingsImport(file(#"""
        {"primarySortReversed": true, "secondarySortReversed": true, "windowKeepsOnTop": false,
         "globalShortcut": {"keyCode": 40, "modifierFlagsRawValue": 786432, "keyLabel": "K"}}
        """#))

        XCTAssertEqual(state.applySettingsImport(preview), 4)
        XCTAssertTrue(state.primaryPane.isSortReversed)
        XCTAssertTrue(state.secondaryPane.isSortReversed)
        XCTAssertFalse(state.windowKeepsOnTop)
        XCTAssertEqual(state.globalShortcut, controlOptionK)
    }

    // MARK: Editor split

    func testTheEditorSplitExportsAndRoundTrips() throws {
        XCTAssertEqual(store().currentAppSettings.windowEditorFraction, 0.5)
        userDefaults.set(0.62, forKey: Constants.UserDefaults.windowEditorFractionKey)
        let app = try appSection(SettingsTransfer.exportJSON(store().currentAppSettings, now: fixedNow))
        XCTAssertEqual(app["windowEditorFraction"] as? Double, 0.62)

        let otherSuite = suiteName + ".split"
        let other = try XCTUnwrap(UserDefaults(suiteName: otherSuite))
        defer { other.removePersistentDomain(forName: otherSuite) }
        let preview = try SettingsTransfer.preview(SettingsTransfer.exportJSON(store().currentAppSettings, now: fixedNow), against: store(other))
        XCTAssertTrue(preview.text.contains("Will change: Editor width: 50% → 62%"), preview.text)
        SettingsTransfer.apply(preview, to: store(other))
        XCTAssertEqual(other.double(forKey: Constants.UserDefaults.windowEditorFractionKey), 0.62, accuracy: 0.0001)
    }

    func testAnEditorSplitOutsideTenToNinetyPercentIsSkipped() throws {
        let preview = try SettingsTransfer.preview(
            file(#"{"windowEditorFraction": 1.5, "windowKeepsOnTop": false}"#), against: store()
        )
        XCTAssertEqual(preview.changes.map(\.setting), ["Keep on Top"])
        XCTAssertTrue(preview.skipped.contains { $0.hasPrefix("app.windowEditorFraction") })
    }

    func testApplyingTheEditorSplitUpdatesTheRunningApp() throws {
        let state = AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService()),
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService()
        )
        let preview = try state.previewSettingsImport(file(#"{"windowEditorFraction": 0.4}"#))
        XCTAssertEqual(state.applySettingsImport(preview), 1)
        XCTAssertEqual(state.windowEditorFraction, 0.4, accuracy: 0.0001)
    }

    // MARK: Notes previews

    func testTheNotesPreviewSwitchExportsAndRoundTrips() throws {
        XCTAssertEqual(store().currentAppSettings.notesPreviewEnabled, true)
        userDefaults.set(false, forKey: Constants.UserDefaults.notesPreviewEnabledKey)
        let app = try appSection(SettingsTransfer.exportJSON(store().currentAppSettings, now: fixedNow))
        XCTAssertEqual(app["notesPreviewEnabled"] as? Bool, false)

        let otherSuite = suiteName + ".notes"
        let other = try XCTUnwrap(UserDefaults(suiteName: otherSuite))
        defer { other.removePersistentDomain(forName: otherSuite) }
        let preview = try SettingsTransfer.preview(SettingsTransfer.exportJSON(store().currentAppSettings, now: fixedNow), against: store(other))
        XCTAssertTrue(preview.text.contains("Will change: Notes in the task list: On → Off"), preview.text)
        SettingsTransfer.apply(preview, to: store(other))
        XCTAssertEqual(other.object(forKey: Constants.UserDefaults.notesPreviewEnabledKey) as? Bool, false)
    }

    func testApplyingTheNotesPreviewSwitchUpdatesTheRunningApp() throws {
        let state = AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService()),
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService()
        )
        let preview = try state.previewSettingsImport(file(#"{"notesPreviewEnabled": false}"#))
        XCTAssertEqual(state.applySettingsImport(preview), 1)
        XCTAssertFalse(state.notesPreviewEnabled)
    }
}
