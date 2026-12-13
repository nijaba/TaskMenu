import AppKit

/// Registers one system-wide hot key at a time.
@MainActor
protocol GlobalHotKeyRegistering: AnyObject {
    /// Registers `shortcut`, replacing the current one only on success; on
    /// failure the current one stays registered.
    func register(_ shortcut: GlobalShortcut, onPress: @escaping @MainActor () -> Void) -> Bool
    func unregister()
}

@MainActor
final class CarbonGlobalHotKeyService: GlobalHotKeyRegistering {
    static func carbonModifiers(for modifiers: NSEvent.ModifierFlags) -> UInt32 { 0 }

    func register(_ shortcut: GlobalShortcut, onPress: @escaping @MainActor () -> Void) -> Bool { false }

    func unregister() {}
}
