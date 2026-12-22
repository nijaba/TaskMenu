import AppKit
import Carbon.HIToolbox
import XCTest
@testable import TaskMenu

/// The shortcut value, the recorder's key interpretation, and the Carbon
/// modifier mapping.
final class GlobalShortcutTests: XCTestCase {
    func testDefaultIsOptionShiftCommandT() {
        let shortcut = GlobalShortcut.defaultShortcut
        XCTAssertEqual(shortcut.keyCode, UInt16(kVK_ANSI_T))
        XCTAssertEqual(shortcut.modifiers, [.command, .option, .shift])
        XCTAssertEqual(shortcut.displayString, "⌥⇧⌘T")
    }

    func testDisplayUsesTheMacModifierOrder() {
        let shortcut = GlobalShortcut(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command, .shift, .control, .option], keyLabel: "K")
        XCTAssertEqual(shortcut.displayString, "⌃⌥⇧⌘K")
    }

    func testRequiredModifier() {
        XCTAssertTrue(GlobalShortcut(keyCode: 1, modifiers: [.control], keyLabel: "S").hasRequiredModifier)
        XCTAssertTrue(GlobalShortcut(keyCode: 1, modifiers: [.option], keyLabel: "S").hasRequiredModifier)
        XCTAssertFalse(GlobalShortcut(keyCode: 1, modifiers: [.shift], keyLabel: "S").hasRequiredModifier)
        XCTAssertFalse(GlobalShortcut(keyCode: 1, modifiers: [], keyLabel: "S").hasRequiredModifier)
    }

    func testCodableRoundTrip() throws {
        let data = try JSONEncoder().encode(GlobalShortcut.defaultShortcut)
        XCTAssertEqual(try JSONDecoder().decode(GlobalShortcut.self, from: data), .defaultShortcut)
    }

    /// The stored form is shared with other platforms and settings files, so
    /// the raw modifier values must stay AppKit's.
    func testStoredFormKeepsAppKitRawModifierValues() throws {
        let raw: [(UInt, NSEvent.ModifierFlags)] = [
            (1 << 17, .shift), (1 << 18, .control), (1 << 19, .option), (1 << 20, .command)
        ]
        for (value, flag) in raw {
            XCTAssertEqual(GlobalShortcut(keyCode: 1, modifiers: flag, keyLabel: "S").modifierFlagsRawValue, value)
        }
        XCTAssertEqual(GlobalShortcut.defaultShortcut.modifierFlagsRawValue, 1 << 17 | 1 << 19 | 1 << 20)
    }

    func testRawModifiersMatchTheAppKitInitializerAndDropExtraFlags() {
        let caps = NSEvent.ModifierFlags.capsLock.rawValue
        let raw = NSEvent.ModifierFlags([.command, .shift]).rawValue | caps
        XCTAssertEqual(
            GlobalShortcut(keyCode: 1, modifierFlagsRawValue: raw, keyLabel: "S"),
            GlobalShortcut(keyCode: 1, modifiers: [.command, .shift], keyLabel: "S")
        )
    }

    func testRecorderEscapeCancelsAndDeleteClears() {
        XCTAssertEqual(ShortcutRecorderInput.interpret(keyCode: UInt16(kVK_Escape), modifiers: [], characters: "\u{1b}"), .cancel)
        XCTAssertEqual(ShortcutRecorderInput.interpret(keyCode: UInt16(kVK_Delete), modifiers: [], characters: "\u{7f}"), .clear)
        XCTAssertEqual(ShortcutRecorderInput.interpret(keyCode: UInt16(kVK_ForwardDelete), modifiers: [], characters: nil), .clear)
    }

    func testRecorderRecordsACombinationWithCommandOptionOrControl() {
        XCTAssertEqual(
            ShortcutRecorderInput.interpret(keyCode: UInt16(kVK_ANSI_J), modifiers: [.control, .option], characters: "j"),
            .record(GlobalShortcut(keyCode: UInt16(kVK_ANSI_J), modifiers: [.control, .option], keyLabel: "J"))
        )
        // Caps Lock and the function flag are not part of a shortcut.
        XCTAssertEqual(
            ShortcutRecorderInput.interpret(keyCode: UInt16(kVK_ANSI_T), modifiers: [.command, .shift, .capsLock], characters: "t"),
            .record(GlobalShortcut(keyCode: UInt16(kVK_ANSI_T), modifiers: [.command, .shift], keyLabel: "T"))
        )
    }

    func testRecorderRejectsPlainAndShiftOnlyKeys() {
        XCTAssertEqual(ShortcutRecorderInput.interpret(keyCode: UInt16(kVK_ANSI_T), modifiers: [], characters: "t"), .reject)
        XCTAssertEqual(ShortcutRecorderInput.interpret(keyCode: UInt16(kVK_ANSI_T), modifiers: [.shift], characters: "T"), .reject)
        // Escape with a modifier is a combination, not a cancel, and is still recorded.
        XCTAssertEqual(
            ShortcutRecorderInput.interpret(keyCode: UInt16(kVK_Space), modifiers: [.option], characters: " "),
            .record(GlobalShortcut(keyCode: UInt16(kVK_Space), modifiers: [.option], keyLabel: "Space"))
        )
    }

    @MainActor
    func testCarbonModifierMapping() {
        XCTAssertEqual(
            CarbonGlobalHotKeyService.carbonModifiers(for: [.command, .option, .shift]),
            UInt32(cmdKey | optionKey | shiftKey)
        )
        XCTAssertEqual(CarbonGlobalHotKeyService.carbonModifiers(for: [.control]), UInt32(controlKey))
    }
}
