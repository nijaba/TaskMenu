import AppKit

/// Settings' shortcut field: click, then press the new combination. Escape
/// cancels, Delete clears (no shortcut), and a combination without Command,
/// Option or Control beeps and keeps listening. Reports through `onChange`.
@MainActor
final class ShortcutRecorderButton: NSButton {
    static let emptyTitle = "Record Shortcut"
    static let recordingTitle = "Type Shortcut…"

    var shortcut: GlobalShortcut? {
        didSet { updateTitle() }
    }
    var onChange: ((GlobalShortcut?) -> Void)?
    private(set) var isRecording = false

    init(shortcut: GlobalShortcut?, accessibilityLabel: String) {
        self.shortcut = shortcut
        super.init(frame: .zero)
        bezelStyle = .rounded
        controlSize = .small
        font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        target = self
        action = #selector(clicked)
        setAccessibilityLabel(accessibilityLabel)
        toolTip = "Click, then press a shortcut. Delete clears it; Escape cancels."
        updateTitle()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }

    func beginRecording() {
        isRecording = true
        updateTitle()
        window?.makeFirstResponder(self)
    }

    func apply(_ input: ShortcutRecorderInput) {
        switch input {
        case .cancel:
            endRecording()
        case .clear:
            endRecording()
            onChange?(nil)
        case .reject:
            NSSound.beep()
        case let .record(newShortcut):
            endRecording()
            onChange?(newShortcut)
        }
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else {
            super.keyDown(with: event)
            return
        }
        apply(input(for: event))
    }

    /// Command combinations arrive here before `keyDown`.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isRecording, window?.firstResponder === self else {
            return super.performKeyEquivalent(with: event)
        }
        apply(input(for: event))
        return true
    }

    override func resignFirstResponder() -> Bool {
        if isRecording {
            endRecording()
        }
        return super.resignFirstResponder()
    }

    @objc private func clicked() {
        if isRecording {
            endRecording()
        } else {
            beginRecording()
        }
    }

    private func input(for event: NSEvent) -> ShortcutRecorderInput {
        ShortcutRecorderInput.interpret(
            keyCode: event.keyCode,
            modifiers: event.modifierFlags,
            characters: event.charactersIgnoringModifiers
        )
    }

    private func endRecording() {
        isRecording = false
        updateTitle()
    }

    private func updateTitle() {
        title = isRecording ? Self.recordingTitle : (shortcut?.displayString ?? Self.emptyTitle)
    }
}
