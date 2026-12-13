import AppKit

/// The opt-in resizable task window.
@MainActor
final class TaskWindowController: NSWindowController {
    static let defaultFrameAutosaveName = ""
    static let minimumContentSize = NSSize.zero

    init(appState: AppState, frameAutosaveName: String? = nil, contentSize: NSSize? = nil) {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: contentSize ?? NSSize(width: 320, height: 480)),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        super.init(window: panel)
        panel.contentViewController = TaskPopoverViewController(appState: appState, onRequestClose: {})
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var layoutTier: TaskLayoutTier { .compact }

    func show() {}

    func toggleVisibility() {}
}
