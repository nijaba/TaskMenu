import AppKit
import Carbon.HIToolbox
import XCTest
@testable import TaskMenu

/// The global show/hide-window shortcut on `AppState`: its default, saving
/// and clearing, re-registration on change, and the "unavailable" path when
/// the system refuses a combination. Also the window's Keep on Top setting.
@MainActor
final class AppStateGlobalShortcutTests: XCTestCase {
    private var isolated: IsolatedDefaults!
    private var hotKeys: FakeGlobalHotKeyService!
    private var systemShortcuts: FakeSystemShortcuts!

    override func setUp() async throws {
        isolated = IsolatedDefaults()
        hotKeys = FakeGlobalHotKeyService()
        systemShortcuts = FakeSystemShortcuts()
    }

    override func tearDown() async throws {
        isolated.tearDown()
        isolated = nil
        hotKeys = nil
    }

    private func makeState() -> AppState {
        WindowTestSupport.makeState(
            userDefaults: isolated.defaults,
            globalHotKeys: hotKeys,
            systemShortcuts: systemShortcuts
        )
    }

    private let controlOptionJ = GlobalShortcut(keyCode: UInt16(kVK_ANSI_J), modifiers: [.control, .option], keyLabel: "J")

    func testDefaultsToOptionShiftCommandT() {
        XCTAssertEqual(makeState().globalShortcut, .defaultShortcut)
    }

    /// `AppState` defaults to services that do nothing, so both ways the app
    /// builds one must hand it the Carbon ones.
    func testTheAppInjectsTheCarbonServices() {
        let testing = TaskMenuAppDelegate.makeTestingWindowAppState(arguments: ["TaskMenu", "--testing-window"])
        for state in [TaskMenuAppDelegate.makeLiveAppState(userDefaults: isolated.defaults), testing] {
            XCTAssertTrue(state.globalHotKeys is CarbonGlobalHotKeyService)
            XCTAssertTrue(state.systemShortcuts is CarbonSystemShortcuts)
        }
    }

    func testTheAppRefusesAShortcutMacOSUses() {
        let state = TaskMenuAppDelegate.makeTestingWindowAppState(arguments: ["TaskMenu", "--testing-window"])
        state.setGlobalShortcut(GlobalShortcut(keyCode: UInt16(kVK_Space), modifiers: [.control], keyLabel: "Space"))
        XCTAssertEqual(state.globalShortcutRefusal, .usedByMacOS)
        XCTAssertEqual(state.globalShortcut, .defaultShortcut)
    }

    func testNothingIsRegisteredUntilActivated() {
        _ = makeState()
        XCTAssertTrue(hotKeys.registerCalls.isEmpty)
    }

    func testActivationRegistersTheShortcutAndAPressRunsTheHandler() {
        let state = makeState()
        var presses = 0
        state.activateGlobalShortcut { presses += 1 }
        XCTAssertEqual(hotKeys.registered, .defaultShortcut)
        hotKeys.press()
        XCTAssertEqual(presses, 1)
        XCTAssertFalse(state.isGlobalShortcutUnavailable)
    }

    func testChangingTheShortcutReRegistersAndIsSaved() {
        let state = makeState()
        state.activateGlobalShortcut {}
        state.setGlobalShortcut(controlOptionJ)
        XCTAssertEqual(hotKeys.registered, controlOptionJ)
        XCTAssertEqual(state.globalShortcut, controlOptionJ)
        XCTAssertEqual(makeState().globalShortcut, controlOptionJ)
    }

    func testClearingUnregistersAndIsSavedAsNoShortcut() {
        let state = makeState()
        state.activateGlobalShortcut {}
        state.setGlobalShortcut(nil)
        XCTAssertNil(hotKeys.registered)
        XCTAssertEqual(hotKeys.unregisterCount, 1)
        XCTAssertNil(state.globalShortcut)
        // A cleared shortcut stays cleared; it does not fall back to the default.
        XCTAssertNil(makeState().globalShortcut)
    }

    func testARefusedShortcutKeepsThePreviousOneAndSaysUnavailable() {
        let state = makeState()
        state.activateGlobalShortcut {}
        hotKeys.failing = [controlOptionJ.displayString]
        state.setGlobalShortcut(controlOptionJ)
        XCTAssertTrue(state.isGlobalShortcutUnavailable)
        XCTAssertEqual(state.globalShortcut, .defaultShortcut)
        XCTAssertEqual(hotKeys.registered, .defaultShortcut)
        XCTAssertEqual(makeState().globalShortcut, .defaultShortcut)

        // A later success clears the message.
        let controlOptionK = GlobalShortcut(keyCode: UInt16(kVK_ANSI_K), modifiers: [.control, .option], keyLabel: "K")
        state.setGlobalShortcut(controlOptionK)
        XCTAssertFalse(state.isGlobalShortcutUnavailable)
        XCTAssertEqual(state.globalShortcut, controlOptionK)
    }

    /// macOS takes its own shortcuts (⌃⌥Space switches input source) before
    /// any app, even when `RegisterEventHotKey` reports success, so they are
    /// refused up front.
    func testAMacOSShortcutIsRefusedAndKeepsThePreviousOne() {
        let controlOptionSpace = GlobalShortcut(keyCode: UInt16(kVK_Space), modifiers: [.control, .option], keyLabel: "Space")
        systemShortcuts.reserved = [controlOptionSpace]
        let state = makeState()
        state.activateGlobalShortcut {}
        state.setGlobalShortcut(controlOptionSpace)
        XCTAssertEqual(state.globalShortcutRefusal, .usedByMacOS)
        XCTAssertEqual(state.globalShortcut, .defaultShortcut)
        XCTAssertEqual(hotKeys.registerCalls, [.defaultShortcut])
        XCTAssertEqual(makeState().globalShortcut, .defaultShortcut)

        state.setGlobalShortcut(controlOptionJ)
        XCTAssertNil(state.globalShortcutRefusal)
        XCTAssertEqual(state.globalShortcut, controlOptionJ)
    }

    func testAnotherAppsShortcutIsRefusedAsUnavailable() {
        let state = makeState()
        state.activateGlobalShortcut {}
        hotKeys.failing = [controlOptionJ.displayString]
        state.setGlobalShortcut(controlOptionJ)
        XCTAssertEqual(state.globalShortcutRefusal, .unavailable)
    }

    func testRefusalMessages() {
        XCTAssertEqual(GlobalShortcutRefusal.unavailable.message, "Shortcut unavailable")
        XCTAssertEqual(GlobalShortcutRefusal.usedByMacOS.message, "Used by macOS")
    }

    func testARefusalAtLaunchSaysUnavailable() {
        hotKeys.failing = [GlobalShortcut.defaultShortcut.displayString]
        let state = makeState()
        state.activateGlobalShortcut {}
        XCTAssertTrue(state.isGlobalShortcutUnavailable)
        XCTAssertNil(hotKeys.registered)
    }

    func testAShortcutWithoutCommandOptionOrControlIsIgnored() {
        let state = makeState()
        state.activateGlobalShortcut {}
        state.setGlobalShortcut(GlobalShortcut(keyCode: UInt16(kVK_ANSI_T), modifiers: [.shift], keyLabel: "T"))
        XCTAssertEqual(state.globalShortcut, .defaultShortcut)
        XCTAssertEqual(hotKeys.registerCalls.count, 1)
    }

    func testChangingWhileNotActivatedOnlySaves() {
        let state = makeState()
        state.setGlobalShortcut(controlOptionJ)
        XCTAssertTrue(hotKeys.registerCalls.isEmpty)
        XCTAssertEqual(makeState().globalShortcut, controlOptionJ)
    }

    func testKeepOnTopDefaultsOnAndIsSaved() {
        let state = makeState()
        XCTAssertTrue(state.windowKeepsOnTop)
        state.windowKeepsOnTop = false
        XCTAssertFalse(makeState().windowKeepsOnTop)
    }
}
