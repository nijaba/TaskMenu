import AppKit
import Carbon.HIToolbox
import XCTest
@testable import TaskMenu

/// Settings › General › "Keyboard shortcut": the recorder shows the current
/// shortcut, records, clears and cancels, and "Shortcut unavailable"
/// appears when the system refuses a combination.
@MainActor
final class SettingsGlobalShortcutRowTests: XCTestCase {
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

    private let controlOptionJ = GlobalShortcut(keyCode: UInt16(kVK_ANSI_J), modifiers: [.control, .option], keyLabel: "J")

    private func makeSettings() throws -> (AppState, SettingsWindowController, NSView) {
        let state = WindowTestSupport.makeState(
            userDefaults: isolated.defaults,
            globalHotKeys: hotKeys,
            systemShortcuts: systemShortcuts
        )
        state.activateGlobalShortcut {}
        let controller = SettingsWindowController(appState: state)
        let content = try XCTUnwrap(controller.window?.contentViewController)
        content.loadViewIfNeeded()
        return (state, controller, content.view)
    }

    private func recorder(in view: NSView) throws -> ShortcutRecorderButton {
        try XCTUnwrap(WindowTestSupport.descendants(of: ShortcutRecorderButton.self, in: view).first {
            $0.accessibilityLabel() == "Keyboard shortcut"
        })
    }

    private func unavailableLabel(in view: NSView) -> NSTextField? {
        WindowTestSupport.descendants(of: NSTextField.self, in: view).first { $0.stringValue == "Shortcut unavailable" }
    }

    func testShowsTheCurrentShortcut() throws {
        let (_, controller, view) = try makeSettings()
        defer { controller.window?.close() }
        XCTAssertEqual(try recorder(in: view).title, "⌥⇧⌘T")
        XCTAssertTrue(unavailableLabel(in: view)?.isHiddenOrHasHiddenAncestor ?? true)
    }

    func testRecordingSavesAndClearingLeavesNoShortcut() async throws {
        let (state, controller, view) = try makeSettings()
        defer { controller.window?.close() }

        try recorder(in: view).apply(.record(controlOptionJ))
        XCTAssertEqual(state.globalShortcut, controlOptionJ)
        XCTAssertEqual(hotKeys.registered, controlOptionJ)
        await WindowTestSupport.settle()
        XCTAssertEqual(try recorder(in: view).title, "⌃⌥J")

        try recorder(in: view).apply(.clear)
        XCTAssertNil(state.globalShortcut)
        await WindowTestSupport.settle()
        XCTAssertEqual(try recorder(in: view).title, "Record Shortcut")
    }

    func testEscapeCancelsRecordingWithoutAChange() throws {
        let (state, controller, view) = try makeSettings()
        defer { controller.window?.close() }
        let recorder = try recorder(in: view)
        recorder.beginRecording()
        XCTAssertTrue(recorder.isRecording)
        recorder.apply(.cancel)
        XCTAssertFalse(recorder.isRecording)
        XCTAssertEqual(state.globalShortcut, .defaultShortcut)
        XCTAssertEqual(recorder.title, "⌥⇧⌘T")
    }

    func testARejectedComboKeepsRecording() throws {
        let (state, controller, view) = try makeSettings()
        defer { controller.window?.close() }
        let recorder = try recorder(in: view)
        recorder.beginRecording()
        recorder.apply(.reject)
        XCTAssertTrue(recorder.isRecording)
        XCTAssertEqual(state.globalShortcut, .defaultShortcut)
    }

    func testAMacOSShortcutShowsUsedByMacOS() async throws {
        let controlOptionSpace = GlobalShortcut(keyCode: UInt16(kVK_Space), modifiers: [.control, .option], keyLabel: "Space")
        systemShortcuts.reserved = [controlOptionSpace]
        let (state, controller, view) = try makeSettings()
        defer { controller.window?.close() }
        try recorder(in: view).apply(.record(controlOptionSpace))
        await WindowTestSupport.settle()

        XCTAssertEqual(state.globalShortcut, .defaultShortcut)
        let label = try XCTUnwrap(WindowTestSupport.descendants(of: NSTextField.self, in: view).first {
            $0.stringValue == "Used by macOS"
        })
        XCTAssertFalse(label.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(try recorder(in: view).title, "⌥⇧⌘T")
    }

    func testARefusedShortcutShowsUnavailableAndKeepsThePreviousOne() async throws {
        let (state, controller, view) = try makeSettings()
        defer { controller.window?.close() }
        hotKeys.failing = [controlOptionJ.displayString]
        try recorder(in: view).apply(.record(controlOptionJ))
        await WindowTestSupport.settle()

        XCTAssertEqual(state.globalShortcut, .defaultShortcut)
        let label = try XCTUnwrap(unavailableLabel(in: view))
        XCTAssertFalse(label.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(try recorder(in: view).title, "⌥⇧⌘T")
    }
}
