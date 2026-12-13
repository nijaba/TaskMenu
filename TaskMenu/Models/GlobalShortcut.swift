import AppKit

/// A key combination for the global show/hide-window shortcut.
struct GlobalShortcut: Codable, Sendable, Equatable {
    let keyCode: UInt16
    let modifierFlagsRawValue: UInt
    let keyLabel: String

    init(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, keyLabel: String) {
        self.keyCode = keyCode
        self.modifierFlagsRawValue = modifiers.rawValue
        self.keyLabel = keyLabel
    }

    var modifiers: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifierFlagsRawValue) }

    static let defaultShortcut = GlobalShortcut(keyCode: 0, modifiers: [], keyLabel: "")

    var hasRequiredModifier: Bool { true }

    var displayString: String { "" }
}

/// What a key press means to the shortcut recorder.
enum ShortcutRecorderInput: Equatable {
    case cancel
    case clear
    case reject
    case record(GlobalShortcut)

    static func interpret(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, characters: String?) -> ShortcutRecorderInput {
        .reject
    }
}
