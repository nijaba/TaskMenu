import Foundation

/// A key combination for the global show/hide-window shortcut. Stores the
/// virtual key code the system matches on, the modifiers, and the label
/// shown in Settings (taken from the key the user pressed when recording).
///
/// Foundation only, so settings files carrying a shortcut can be read on
/// platforms without one. The AppKit side (`NSEvent.ModifierFlags`, the
/// recorder) is in `GlobalShortcut+AppKit.swift`.
struct GlobalShortcut: Codable, Sendable, Equatable {
    let keyCode: UInt16
    let modifierFlagsRawValue: UInt
    let keyLabel: String

    /// `NSEvent.ModifierFlags` raw values, which is how shortcuts are stored.
    private enum Modifier {
        static let shift: UInt = 1 << 17
        static let control: UInt = 1 << 18
        static let option: UInt = 1 << 19
        static let command: UInt = 1 << 20
    }

    /// The modifiers a shortcut can carry; Caps Lock, Fn and the like are dropped.
    static let relevantModifiersRawValue = Modifier.command | Modifier.option | Modifier.control | Modifier.shift

    /// In the order macOS menus use.
    static let modifierNames: [(name: String, flag: UInt)] = [
        ("Control", Modifier.control), ("Option", Modifier.option),
        ("Shift", Modifier.shift), ("Command", Modifier.command)
    ]

    init(keyCode: UInt16, modifierFlagsRawValue: UInt, keyLabel: String) {
        self.keyCode = keyCode
        self.modifierFlagsRawValue = modifierFlagsRawValue & Self.relevantModifiersRawValue
        self.keyLabel = keyLabel
    }

    /// ⌥⇧⌘T. Not ⌘⇧T: browsers use that to reopen a closed tab, and a
    /// global hot key would take it from them.
    static let defaultShortcut = GlobalShortcut(
        keyCode: 0x11, // kVK_ANSI_T
        modifierFlagsRawValue: Modifier.command | Modifier.option | Modifier.shift,
        keyLabel: "T"
    )

    /// Shift alone would take ordinary typing; a global shortcut needs
    /// Command, Option or Control.
    var hasRequiredModifier: Bool {
        modifierFlagsRawValue & (Modifier.command | Modifier.option | Modifier.control) != 0
    }

    /// In the order macOS menus use: ⌃⌥⇧⌘.
    var displayString: String {
        var result = ""
        if modifierFlagsRawValue & Modifier.control != 0 { result += "⌃" }
        if modifierFlagsRawValue & Modifier.option != 0 { result += "⌥" }
        if modifierFlagsRawValue & Modifier.shift != 0 { result += "⇧" }
        if modifierFlagsRawValue & Modifier.command != 0 { result += "⌘" }
        return result + keyLabel
    }
}

/// Why Settings refused a shortcut.
enum GlobalShortcutRefusal: Equatable, Sendable {
    /// Another app holds it (`RegisterEventHotKey` failed).
    case unavailable
    /// A macOS keyboard shortcut, which takes the keys before any app.
    case usedByMacOS

    var message: String {
        switch self {
        case .unavailable:
            "Shortcut unavailable"
        case .usedByMacOS:
            "Used by macOS"
        }
    }
}

extension GlobalShortcut {
    /// Stored wrapped, so "no shortcut" is told apart from "never set".
    private struct Stored: Codable {
        let shortcut: GlobalShortcut?
    }

    /// The UserDefaults value for `shortcut` (nil: cleared).
    static func storedData(_ shortcut: GlobalShortcut?) -> Data? {
        try? JSONEncoder().encode(Stored(shortcut: shortcut))
    }

    /// The saved shortcut; ⌥⇧⌘T when none was ever saved.
    static func load(from userDefaults: UserDefaults) -> GlobalShortcut? {
        guard let data = userDefaults.data(forKey: Constants.UserDefaults.globalShortcutKey),
              let stored = try? JSONDecoder().decode(Stored.self, from: data)
        else {
            return .defaultShortcut
        }
        return stored.shortcut
    }
}
