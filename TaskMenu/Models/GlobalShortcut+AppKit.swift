import AppKit
import Carbon.HIToolbox

extension GlobalShortcut {
    static let relevantModifiers = NSEvent.ModifierFlags(rawValue: relevantModifiersRawValue)

    init(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, keyLabel: String) {
        self.init(keyCode: keyCode, modifierFlagsRawValue: modifiers.rawValue, keyLabel: keyLabel)
    }

    var modifiers: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifierFlagsRawValue) }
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
