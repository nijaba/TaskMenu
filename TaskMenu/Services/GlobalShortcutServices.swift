import Foundation

/// Registers one system-wide hot key at a time.
@MainActor
protocol GlobalHotKeyRegistering: AnyObject {
    /// Registers `shortcut`, replacing the current one only on success; on
    /// failure (another app holds the combination) the current one stays
    /// registered.
    func register(_ shortcut: GlobalShortcut, onPress: @escaping @MainActor () -> Void) -> Bool
    func unregister()
}

/// Whether macOS itself uses a key combination. macOS takes its own
/// shortcuts (⌃⌥Space switches input source) before any app sees them, even
/// though `RegisterEventHotKey` reports success, so Settings refuses them.
@MainActor
protocol SystemShortcutChecking: AnyObject {
    func isReservedBySystem(_ shortcut: GlobalShortcut) -> Bool
}

/// For platforms without global shortcuts, and `AppState`'s default: every
/// registration is refused. The Mac app injects `CarbonGlobalHotKeyService`.
@MainActor
final class UnavailableGlobalHotKeys: GlobalHotKeyRegistering {
    func register(_ shortcut: GlobalShortcut, onPress: @escaping @MainActor () -> Void) -> Bool { false }
    func unregister() {}
}

/// The matching default for `SystemShortcutChecking`: nothing is reserved.
/// The Mac app injects `CarbonSystemShortcuts`.
@MainActor
final class NoSystemShortcuts: SystemShortcutChecking {
    func isReservedBySystem(_ shortcut: GlobalShortcut) -> Bool { false }
}
