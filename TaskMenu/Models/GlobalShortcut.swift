import AppKit
import Carbon.HIToolbox

/// A key combination for the global show/hide-window shortcut. Stores the
/// virtual key code the system matches on, the modifiers, and the label
/// shown in Settings (taken from the key the user pressed when recording).
struct GlobalShortcut: Codable, Sendable, Equatable {
    let keyCode: UInt16
    let modifierFlagsRawValue: UInt
    let keyLabel: String

    /// The modifiers a shortcut can carry; Caps Lock, Fn and the like are dropped.
    static let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    init(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, keyLabel: String) {
        self.keyCode = keyCode
        self.modifierFlagsRawValue = modifiers.intersection(Self.relevantModifiers).rawValue
        self.keyLabel = keyLabel
    }

    var modifiers: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifierFlagsRawValue) }

    /// ⌥⇧⌘T. Not ⌘⇧T: browsers use that to reopen a closed tab, and a
    /// global hot key would take it from them.
    static let defaultShortcut = GlobalShortcut(
        keyCode: UInt16(kVK_ANSI_T),
        modifiers: [.command, .option, .shift],
        keyLabel: "T"
    )

    /// Shift alone would take ordinary typing; a global shortcut needs
    /// Command, Option or Control.
    var hasRequiredModifier: Bool {
        !modifiers.intersection([.command, .option, .control]).isEmpty
    }

    /// In the order macOS menus use: ⌃⌥⇧⌘.
    var displayString: String {
        var result = ""
        if modifiers.contains(.control) { result += "⌃" }
        if modifiers.contains(.option) { result += "⌥" }
        if modifiers.contains(.shift) { result += "⇧" }
        if modifiers.contains(.command) { result += "⌘" }
        return result + keyLabel
    }
}

/// What a key press means to the shortcut recorder.
enum ShortcutRecorderInput: Equatable {
    case cancel
    case clear
    case reject
    case record(GlobalShortcut)

    private static let namedKeys: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Escape: "⎋",
        kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"
    ]

    /// Escape and Delete on their own cancel and clear; anything else is a
    /// candidate, kept only with Command, Option or Control.
    static func interpret(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, characters: String?) -> ShortcutRecorderInput {
        let modifiers = modifiers.intersection(GlobalShortcut.relevantModifiers)
        if modifiers.isEmpty {
            switch Int(keyCode) {
            case kVK_Escape:
                return .cancel
            case kVK_Delete, kVK_ForwardDelete:
                return .clear
            default:
                break
            }
        }
        let label = namedKeys[Int(keyCode)]
            ?? characters?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            ?? ""
        let shortcut = GlobalShortcut(keyCode: keyCode, modifiers: modifiers, keyLabel: label)
        guard !label.isEmpty, shortcut.hasRequiredModifier else { return .reject }
        return .record(shortcut)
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
    /// From a settings file's raw modifier flags; extra flags are dropped
    /// as in the main initializer.
    init(keyCode: UInt16, modifierFlagsRawValue: UInt, keyLabel: String) {
        self.init(keyCode: keyCode, modifiers: NSEvent.ModifierFlags(rawValue: modifierFlagsRawValue), keyLabel: keyLabel)
    }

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
