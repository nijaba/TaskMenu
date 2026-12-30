import AppKit
import XCTest
@testable import TaskMenu

/// "Sync settings with iCloud": two Macs sharing one fake iCloud account.
@MainActor
final class SettingsSyncTests: XCTestCase {
    private var suiteNames: [String] = []
    private var cloud: FakeCloud!

    override func setUp() async throws {
        cloud = FakeCloud()
    }

    override func tearDown() async throws {
        suiteNames.forEach { UserDefaults().removePersistentDomain(forName: $0) }
        suiteNames = []
        cloud = nil
    }

    // MARK: - On and off

    func testOffByDefaultAndTouchesNothing() throws {
        let mac = try makeMac()
        mac.state.reduceTransparency = true

        XCTAssertFalse(mac.state.settingsSyncEnabled)
        XCTAssertFalse(mac.store.isStarted)
        XCTAssertTrue(cloud.values.isEmpty)
    }

    func testTheFirstMacSendsItsSettingsAndNothingElse() throws {
        let mac = try makeMac()
        mac.state.menuBarCounterMode = .dueToday
        mac.state.setTextSize(1.3)
        mac.state.settingsSyncEnabled = true

        XCTAssertEqual(cloud.values as NSDictionary, [
            "menuBarCounterMode": "dueToday",
            "taskTextScale": 1.3,
            "reduceTransparency": false,
            "notesPreviewEnabled": true,
            "markdownNotesEnabled": true
        ] as NSDictionary)

        mac.state.sideBySideListsEnabled = true
        mac.state.dueDateNotificationsEnabled = false
        mac.state.setPopoverSize(CGSize(width: 500, height: 600), sideBySide: false)
        XCTAssertEqual(cloud.values.count, 5, "settings of one Mac stay there")
    }

    func testASecondMacTakesWhatICloudHas() throws {
        let first = try makeMac(syncing: true)
        first.state.menuBarCounterMode = .openTasks
        first.state.markdownNotesEnabled = false

        let second = try makeMac()
        second.state.menuBarCounterMode = .dueToday
        second.state.reduceTransparency = true
        second.state.settingsSyncEnabled = true

        XCTAssertEqual(second.state.menuBarCounterMode, .openTasks)
        XCTAssertFalse(second.state.markdownNotesEnabled)
        XCTAssertFalse(second.state.reduceTransparency)
        XCTAssertEqual(first.state.menuBarCounterMode, .openTasks)
    }

    func testTurningOffKeepsTheSettingsAndStopsBothWays() throws {
        let first = try makeMac(syncing: true)
        let second = try makeMac(syncing: true)
        first.state.reduceTransparency = true
        second.state.settingsSyncEnabled = false
        XCTAssertTrue(second.state.reduceTransparency)
        XCTAssertFalse(second.store.isStarted)

        first.state.setTextSize(1.5)
        XCTAssertEqual(second.state.taskTextScale, 1)
        second.state.notesPreviewEnabled = false
        XCTAssertTrue(first.state.notesPreviewEnabled)
        XCTAssertEqual(cloud.values["notesPreviewEnabled"] as? Bool, true)
    }

    // MARK: - Changes

    func testEverySettingReachesTheOtherMac() throws {
        let first = try makeMac(syncing: true)
        let second = try makeMac(syncing: true)

        first.state.menuBarCounterMode = .openTasks
        first.state.increaseTextSize()
        first.state.reduceTransparency = true
        second.state.notesPreviewEnabled = false
        second.state.markdownNotesEnabled = false

        for setting in SyncedSetting.allCases {
            XCTAssertEqual(setting.value(in: first.state), setting.value(in: second.state), setting.rawValue)
        }
        XCTAssertEqual(second.state.menuBarCounterMode, .openTasks)
        XCTAssertEqual(second.state.taskTextScale, 1.15)
        XCTAssertTrue(second.state.reduceTransparency)
        XCTAssertFalse(first.state.notesPreviewEnabled)
        XCTAssertFalse(first.state.markdownNotesEnabled)
    }

    /// Sending back what just arrived would make two Macs answer each other.
    func testAReceivedValueIsNotSentBack() throws {
        let first = try makeMac(syncing: true)
        let second = try makeMac(syncing: true)
        let before = second.store.writes

        first.state.reduceTransparency = true

        XCTAssertTrue(second.state.reduceTransparency)
        XCTAssertEqual(second.store.writes, before)
    }

    func testAChangeMadeWhileQuitArrivesAtLaunchAndIsSaved() throws {
        let first = try makeMac(syncing: true)
        let defaults = try makeDefaults()
        _ = try makeMac(defaults: defaults, syncing: true)

        first.state.menuBarCounterMode = .dueToday

        let relaunched = try makeMac(defaults: defaults)
        XCTAssertTrue(relaunched.state.settingsSyncEnabled)
        XCTAssertEqual(relaunched.state.menuBarCounterMode, .dueToday)
        XCTAssertEqual(
            defaults.string(forKey: Constants.UserDefaults.menuBarCounterModeKey),
            MenuBarCounterMode.dueToday.rawValue
        )
    }

    func testValuesThisVersionDoesNotKnowAreLeftAlone() throws {
        cloud.values = ["menuBarCounterMode": "starred", "taskTextScale": 2.0, "reduceTransparency": "maybe"]
        let mac = try makeMac(syncing: true)

        XCTAssertEqual(mac.state.menuBarCounterMode, .off)
        XCTAssertEqual(mac.state.taskTextScale, 1)
        XCTAssertFalse(mac.state.reduceTransparency)
        XCTAssertEqual(cloud.values["menuBarCounterMode"] as? String, "starred")
        XCTAssertEqual(cloud.values["taskTextScale"] as? Double, 2)
        XCTAssertEqual(cloud.values["reduceTransparency"] as? String, "maybe")
    }

    /// Another iCloud account: its settings win, and an empty one is filled.
    func testAnotherICloudAccount() throws {
        let mac = try makeMac(syncing: true)
        mac.state.setTextSize(1.3)

        cloud.values = ["reduceTransparency": true]
        mac.store.onChange?()

        XCTAssertTrue(mac.state.reduceTransparency)
        XCTAssertEqual(mac.state.taskTextScale, 1.3)
        XCTAssertEqual(cloud.values["taskTextScale"] as? Double, 1.3)
    }

    // MARK: - Settings

    func testTheSwitchTurnsTheSyncOn() throws {
        let mac = try makeMac()
        let toggle = try XCTUnwrap(syncSwitch(in: mac.state))
        XCTAssertEqual(toggle.state, .off)
        toggle.performClick(nil)
        XCTAssertTrue(mac.state.settingsSyncEnabled)
        XCTAssertTrue(mac.store.isStarted)
    }

    func testABuildWithoutICloudHasNoSwitch() throws {
        let defaults = try makeDefaults()
        defaults.set(true, forKey: Constants.UserDefaults.settingsSyncEnabledKey)
        let state = makeState(defaults: defaults, store: nil)
        state.reduceTransparency = true
        XCTAssertFalse(state.canSyncSettings)
        XCTAssertNil(syncSwitch(in: state))
    }

    // MARK: - Helpers

    private typealias Mac = (state: AppState, store: FakeSettingsSyncStore)

    private func makeMac(defaults: UserDefaults? = nil, syncing: Bool = false) throws -> Mac {
        let store = FakeSettingsSyncStore(cloud: cloud)
        let state = makeState(defaults: try defaults ?? makeDefaults(), store: store)
        if syncing { state.settingsSyncEnabled = true }
        return (state, store)
    }

    private func makeDefaults() throws -> UserDefaults {
        let name = "dev.crazytan.TaskMenu.tests.settingssync.\(UUID().uuidString)"
        suiteNames.append(name)
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    private func makeState(defaults: UserDefaults, store: (any SettingsSyncStoring)?) -> AppState {
        AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService()),
            userDefaults: defaults,
            dueDateNotificationService: TestDueDateNotificationService(),
            settingsSyncStore: store
        )
    }

    private func syncSwitch(in state: AppState) -> SettingsSwitch? {
        let pane = SettingsPane.general.makeViewController(
            appState: state,
            launchAtLoginService: SystemLaunchAtLoginService()
        )
        pane.loadViewIfNeeded()
        return switches(in: pane.view).first { $0.accessibilityLabel() == "Sync settings with iCloud" }
    }

    private func switches(in view: NSView) -> [SettingsSwitch] {
        ((view as? SettingsSwitch).map { [$0] } ?? []) + view.subviews.flatMap(switches(in:))
    }
}

/// One iCloud account, shared by the stores of several Macs.
@MainActor
private final class FakeCloud {
    var values: [String: Any] = [:]
    var stores: [FakeSettingsSyncStore] = []
}

/// Tells the other Macs about a write at once; like iCloud, never the writer.
@MainActor
private final class FakeSettingsSyncStore: SettingsSyncStoring {
    private let cloud: FakeCloud
    private(set) var onChange: (@MainActor () -> Void)?
    private(set) var writes = 0
    var isStarted: Bool { onChange != nil }

    init(cloud: FakeCloud) {
        self.cloud = cloud
        cloud.stores.append(self)
    }

    func object(forKey key: String) -> Any? { cloud.values[key] }

    func set(_ value: Any, forKey key: String) {
        writes += 1
        cloud.values[key] = value
        for store in cloud.stores where store !== self { store.onChange?() }
    }

    func start(onChange: @escaping @MainActor () -> Void) { self.onChange = onChange }
    func stop() { onChange = nil }
}
