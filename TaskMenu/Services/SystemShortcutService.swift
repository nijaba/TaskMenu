import AppKit

/// Whether macOS itself uses a key combination.
@MainActor
protocol SystemShortcutChecking: AnyObject {
    func isReservedBySystem(_ shortcut: GlobalShortcut) -> Bool
}

@MainActor
final class CarbonSystemShortcuts: SystemShortcutChecking {
    typealias SymbolicHotKey = (keyCode: UInt16, carbonModifiers: UInt32)

    static let builtInReserved: [GlobalShortcut] = []

    init(symbolicHotKeys: @escaping @MainActor () -> [SymbolicHotKey] = { [] }) {}

    func isReservedBySystem(_ shortcut: GlobalShortcut) -> Bool { false }
}
