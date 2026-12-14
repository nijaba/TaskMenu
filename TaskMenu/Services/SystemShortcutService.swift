import AppKit
import Carbon.HIToolbox

/// Whether macOS itself uses a key combination. macOS takes its own
/// shortcuts (⌃⌥Space switches input source) before any app sees them, even
/// though `RegisterEventHotKey` reports success, so Settings refuses them.
@MainActor
protocol SystemShortcutChecking: AnyObject {
    func isReservedBySystem(_ shortcut: GlobalShortcut) -> Bool
}

/// Reads the enabled system shortcuts with Carbon's `CopySymbolicHotKeys`
/// (System Settings › Keyboard › Keyboard Shortcuts), plus a built-in list
/// of common defaults in case that read returns nothing.
@MainActor
final class CarbonSystemShortcuts: SystemShortcutChecking {
    typealias SymbolicHotKey = (keyCode: UInt16, carbonModifiers: UInt32)

    static let builtInReserved: [GlobalShortcut] = [
        GlobalShortcut(keyCode: UInt16(kVK_Space), modifiers: [.command], keyLabel: "Space"),
        GlobalShortcut(keyCode: UInt16(kVK_Space), modifiers: [.command, .option], keyLabel: "Space"),
        GlobalShortcut(keyCode: UInt16(kVK_Space), modifiers: [.control], keyLabel: "Space"),
        GlobalShortcut(keyCode: UInt16(kVK_Space), modifiers: [.control, .option], keyLabel: "Space"),
        GlobalShortcut(keyCode: UInt16(kVK_Space), modifiers: [.control, .command], keyLabel: "Space"),
        GlobalShortcut(keyCode: UInt16(kVK_Tab), modifiers: [.command], keyLabel: "⇥"),
        GlobalShortcut(keyCode: UInt16(kVK_ANSI_3), modifiers: [.command, .shift], keyLabel: "3"),
        GlobalShortcut(keyCode: UInt16(kVK_ANSI_4), modifiers: [.command, .shift], keyLabel: "4"),
        GlobalShortcut(keyCode: UInt16(kVK_ANSI_5), modifiers: [.command, .shift], keyLabel: "5")
    ]

    private let symbolicHotKeys: @MainActor () -> [SymbolicHotKey]

    init(symbolicHotKeys: @escaping @MainActor () -> [SymbolicHotKey] = CarbonSystemShortcuts.enabledSymbolicHotKeys) {
        self.symbolicHotKeys = symbolicHotKeys
    }

    func isReservedBySystem(_ shortcut: GlobalShortcut) -> Bool {
        let builtIn = Self.builtInReserved.contains {
            $0.keyCode == shortcut.keyCode && $0.modifiers == shortcut.modifiers
        }
        if builtIn { return true }
        let modifiers = CarbonGlobalHotKeyService.carbonModifiers(for: shortcut.modifiers)
        return symbolicHotKeys().contains {
            $0.keyCode == shortcut.keyCode && $0.carbonModifiers == modifiers
        }
    }

    /// Read each time Settings checks, so a change in System Settings counts.
    static func enabledSymbolicHotKeys() -> [SymbolicHotKey] {
        var unmanaged: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&unmanaged) == noErr,
              let entries = unmanaged?.takeRetainedValue() as? [[String: Any]]
        else {
            return []
        }
        let relevant = UInt32(cmdKey | optionKey | controlKey | shiftKey)
        return entries.compactMap { entry in
            guard (entry[kHISymbolicHotKeyEnabled as String] as? Bool) == true,
                  let code = entry[kHISymbolicHotKeyCode as String] as? Int,
                  let modifiers = entry[kHISymbolicHotKeyModifiers as String] as? Int,
                  (0..<0xFFFF).contains(code)
            else {
                return nil
            }
            return (keyCode: UInt16(code), carbonModifiers: UInt32(modifiers) & relevant)
        }
    }
}
