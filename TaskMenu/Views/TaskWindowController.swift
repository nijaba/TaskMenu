import AppKit

/// The opt-in resizable task window, opened from the popover's "…" >
/// Open in Window or the global shortcut. A panel so it can float above
/// other apps without the app needing a Dock icon; it follows to every Space
/// except other apps' full-screen ones, steps behind another app's
/// maximized window while that app is in front,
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

    /// How often, and how many times, to check that the window reached a new Space.
    private static let spaceJoinCheckInterval: Duration = .milliseconds(20)
    private static let spaceJoinChecks = 15

    private let appState: AppState
    private let taskViewController: TaskPopoverViewController
    private let appStateObserver = TaskMenuAppStateObserver()
    /// nil in `--testing-window`, which is a regular app throughout.
    private let activationPolicy: (any ActivationPolicyControlling)?
    /// nil in tests that don't exercise it: the window then always floats
    /// while Keep on Top is on.
    private let frontWindowProvider: (any FrontAppWindowProviding)?
    private var isObservingFrontWindow = false
    /// Keep on Top is on, but another app in front has a maximized window
    /// on this window's screen, so the window waits behind it at normal level.
    private(set) var isBehindMaximizedWindow = false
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
    /// Whether macOS shows the window on the current Space. Replaced in tests.
    var isOnActiveSpace: (NSWindow) -> Bool = { $0.isOnActiveSpace }
    private var spaceJoinTask: Task<Void, Never>?

    /// `frameAutosaveName` nil keeps the frame out of user defaults
    /// (`--testing-window`, tests). `contentSize` overrides a remembered frame.
    init(
        appState: AppState,
        frameAutosaveName: String? = TaskWindowController.defaultFrameAutosaveName,
        contentSize: NSSize? = nil,
        activationPolicy: (any ActivationPolicyControlling)? = nil,
        frontWindowProvider: (any FrontAppWindowProviding)? = nil
    ) {
        self.appState = appState
        self.activationPolicy = activationPolicy
        self.frontWindowProvider = frontWindowProvider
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
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(activeSpaceDidChange),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )
        appStateObserver.observe { [appState] in
            _ = appState.windowKeepsOnTop
        } onChange: { [weak self] in
            self?.applyKeepOnTop()
            self?.updateActivationPolicy()
            self?.updateFrontWindowObservation()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var layoutTier: TaskLayoutTier { taskViewController.layoutTier }

    /// Brings the window forward and makes TaskMenu active so it takes typing.
    func show() {
        // Comes to the current Space, wherever it was last.
        joinActiveSpace()
        window?.makeKeyAndOrderFront(nil)
        updateActivationPolicy()
        NSApp.activate(ignoringOtherApps: true)
        updateFrontWindowObservation()
    }

    var isShown: Bool { window?.isVisible == true }

    /// Shown, and not wholly covered, on another Space or behind the lock screen.
    var isOnScreen: Bool { isShown && window?.occlusionState.contains(.visible) == true }

    /// The global shortcut: hides the window when it is in front and
    /// focused, otherwise brings it forward.
    func hide() {
        window?.orderOut(nil)
        updateActivationPolicy()
        updateFrontWindowObservation()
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
        let floats = appState.windowKeepsOnTop && !isBehindMaximizedWindow
        panel.isFloatingPanel = floats
        panel.level = floats ? .floating : .normal
        applySpaces()
    }

    /// While Spaces slide, macOS draws a window that is on every Space over
    /// all others, whatever its level. So the window is on every Space only
    /// while it floats over them anyway; otherwise it is on one, and
    /// `activeSpaceDidChange` brings it along after each switch. That goes for
    /// a focused window too: macOS focuses an app on the new Space instead.
    private func applySpaces() {
        spaceJoinTask?.cancel()
        spaceJoinTask = nil
        setOnEverySpace(window?.level == .floating)
    }

    /// Never another app's full-screen Space: `.fullScreenAuxiliary` would
    /// put the window over full-screen apps, and without `.fullScreenNone` a
    /// window first shown while the app is menu-bar-only still lands there,
    /// in front.
    private func setOnEverySpace(_ isOnEverySpace: Bool) {
        window?.collectionBehavior = isOnEverySpace ? [.canJoinAllSpaces, .fullScreenNone] : [.fullScreenNone]
    }

    /// Sent once the slide is over.
    @objc private func activeSpaceDidChange() {
        guard let window, window.isVisible, window.level != .floating,
              !isOnActiveSpace(window)
        else { return }
        joinActiveSpace()
    }

    /// Being on every Space for a moment brings the window to the current one
    /// without changing which windows cover it.
    private func joinActiveSpace() {
        spaceJoinTask?.cancel()
        setOnEverySpace(true)
        spaceJoinTask = Task { [weak self] in
            // The window server takes a moment. It never joins another app's
            // full-screen Space, so don't wait forever.
            for _ in 0..<Self.spaceJoinChecks {
                try? await Task.sleep(for: Self.spaceJoinCheckInterval)
                guard !Task.isCancelled, let self, let window = self.window else { return }
                if self.isOnActiveSpace(window) { break }
            }
            self?.applySpaces()
        }
    }

    /// Watches the app in front only while the window is up and kept on top.
    private func updateFrontWindowObservation(windowIsClosing: Bool = false) {
        guard let frontWindowProvider else { return }
        let shouldObserve = !windowIsClosing && appState.windowKeepsOnTop && window?.isVisible == true
        if shouldObserve, !isObservingFrontWindow {
            isObservingFrontWindow = true
            frontWindowProvider.startObserving { [weak self] in
                self?.refreshFrontWindowState()
            }
        } else if !shouldObserve, isObservingFrontWindow {
            isObservingFrontWindow = false
            frontWindowProvider.stopObserving()
        }
        refreshFrontWindowState()
    }

    /// Steps behind another app's maximized window, and floats again once
    /// that window is gone, smaller, on another screen, or no longer in front.
    func refreshFrontWindowState() {
        guard let window else { return }
        let isBehind: Bool
        if isObservingFrontWindow, let visibleFrame = window.screen?.visibleFrame {
            isBehind = Self.frontWindowFillsScreen(
                frontWindowProvider?.frontAppWindowFrame(),
                visibleFrame: visibleFrame
            )
        } else {
            isBehind = false
        }
        guard isBehind != isBehindMaximizedWindow else { return }
        isBehindMaximizedWindow = isBehind
        applyKeepOnTop()
        guard window.isVisible else { return }
        if isBehind {
            window.orderBack(nil)
        } else {
            window.orderFrontRegardless()
        }
    }
}

extension TaskWindowController {
    /// Share of the screen's visible area a window must cover to count as
    /// maximized; below 1 so the gaps macOS leaves around tiled ("Fill")
    /// windows still count, well above a half-screen tile.
    static let maximizedCoverage: CGFloat = 0.9

    /// Whether `frontWindow` covers (nearly) all of the screen whose visible
    /// area is `visibleFrame`.
    static func frontWindowFillsScreen(_ frontWindow: NSRect?, visibleFrame: NSRect) -> Bool {
        guard let frontWindow, visibleFrame.width > 0, visibleFrame.height > 0 else { return false }
        let overlap = frontWindow.intersection(visibleFrame)
        guard !overlap.isNull else { return false }
        return overlap.width * overlap.height >= maximizedCoverage * visibleFrame.width * visibleFrame.height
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

extension TaskWindowController: ReminderTaskPresenting {
    func presentForReminder() { show() }

    func openTask(_ taskID: String, inList listID: String) async {
        await taskViewController.openTask(taskID, inList: listID)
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
        updateFrontWindowObservation(windowIsClosing: true)
        onClose?()
    }
}
