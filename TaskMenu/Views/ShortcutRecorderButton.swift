import AppKit

/// Click to record a global shortcut.
@MainActor
final class ShortcutRecorderButton: NSButton {
    private(set) var isRecording = false

    func beginRecording() {}

    func apply(_ input: ShortcutRecorderInput) {}
}
