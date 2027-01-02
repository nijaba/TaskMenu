import Foundation

/// The keys of the shortcut for every app. It is one setting for the Mac and
/// Ubuntu, stored by the Mac's number for the key's place on the keyboard.
enum ShortcutKeys {
    /// Linux's number for each of the Mac's.
    private static let linuxKeys: [UInt16: UInt32] = [
        0: 30, 1: 31, 2: 32, 3: 33, 4: 35, 5: 34, 6: 44, 7: 45, 8: 46, 9: 47, 10: 86, 11: 48, 12: 16, 13: 17, 14: 18,
        15: 19, 16: 21, 17: 20, 18: 2, 19: 3, 20: 4, 21: 5, 22: 7, 23: 6, 24: 13, 25: 10, 26: 8, 27: 12, 28: 9, 29: 11,
        30: 27, 31: 24, 32: 22, 33: 26, 34: 23, 35: 25, 36: 28, 37: 38, 38: 36, 39: 40, 40: 37, 41: 39, 42: 43, 43: 51,
        44: 53, 45: 49, 46: 50, 47: 52, 48: 15, 49: 57, 50: 41, 51: 14, 53: 1, 96: 63, 97: 64, 98: 65, 99: 61, 100: 66,
        101: 67, 103: 87, 109: 68, 111: 88, 115: 102, 116: 104, 117: 111, 118: 62, 119: 107, 120: 60, 121: 109, 122: 59,
        123: 105, 124: 106, 125: 108, 126: 103,
    ]
    /// As the Mac shows them; other keys go by what they type.
    private static let labels: [UInt16: String] = [
        49: "Space", 36: "↩", 48: "⇥", 53: "⎋", 51: "⌫", 117: "⌦", 123: "←", 124: "→", 126: "↑", 125: "↓",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟", 122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]
    /// Between Linux's numbers and those that GTK and GNOME use.
    private static let offset: UInt32 = 8

    private static let modifiers: [(mac: String, gtk: String, name: String)] = [
        ("Control", "<Control>", "Ctrl"), ("Option", "<Alt>", "Alt"), ("Shift", "<Shift>", "Shift"),
        ("Command", "<Super>", "Super"),
    ]

    private static func held(_ shortcut: GlobalShortcut) -> [(mac: String, gtk: String, name: String)] {
        modifiers.filter { modifier in
            GlobalShortcut.modifierNames.contains {
                $0.name == modifier.mac && shortcut.modifierFlagsRawValue & $0.flag != 0
            }
        }
    }

    /// What GNOME takes it by: "<Alt><Shift><Super>0x1c".
    static func accelerator(_ shortcut: GlobalShortcut) -> String? {
        guard let key = linuxKeys[shortcut.keyCode] else { return nil }
        return held(shortcut).map(\.gtk).joined() + "0x" + String(key + offset, radix: 16)
    }

    /// "Alt+Shift+Super+T"
    static func name(_ shortcut: GlobalShortcut) -> String {
        (held(shortcut).map(\.name) + [shortcut.keyLabel]).joined(separator: "+")
    }

    /// A shortcut from a key press, by GTK's number for the key and what the
    /// key types on its own. Nil for one that cannot be used everywhere.
    static func shortcut(
        key: UInt32, typing text: String, control: Bool, alt: Bool, shift: Bool, superKey: Bool
    ) -> GlobalShortcut? {
        guard key >= offset, let keyCode = linuxKeys.first(where: { $0.value == key - offset })?.key else { return nil }
        let held = [("Control", control), ("Option", alt), ("Shift", shift), ("Command", superKey)].filter(\.1).map(\.0)
        let flags = GlobalShortcut.modifierNames.filter { held.contains($0.name) }.reduce(0) { $0 | $1.flag }
        let label = labels[keyCode] ?? text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let shortcut = GlobalShortcut(keyCode: keyCode, modifierFlagsRawValue: flags, keyLabel: label)
        return !label.isEmpty && shortcut.hasRequiredModifier ? shortcut : nil
    }
}
