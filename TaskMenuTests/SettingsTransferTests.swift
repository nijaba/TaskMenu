import Foundation
import XCTest
@testable import TaskMenu

/// Settings export/import: the JSON format, the preview, applying to a
/// UserDefaults domain or to `AppState`, and the `--export-settings` /
/// `--import-settings [--yes]` command line.
@MainActor
final class SettingsTransferTests: XCTestCase {
    private var userDefaults: UserDefaults!
    private var suiteName: String!
    /// 2026-01-02T03:04:05Z
    private let fixedNow = Date(timeIntervalSince1970: 1_767_323_045)

    override func setUp() async throws {
        suiteName = "dev.crazytan.TaskMenu.tests.settingstransfer.\(UUID().uuidString)"
        userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() async throws {
        userDefaults.removePersistentDomain(forName: suiteName)
        userDefaults = nil
        suiteName = nil
    }

    // MARK: Helpers

    private func makeStore() -> UserDefaultsSettingsStore {
        UserDefaultsSettingsStore(userDefaults: userDefaults)
    }

    private func seedEveryAppSetting() {
        userDefaults.set("dueDate", forKey: Constants.UserDefaults.taskSortOrderKey)
        userDefaults.set("myOrder", forKey: Constants.UserDefaults.secondaryTaskSortOrderKey)
        userDefaults.set("dueToday", forKey: Constants.UserDefaults.menuBarCounterModeKey)
        userDefaults.set(true, forKey: Constants.UserDefaults.sideBySideListsEnabledKey)
        userDefaults.set("list-primary", forKey: Constants.UserDefaults.primarySelectedListIdKey)
        userDefaults.set("list-secondary", forKey: Constants.UserDefaults.secondarySelectedListIdKey)
        userDefaults.set(false, forKey: Constants.UserDefaults.dueDateNotificationsEnabledKey)
        userDefaults.set(true, forKey: Constants.UserDefaults.reduceTransparencyKey)
        userDefaults.set(false, forKey: Constants.UserDefaults.automaticUpdateChecksEnabledKey)
    }

    private func jsonObject(_ text: String) throws -> [String: Any] {
        let data = try XCTUnwrap(text.data(using: .utf8))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func settingsFile(app: String, version: Int = 1, extra: String = "") -> String {
        """
        {"format": "TaskMenu settings", "version": \(version), "exportedAt": "2026-01-01T00:00:00Z"\(extra), "app": \(app)}
        """
    }

    private func makeAppState() -> AppState {
        AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService()),
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService()
        )
    }

    // MARK: Export

    func testExportWritesFormatVersionInjectedNowAndEveryAppSetting() throws {
        seedEveryAppSetting()

        let json = SettingsTransfer.exportJSON(makeStore().currentAppSettings, now: fixedNow)
        let object = try jsonObject(json)

        XCTAssertEqual(object["format"] as? String, "TaskMenu settings")
        XCTAssertEqual(object["version"] as? Int, 1)
        XCTAssertEqual(object["exportedAt"] as? String, "2026-01-02T03:04:05Z")
        let app = try XCTUnwrap(object["app"] as? [String: Any])
        XCTAssertEqual(app["primarySortOrder"] as? String, "dueDate")
        XCTAssertEqual(app["secondarySortOrder"] as? String, "myOrder")
        XCTAssertEqual(app["menuBarCounter"] as? String, "dueToday")
        XCTAssertEqual(app["sideBySideLists"] as? Bool, true)
        XCTAssertEqual(app["primaryListId"] as? String, "list-primary")
        XCTAssertEqual(app["secondaryListId"] as? String, "list-secondary")
        XCTAssertEqual(app["dueDateNotifications"] as? Bool, false)
        XCTAssertEqual(app["reduceTransparency"] as? Bool, true)
        XCTAssertEqual(app["automaticUpdateChecks"] as? Bool, false)
    }

    func testExportIsPrettyPrintedWithSortedKeys() {
        seedEveryAppSetting()

        let json = SettingsTransfer.exportJSON(makeStore().currentAppSettings, now: fixedNow)

        XCTAssertTrue(json.contains("\n"), "export should be pretty-printed")
        let keyOrder = ["\"app\"", "\"exportedAt\"", "\"format\"", "\"version\""].compactMap {
            json.range(of: $0)?.lowerBound
        }
        XCTAssertEqual(keyOrder.count, 4)
        XCTAssertEqual(keyOrder, keyOrder.sorted(), "top-level keys should be sorted")
        let appKeys = ["\"automaticUpdateChecks\"", "\"dueDateNotifications\"", "\"menuBarCounter\"",
                       "\"primaryListId\"", "\"primarySortOrder\"", "\"reduceTransparency\""]
            .compactMap { json.range(of: $0)?.lowerBound }
        XCTAssertEqual(appKeys.count, 6)
        XCTAssertEqual(appKeys, appKeys.sorted(), "app keys should be sorted")
    }

    func testExportOfEmptyDefaultsUsesTheAppDefaultsAndOmitsListSelections() throws {
        let settings = makeStore().currentAppSettings

        XCTAssertEqual(settings.primarySortOrder, .myOrder)
        XCTAssertEqual(settings.secondarySortOrder, .myOrder)
        XCTAssertEqual(settings.menuBarCounter, .off)
        XCTAssertEqual(settings.sideBySideLists, false)
        XCTAssertNil(settings.primaryListId)
        XCTAssertNil(settings.secondaryListId)
        XCTAssertEqual(settings.dueDateNotifications, true)
        XCTAssertEqual(settings.reduceTransparency, false)
        XCTAssertEqual(settings.automaticUpdateChecks, true)

        let app = try XCTUnwrap(try jsonObject(SettingsTransfer.exportJSON(settings, now: fixedNow))["app"] as? [String: Any])
        XCTAssertNil(app["primaryListId"])
        XCTAssertNil(app["secondaryListId"])
    }

    func testExportRoundTripsIntoAnotherDomain() throws {
        seedEveryAppSetting()
        let exported = SettingsTransfer.exportJSON(makeStore().currentAppSettings, now: fixedNow)

        let otherSuite = "dev.crazytan.TaskMenu.tests.settingstransfer.other.\(UUID().uuidString)"
        let otherDefaults = try XCTUnwrap(UserDefaults(suiteName: otherSuite))
        defer { otherDefaults.removePersistentDomain(forName: otherSuite) }
        let otherStore = UserDefaultsSettingsStore(userDefaults: otherDefaults)

        let preview = try SettingsTransfer.preview(exported, against: otherStore)
        XCTAssertTrue(preview.skipped.isEmpty, "a fresh export has nothing to skip: \(preview.skipped)")
        SettingsTransfer.apply(preview, to: otherStore)

        XCTAssertEqual(otherStore.currentAppSettings, makeStore().currentAppSettings)
        // Applying the same file again changes nothing.
        let second = try SettingsTransfer.preview(exported, against: otherStore)
        XCTAssertTrue(second.changes.isEmpty)
    }

    func testParseReadsAnExportedFile() throws {
        seedEveryAppSetting()
        let settings = makeStore().currentAppSettings

        let imported = try SettingsTransfer.parse(SettingsTransfer.exportJSON(settings, now: fixedNow))

        XCTAssertEqual(imported.version, 1)
        XCTAssertEqual(imported.app, settings)
        XCTAssertTrue(imported.skipped.isEmpty)
    }

    // MARK: Never exported, never imported

    func testExportNeverContainsTokensTaskDataOrUpdateCheckHistory() {
        seedEveryAppSetting()
        userDefaults.set(Date(timeIntervalSince1970: 1_000), forKey: Constants.UserDefaults.lastUpdateCheckDateKey)
        userDefaults.set("9.9.9", forKey: Constants.UserDefaults.lastAlertedUpdateVersionKey)
        userDefaults.set("ya29.secret-access-token", forKey: "accessToken")
        userDefaults.set("1//secret-refresh-token", forKey: "refreshToken")
        userDefaults.set("Buy milk", forKey: "offlineTaskCache")

        let json = SettingsTransfer.exportJSON(makeStore().currentAppSettings, now: fixedNow)

        for forbidden in ["lastUpdateCheckDate", "lastAlertedUpdateVersion", "9.9.9", "accessToken",
                          "refreshToken", "ya29", "secret", "Buy milk", "offlineTaskCache"] {
            XCTAssertFalse(json.contains(forbidden), "export must not contain \(forbidden)")
        }
    }

    func testImportNeverWritesTokensOrUpdateCheckHistory() throws {
        let file = settingsFile(app: """
        {"reduceTransparency": true, "lastUpdateCheckDate": "2026-01-01T00:00:00Z",
         "lastAlertedUpdateVersion": "9.9.9", "accessToken": "ya29.x", "refreshToken": "1//x"}
        """, extra: #", "keychain": {"accessToken": "ya29.x"}"#)
        let store = makeStore()
        let before = Set(userDefaults.dictionaryRepresentation().keys)

        let preview = try SettingsTransfer.preview(file, against: store)
        SettingsTransfer.apply(preview, to: store)

        let written = Set(userDefaults.dictionaryRepresentation().keys).subtracting(before)
        XCTAssertEqual(written, [Constants.UserDefaults.reduceTransparencyKey])
        XCTAssertNil(userDefaults.object(forKey: Constants.UserDefaults.lastUpdateCheckDateKey))
        XCTAssertNil(userDefaults.object(forKey: Constants.UserDefaults.lastAlertedUpdateVersionKey))
        XCTAssertTrue(preview.skipped.contains("app.accessToken (unknown setting)"))
        XCTAssertTrue(preview.skipped.contains("app.lastUpdateCheckDate (unknown setting)"))
        XCTAssertTrue(preview.skipped.contains("keychain (unknown section)"))
    }

    // MARK: Import rules

    func testImportReplacesOnlyTheSettingsPresentInTheFile() throws {
        seedEveryAppSetting()
        let store = makeStore()
        let before = store.currentAppSettings

        let file = settingsFile(app: #"{"menuBarCounter": "openTasks", "reduceTransparency": false}"#)
        let preview = try SettingsTransfer.preview(file, against: store)
        let applied = SettingsTransfer.apply(preview, to: store)

        XCTAssertEqual(applied, 2)
        var expected = before
        expected.menuBarCounter = .openTasks
        expected.reduceTransparency = false
        XCTAssertEqual(store.currentAppSettings, expected)
        XCTAssertEqual(userDefaults.string(forKey: Constants.UserDefaults.taskSortOrderKey), "dueDate")
        XCTAssertEqual(userDefaults.string(forKey: Constants.UserDefaults.primarySelectedListIdKey), "list-primary")
    }

    func testFileWithoutAppSectionChangesNothing() throws {
        seedEveryAppSetting()
        let store = makeStore()
        let before = store.currentAppSettings

        let preview = try SettingsTransfer.preview(
            #"{"format": "TaskMenu settings", "version": 1}"#,
            against: store
        )

        XCTAssertTrue(preview.changes.isEmpty)
        XCTAssertEqual(SettingsTransfer.apply(preview, to: store), 0)
        XCTAssertEqual(store.currentAppSettings, before)
    }

    func testUnknownKeysAndSectionsAreSkippedAndListed() throws {
        let store = makeStore()
        let file = settingsFile(
            app: #"{"reduceTransparency": true, "fontSize": 14}"#,
            extra: #", "accounts": [], "views": {"compact": true}"#
        )

        let preview = try SettingsTransfer.preview(file, against: store)

        XCTAssertEqual(preview.skipped, [
            "app.fontSize (unknown setting)",
            "accounts (not an object)",
            "views (not a list)"
        ])
        XCTAssertEqual(preview.changes.map(\.setting), ["Reduce transparency"])
        SettingsTransfer.apply(preview, to: store)
        XCTAssertTrue(userDefaults.bool(forKey: Constants.UserDefaults.reduceTransparencyKey))
        XCTAssertNil(userDefaults.object(forKey: "fontSize"))
    }

    func testNewerVersionImportsWhatItUnderstandsAndListsTheVersion() throws {
        let store = makeStore()
        let file = settingsFile(
            app: #"{"menuBarCounter": "dueToday", "newThing": "x"}"#,
            version: 2,
            extra: #", "window": {"x": 1}"#
        )

        let preview = try SettingsTransfer.preview(file, against: store)
        XCTAssertEqual(preview.skipped, [
            "version 2 is newer than this app understands (1); only known settings are imported",
            "window (unknown section)",
            "app.newThing (unknown setting)"
        ])
        XCTAssertEqual(SettingsTransfer.apply(preview, to: store), 1)
        XCTAssertEqual(userDefaults.string(forKey: Constants.UserDefaults.menuBarCounterModeKey), "dueToday")
    }

    func testInvalidJSONThrowsAndAppliesNothing() {
        seedEveryAppSetting()
        let store = makeStore()
        let before = userDefaults.dictionaryRepresentation() as NSDictionary

        for text in ["", "not json", "{\"format\": ", "[1, 2]", "\"TaskMenu settings\""] {
            XCTAssertThrowsError(try SettingsTransfer.preview(text, against: store), text) { error in
                let transferError = error as? SettingsTransferError
                XCTAssertTrue(
                    transferError == .invalidJSON || transferError == .wrongFormat,
                    "\(text): \(error)"
                )
                XCTAssertFalse(transferError?.message.isEmpty ?? true)
            }
        }
        XCTAssertThrowsError(try SettingsTransfer.parse("not json")) { error in
            XCTAssertEqual(error as? SettingsTransferError, .invalidJSON)
        }
        XCTAssertEqual(userDefaults.dictionaryRepresentation() as NSDictionary, before)
    }

    func testWrongFormatThrowsAndAppliesNothing() {
        let files = [
            #"{"version": 1, "app": {"reduceTransparency": true}}"#,
            #"{"format": "Something else", "version": 1, "app": {"reduceTransparency": true}}"#,
            #"{"format": 1, "version": 1, "app": {"reduceTransparency": true}}"#
        ]
        for file in files {
            XCTAssertThrowsError(try SettingsTransfer.parse(file), file) { error in
                XCTAssertEqual(error as? SettingsTransferError, .wrongFormat)
            }
        }
        XCTAssertNil(userDefaults.object(forKey: Constants.UserDefaults.reduceTransparencyKey))
    }

    func testMissingOrInvalidVersionThrows() {
        for version in ["", #", "version": "1""#, #", "version": 0"#, #", "version": 1.5"#, #", "version": true"#] {
            let file = #"{"format": "TaskMenu settings""# + version + #", "app": {}}"#
            XCTAssertThrowsError(try SettingsTransfer.parse(file), file) { error in
                XCTAssertEqual(error as? SettingsTransferError, .invalidVersion)
            }
        }
    }

    func testInvalidValuesAreSkippedNotApplied() throws {
        seedEveryAppSetting()
        let store = makeStore()
        let before = store.currentAppSettings
        let file = settingsFile(app: """
        {"primarySortOrder": "alphabetical", "secondarySortOrder": 3, "menuBarCounter": "everything",
         "sideBySideLists": "yes", "dueDateNotifications": 1, "reduceTransparency": null,
         "primaryListId": "", "secondaryListId": 42, "automaticUpdateChecks": "true"}
        """)

        let preview = try SettingsTransfer.preview(file, against: store)

        XCTAssertTrue(preview.changes.isEmpty, "\(preview.changes)")
        XCTAssertEqual(preview.skipped.count, 9, "\(preview.skipped)")
        XCTAssertTrue(preview.skipped.contains(#"app.primarySortOrder ("alphabetical" is not a valid value)"#))
        XCTAssertTrue(preview.skipped.allSatisfy { $0.hasPrefix("app.") && $0.hasSuffix("is not a valid value)") })
        XCTAssertEqual(SettingsTransfer.apply(preview, to: store), 0)
        XCTAssertEqual(store.currentAppSettings, before)
    }

    func testOneInvalidValueDoesNotBlockTheValidOnes() throws {
        let store = makeStore()
        let file = settingsFile(app: #"{"primarySortOrder": "alphabetical", "secondarySortOrder": "dueDate"}"#)

        let preview = try SettingsTransfer.preview(file, against: store)

        XCTAssertEqual(SettingsTransfer.apply(preview, to: store), 1)
        XCTAssertNil(userDefaults.object(forKey: Constants.UserDefaults.taskSortOrderKey))
        XCTAssertEqual(userDefaults.string(forKey: Constants.UserDefaults.secondaryTaskSortOrderKey), "dueDate")
    }

    // MARK: Preview text

    func testPreviewTextListsChangesThenSkippedLines() throws {
        seedEveryAppSetting()
        let file = settingsFile(
            app: """
            {"primarySortOrder": "myOrder", "menuBarCounter": "openTasks", "reduceTransparency": true,
             "dueDateNotifications": true, "primaryListId": "list-other", "fontSize": 3}
            """,
            extra: #", "window": {}"#
        )

        let preview = try SettingsTransfer.preview(file, against: makeStore())

        XCTAssertEqual(preview.text, """
        Will change: Sort order: Scheduled → My order
        Will change: Show in menu bar: Scheduled today → Open tasks
        Will change: Selected list: list-primary → list-other
        Will change: Scheduled task notifications: Off → On
        Skipped: window (unknown section)
        Skipped: app.fontSize (unknown setting)
        """)
    }

    func testPreviewTextShowsUnsetOldValuesAndNoChanges() throws {
        let store = makeStore()
        let setList = try SettingsTransfer.preview(settingsFile(app: #"{"secondaryListId": "list-b"}"#), against: store)
        XCTAssertEqual(setList.text, "Will change: Second list selection: not set → list-b")

        let nothing = try SettingsTransfer.preview(settingsFile(app: #"{"reduceTransparency": false}"#), against: store)
        XCTAssertEqual(nothing.text, "No changes.")
    }

    // MARK: Applying through AppState

    func testApplyingThroughAppStateUpdatesTheRunningStateAndDefaults() throws {
        let appState = makeAppState()
        let file = settingsFile(app: """
        {"primarySortOrder": "dueDate", "secondarySortOrder": "dueDate", "menuBarCounter": "openTasks",
         "sideBySideLists": true, "reduceTransparency": true, "dueDateNotifications": false,
         "automaticUpdateChecks": false, "primaryListId": "list-a", "secondaryListId": "list-b"}
        """)

        let preview = try appState.previewSettingsImport(file)
        XCTAssertEqual(appState.applySettingsImport(preview), 9)

        XCTAssertEqual(appState.taskSortOrder, .dueDate)
        XCTAssertEqual(appState.secondaryPane.sortOrder, .dueDate)
        XCTAssertEqual(appState.menuBarCounterMode, .openTasks)
        XCTAssertTrue(appState.sideBySideListsEnabled)
        XCTAssertTrue(appState.reduceTransparency)
        XCTAssertFalse(appState.dueDateNotificationsEnabled)
        XCTAssertFalse(appState.automaticUpdateChecksEnabled)
        XCTAssertEqual(appState.primaryPane.selectedListId, "list-a")
        XCTAssertEqual(appState.secondaryPane.selectedListId, "list-b")

        // Persisted exactly where the app reads them on the next launch.
        XCTAssertEqual(UserDefaultsSettingsStore(userDefaults: userDefaults).currentAppSettings, appState.currentAppSettings)
        XCTAssertEqual(userDefaults.string(forKey: Constants.UserDefaults.taskSortOrderKey), "dueDate")
        XCTAssertEqual(userDefaults.string(forKey: Constants.UserDefaults.primarySelectedListIdKey), "list-a")
    }

    func testAppStateExportMatchesItsCurrentSettings() throws {
        let appState = makeAppState()
        appState.reduceTransparency = true
        appState.menuBarCounterMode = .dueToday

        let imported = try SettingsTransfer.parse(appState.exportSettingsJSON(now: fixedNow))

        XCTAssertEqual(imported.app, appState.currentAppSettings)
        XCTAssertEqual(imported.app.reduceTransparency, true)
        XCTAssertEqual(imported.app.menuBarCounter, .dueToday)
        XCTAssertEqual(try jsonObject(appState.exportSettingsJSON(now: fixedNow))["exportedAt"] as? String, "2026-01-02T03:04:05Z")
    }

    // MARK: Command line

    func testCommandParsing() {
        XCTAssertNil(SettingsCommandLine.command(arguments: ["TaskMenu"]))
        XCTAssertNil(SettingsCommandLine.command(arguments: ["TaskMenu", "--testing-window"]))
        XCTAssertNil(SettingsCommandLine.command(arguments: ["TaskMenu", "--yes"]))
        XCTAssertEqual(SettingsCommandLine.command(arguments: ["TaskMenu", "--export-settings"]), .export)
        XCTAssertEqual(
            SettingsCommandLine.command(arguments: ["TaskMenu", "--import-settings"]),
            .importSettings(apply: false)
        )
        XCTAssertEqual(
            SettingsCommandLine.command(arguments: ["TaskMenu", "--import-settings", "--yes"]),
            .importSettings(apply: true)
        )
        XCTAssertEqual(
            SettingsCommandLine.command(arguments: ["TaskMenu", "--yes", "--import-settings"]),
            .importSettings(apply: true)
        )
        guard case .usageError = SettingsCommandLine.command(
            arguments: ["TaskMenu", "--export-settings", "--import-settings"]
        ) else {
            return XCTFail("both modes at once should be a usage error")
        }
    }

    private struct CommandResult {
        var status: Int32
        var output: String
        var error: String
    }

    private func runCommand(
        _ command: SettingsCommand,
        input: String = "",
        anotherInstanceRunning: Bool = false
    ) -> CommandResult {
        var output = ""
        var error = ""
        let status = SettingsCommandLine.run(
            command,
            store: makeStore(),
            readInput: { Data(input.utf8) },
            writeOutput: { output += $0 },
            writeError: { error += $0 },
            isAnotherInstanceRunning: { anotherInstanceRunning },
            now: fixedNow
        )
        return CommandResult(status: status, output: output, error: error)
    }

    func testExportCommandPrintsTheJSONAndSucceeds() throws {
        seedEveryAppSetting()

        let result = runCommand(.export)

        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(
            result.output.trimmingCharacters(in: .whitespacesAndNewlines),
            SettingsTransfer.exportJSON(makeStore().currentAppSettings, now: fixedNow)
        )
        XCTAssertTrue(result.error.isEmpty)
    }

    func testImportCommandWithoutYesPrintsThePreviewAndAppliesNothing() {
        let file = settingsFile(app: #"{"reduceTransparency": true, "fontSize": 3}"#)

        let result = runCommand(.importSettings(apply: false), input: file)

        XCTAssertEqual(result.status, 0)
        XCTAssertTrue(result.output.contains("Will change: Reduce transparency: Off → On"), result.output)
        XCTAssertTrue(result.output.contains("Skipped: app.fontSize (unknown setting)"), result.output)
        XCTAssertFalse(result.output.contains("Applied"))
        XCTAssertNil(userDefaults.object(forKey: Constants.UserDefaults.reduceTransparencyKey))
    }

    func testImportCommandWithYesAppliesAndReportsTheCount() {
        let file = settingsFile(app: #"{"reduceTransparency": true, "menuBarCounter": "openTasks"}"#)

        let result = runCommand(.importSettings(apply: true), input: file)

        XCTAssertEqual(result.status, 0)
        XCTAssertTrue(result.output.contains("Will change: Reduce transparency: Off → On"), result.output)
        XCTAssertTrue(result.output.contains("Applied 2 settings."), result.output)
        XCTAssertTrue(userDefaults.bool(forKey: Constants.UserDefaults.reduceTransparencyKey))
        XCTAssertEqual(userDefaults.string(forKey: Constants.UserDefaults.menuBarCounterModeKey), "openTasks")
    }

    func testImportCommandRejectsBadInputWithExitOne() {
        for input in ["not json", #"{"format": "Other", "version": 1}"#] {
            let result = runCommand(.importSettings(apply: true), input: input)

            XCTAssertEqual(result.status, 1, input)
            XCTAssertFalse(result.error.isEmpty, input)
            XCTAssertFalse(result.output.contains("Applied"), input)
        }
        XCTAssertTrue(userDefaults.dictionaryRepresentation().keys.allSatisfy {
            ![Constants.UserDefaults.reduceTransparencyKey, Constants.UserDefaults.menuBarCounterModeKey].contains($0)
        })
    }

    func testImportCommandRefusesWhileAnotherInstanceRuns() {
        let file = settingsFile(app: #"{"reduceTransparency": true}"#)

        let result = runCommand(.importSettings(apply: true), input: file, anotherInstanceRunning: true)

        XCTAssertEqual(result.status, 2)
        XCTAssertFalse(result.error.isEmpty)
        XCTAssertNil(userDefaults.object(forKey: Constants.UserDefaults.reduceTransparencyKey))
    }

    func testUsageErrorExitsOne() {
        let result = runCommand(.usageError("pick one"))

        XCTAssertEqual(result.status, 1)
        XCTAssertTrue(result.error.contains("pick one"))
    }

    func testAnotherInstanceCheckExcludesTheCurrentProcess() {
        XCTAssertFalse(SettingsCommandLine.isAnotherInstanceRunning(
            bundleIdentifier: "dev.crazytan.TaskMenu",
            currentPID: 100,
            runningPIDs: { _ in [100] }
        ))
        XCTAssertTrue(SettingsCommandLine.isAnotherInstanceRunning(
            bundleIdentifier: "dev.crazytan.TaskMenu",
            currentPID: 100,
            runningPIDs: { _ in [100, 200] }
        ))
        var askedFor: String?
        _ = SettingsCommandLine.isAnotherInstanceRunning(
            bundleIdentifier: "dev.crazytan.TaskMenu",
            currentPID: 100,
            runningPIDs: { askedFor = $0; return [] }
        )
        XCTAssertEqual(askedFor, "dev.crazytan.TaskMenu")
        XCTAssertFalse(SettingsCommandLine.isAnotherInstanceRunning(
            bundleIdentifier: nil,
            currentPID: 100,
            runningPIDs: { _ in [200] }
        ))
    }
}
