import AppKit
import Carbon.HIToolbox

/// Registers one system-wide hot key at a time.
@MainActor
protocol GlobalHotKeyRegistering: AnyObject {
    /// Registers `shortcut`, replacing the current one only on success; on
    /// failure (another app holds the combination) the current one stays
    /// registered.
    func register(_ shortcut: GlobalShortcut, onPress: @escaping @MainActor () -> Void) -> Bool
    func unregister()
}

/// `RegisterEventHotKey` from Carbon: works in the sandbox and needs no
/// Accessibility permission, unlike a global `NSEvent` monitor.
@MainActor
final class CarbonGlobalHotKeyService: GlobalHotKeyRegistering {
    /// "TMhk", tagging our hot keys in the shared event stream.
    private static let signature: OSType = 0x544D_686B
    private static let hotKeyID: UInt32 = 1

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var onPress: (@MainActor () -> Void)?

    static func carbonModifiers(for modifiers: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if modifiers.contains(.command) { result |= UInt32(cmdKey) }
        if modifiers.contains(.option) { result |= UInt32(optionKey) }
        if modifiers.contains(.control) { result |= UInt32(controlKey) }
        if modifiers.contains(.shift) { result |= UInt32(shiftKey) }
        return result
    }

    func register(_ shortcut: GlobalShortcut, onPress: @escaping @MainActor () -> Void) -> Bool {
        guard installHandlerIfNeeded() else { return false }
        var newRef: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(shortcut.keyCode),
            Self.carbonModifiers(for: shortcut.modifiers),
            EventHotKeyID(signature: Self.signature, id: Self.hotKeyID),
            GetApplicationEventTarget(),
            0,
            &newRef
        )
        guard status == noErr, let newRef else { return false }
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        hotKeyRef = newRef
        self.onPress = onPress
        return true
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        hotKeyRef = nil
        onPress = nil
    }

    fileprivate func handlePress() {
        onPress?()
    }

    private func installHandlerIfNeeded() -> Bool {
        guard handlerRef == nil else { return true }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            carbonHotKeyHandler,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &handlerRef
        )
        return status == noErr
    }
}

/// Carbon delivers hot keys on the main thread's event loop.
private func carbonHotKeyHandler(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let userData else { return OSStatus(eventNotHandledErr) }
    let service = Unmanaged<CarbonGlobalHotKeyService>.fromOpaque(userData).takeUnretainedValue()
    MainActor.assumeIsolated {
        service.handlePress()
    }
    return noErr
}
