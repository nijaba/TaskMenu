import AppKit

/// The opt-in resizable task window, opened from the popover's "…" >
/// Open in Window or the global shortcut. A panel so it can float above
/// other apps without the app needing a Dock icon; it shows on every Space,
/// remembers its frame, and picks a layout tier from its size. The popover
/// is unchanged and keeps working alongside it.
@MainActor
final class TaskWindowController: NSWindowController {
    static let defaultFrameAutosaveName = "TaskMenuWindow"
    static let minimumContentSize = NSSize(width: 160, height: 120)
    static let defaultContentSize = NSSize(
        width: TaskMenuMetrics.popoverWidth,
        height: TaskMenuMetrics.signedInPopoverHeight
    )

    private let appState: AppState
    private let taskViewController: TaskPopoverViewController
    private let appStateObserver = TaskMenuAppStateObserver()
    /// Runs when the window closes; `--window-size` quits with it.
    var onClose: (() -> Void)?

    /// `frameAutosaveName` nil keeps the frame out of user defaults
    /// (`--testing-window`, tests). `contentSize` overrides a remembered frame.
    init(
        appState: AppState,
        frameAutosaveName: String? = TaskWindowController.defaultFrameAutosaveName,
        contentSize: NSSize? = nil,
        activationPolicy: (any ActivationPolicyControlling)? = nil
    ) {
        self.appState = appState
        taskViewController = TaskPopoverViewController(
            appState: appState,
            host: .window,
            onRequestClose: {}
        )

        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: contentSize ?? Self.defaultContentSize),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        panel.title = "TaskMenu"
        panel.isReleasedWhenClosed = false
        // Panels hide when the app deactivates by default; this one stays,
        // which is the point of a window that floats over other apps.
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.tabbingMode = .disallowed
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentViewController = taskViewController
        panel.contentMinSize = Self.minimumContentSize
        panel.setContentSize(contentSize ?? Self.defaultContentSize)
        panel.center()

        super.init(window: panel)
        panel.delegate = self

        if let frameAutosaveName {
            // Restores a remembered frame unless the caller asked for a size.
            if contentSize == nil {
                panel.setFrameUsingName(frameAutosaveName)
            }
            panel.setFrameAutosaveName(frameAutosaveName)
        }
        applyKeepOnTop()
        appStateObserver.observe { [appState] in
            _ = appState.windowKeepsOnTop
        } onChange: { [weak self] in
            self?.applyKeepOnTop()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var layoutTier: TaskLayoutTier { taskViewController.layoutTier }

    /// Brings the window forward and makes TaskMenu active so it takes typing.
    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// The global shortcut: hides the window when it is in front and
    /// focused, otherwise brings it forward.
    func hide() {}

    func toggleVisibility() {
        guard let window else { return }
        if window.isVisible, window.isKeyWindow, NSApp.isActive {
            window.orderOut(nil)
        } else {
            show()
        }
    }

    private func applyKeepOnTop() {
        guard let panel = window as? NSPanel else { return }
        panel.isFloatingPanel = appState.windowKeepsOnTop
        panel.level = appState.windowKeepsOnTop ? .floating : .normal
    }
}

extension TaskWindowController: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}
