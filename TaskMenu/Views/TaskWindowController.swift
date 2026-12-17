import AppKit

/// The opt-in resizable task window, opened from the popover's "…" >
/// Open in Window or the global shortcut. A panel so it can float above
/// other apps without the app needing a Dock icon; it shows on every Space
/// except other apps' full-screen ones,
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
    /// nil in `--testing-window`, which is a regular app throughout.
    private let activationPolicy: (any ActivationPolicyControlling)?
    /// The app launches menu-bar-only.
    private var appliedPolicy: NSApplication.ActivationPolicy = .accessory
    /// Runs when the window closes; `--window-size` quits with it.
    var onClose: (() -> Void)?
    /// The frame size the user last chose by resizing (or the restored one).
    /// Moving to another screen puts it back.
    private(set) var preferredFrameSize: NSSize = .zero
    /// Zoomed to fill its screen. Internal so tests can set it.
    var isMaximized = false
    /// Set while the window applies its own frame after a screen change.
    private var isApplyingScreenFrame = false

    /// `frameAutosaveName` nil keeps the frame out of user defaults
    /// (`--testing-window`, tests). `contentSize` overrides a remembered frame.
    init(
        appState: AppState,
        frameAutosaveName: String? = TaskWindowController.defaultFrameAutosaveName,
        contentSize: NSSize? = nil,
        activationPolicy: (any ActivationPolicyControlling)? = nil
    ) {
        self.appState = appState
        self.activationPolicy = activationPolicy
        taskViewController = TaskPopoverViewController(
            appState: appState,
            host: .window,
            onRequestClose: {}
        )

        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: contentSize ?? Self.defaultContentSize),
            // A utility panel's title bar is about half the usual height.
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .utilityWindow],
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
        // Every Space, but not another app's full-screen Space:
        // `.fullScreenAuxiliary` would put it over full-screen apps.
        panel.collectionBehavior = [.canJoinAllSpaces]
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
        preferredFrameSize = panel.frame.size
        applyKeepOnTop()
        appStateObserver.observe { [appState] in
            _ = appState.windowKeepsOnTop
        } onChange: { [weak self] in
            self?.applyKeepOnTop()
            self?.updateActivationPolicy()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var layoutTier: TaskLayoutTier { taskViewController.layoutTier }

    /// Brings the window forward and makes TaskMenu active so it takes typing.
    func show() {
        window?.makeKeyAndOrderFront(nil)
        updateActivationPolicy()
        NSApp.activate(ignoringOtherApps: true)
    }

    /// The global shortcut: hides the window when it is in front and
    /// focused, otherwise brings it forward.
    func hide() {
        window?.orderOut(nil)
        updateActivationPolicy()
    }

    func toggleVisibility() {
        guard let window else { return }
        if window.isVisible, window.isKeyWindow, NSApp.isActive {
            hide()
        } else {
            show()
        }
    }

    /// TaskMenu is in the Dock and ⌘Tab only while the window is visible
    /// and not kept on top: a floating window is always reachable, so it
    /// stays menu-bar-only.
    private func updateActivationPolicy(windowIsClosing: Bool = false) {
        guard let activationPolicy else { return }
        let isShown = !windowIsClosing && window?.isVisible == true
        let policy: NSApplication.ActivationPolicy = isShown && !appState.windowKeepsOnTop ? .regular : .accessory
        guard policy != appliedPolicy else { return }
        appliedPolicy = policy
        activationPolicy.setActivationPolicy(policy)
    }

    private func applyKeepOnTop() {
        guard let panel = window as? NSPanel else { return }
        panel.isFloatingPanel = appState.windowKeepsOnTop
        panel.level = appState.windowKeepsOnTop ? .floating : .normal
    }
}

extension TaskWindowController {
    /// Where the window goes once it lands on a screen whose visible area is
    /// `visibleFrame`.
    static func frameAfterScreenChange(
        current: NSRect,
        preferredSize: NSSize,
        isMaximized: Bool,
        visibleFrame: NSRect
    ) -> NSRect {
        if isMaximized {
            return visibleFrame
        }
        let width = min(preferredSize.width, visibleFrame.width)
        let height = min(preferredSize.height, visibleFrame.height)
        // Keep the top-left corner where it landed, then pull the window
        // fully onto the screen.
        let top = min(max(current.maxY, visibleFrame.minY + height), visibleFrame.maxY)
        let x = min(max(current.minX, visibleFrame.minX), visibleFrame.maxX - width)
        return NSRect(x: x, y: top - height, width: width, height: height)
    }
}

extension TaskWindowController: NSWindowDelegate {
    /// macOS may resize a window on its way to another screen; put back
    /// the size the user chose, or fill the new screen when maximized.
    func windowDidChangeScreen(_ notification: Notification) {
        guard let window, let visibleFrame = window.screen?.visibleFrame else { return }
        let target = Self.frameAfterScreenChange(
            current: window.frame,
            preferredSize: preferredFrameSize,
            isMaximized: isMaximized,
            visibleFrame: visibleFrame
        )
        guard target != window.frame else { return }
        isApplyingScreenFrame = true
        window.setFrame(target, display: true)
        isApplyingScreenFrame = false
    }

    /// The green button or a title bar double-click: zooming to the screen's
    /// standard frame maximizes, zooming back restores the user's frame.
    func windowShouldZoom(_ window: NSWindow, toFrame newFrame: NSRect) -> Bool {
        let standard = window.screen?.visibleFrame ?? .zero
        isMaximized = abs(newFrame.width - standard.width) < 1 && abs(newFrame.height - standard.height) < 1
        return true
    }

    /// Only a drag by the user sets the size kept across screens.
    func windowDidEndLiveResize(_ notification: Notification) {
        guard let window, !isApplyingScreenFrame else { return }
        isMaximized = false
        preferredFrameSize = window.frame.size
    }

    func windowWillClose(_ notification: Notification) {
        updateActivationPolicy(windowIsClosing: true)
        onClose?()
    }
}
