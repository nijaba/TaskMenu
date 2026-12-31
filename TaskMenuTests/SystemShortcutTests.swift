import AppKit
import Carbon.HIToolbox
import XCTest
@testable import TaskMenu

/// Which combinations macOS keeps for itself: the enabled symbolic hot keys
/// (read through Carbon, injected here) plus a built-in list of common
/// defaults for when that read is not possible.
@MainActor
final class SystemShortcutTests: XCTestCase {
    private func shortcut(_ keyCode: Int, _ modifiers: NSEvent.ModifierFlags, _ label: String) -> GlobalShortcut {
        GlobalShortcut(keyCode: UInt16(keyCode), modifiers: modifiers, keyLabel: label)
    }

    func testBuiltInListCoversTheCommonDefaults() {
        let checker = CarbonSystemShortcuts(symbolicHotKeys: { [] })
        XCTAssertTrue(checker.isReservedBySystem(shortcut(kVK_Space, [.control, .option], "Space")))
        XCTAssertTrue(checker.isReservedBySystem(shortcut(kVK_Space, [.control], "Space")))
        XCTAssertTrue(checker.isReservedBySystem(shortcut(kVK_Space, [.command], "Space")))
        XCTAssertTrue(checker.isReservedBySystem(shortcut(kVK_Space, [.command, .option], "Space")))
        XCTAssertTrue(checker.isReservedBySystem(shortcut(kVK_Tab, [.command], "⇥")))
        XCTAssertTrue(checker.isReservedBySystem(shortcut(kVK_ANSI_4, [.command, .shift], "4")))
        XCTAssertFalse(checker.isReservedBySystem(shortcut(kVK_ANSI_V, [.control, .option], "V")))
        XCTAssertFalse(checker.isReservedBySystem(.defaultShortcut))
    }

    func testEnabledSymbolicHotKeysAreReserved() {
        let checker = CarbonSystemShortcuts(symbolicHotKeys: {
            [(keyCode: UInt16(kVK_ANSI_V), carbonModifiers: UInt32(controlKey | optionKey))]
        })
        XCTAssertTrue(checker.isReservedBySystem(shortcut(kVK_ANSI_V, [.control, .option], "V")))
        XCTAssertFalse(checker.isReservedBySystem(shortcut(kVK_ANSI_V, [.control, .option, .shift], "V")))
    }
}
