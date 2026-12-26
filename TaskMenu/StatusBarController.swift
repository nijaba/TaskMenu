import AppKit

@MainActor
final class StatusBarController: NSObject {
    private let statusItem: NSStatusItem
    /// The border macOS keeps around a popover's content. With less room than
    /// this, it takes the popover off its icon.
    private static let popoverMargin: CGFloat = 13
    private static let popoverArrowHeight: CGFloat = 14
    private let popover: NSPopover
    private let contextMenu = NSMenu()
    private let menuPresentationRefreshTrigger: MenuPresentationRefreshTrigger
    private let appState: AppState
    private let appStateObserver = TaskMenuAppStateObserver()
    /// Lives for the process, like the controller itself; a `deinit` that
    /// removes it would need main-actor access the compiler will not grant.
    private var dayChangeObserver: (any NSObjectProtocol)?
    private var outsideClickMonitors: [Any] = []
    /// "…" > Open in Window.
    private let onOpenInWindow: () -> Void

    init(appState: AppState, onOpenInWindow: @escaping () -> Void = {}) {
        self.onOpenInWindow = onOpenInWindow
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        popover = NSPopover()
        menuPresentationRefreshTrigger = MenuPresentationRefreshTrigger(appState: appState)
        self.appState = appState
        super.init()

        configureStatusItem()
        configurePopover()
        configureContextMenu()
        updateStatusItemTitle()
        observeAppState()
        observeDayChanges()
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }

        let image = NSImage(named: "MenuBarIcon")
            ?? NSImage(systemSymbolName: "checklist", accessibilityDescription: "TaskMenu")
        image?.isTemplate = true

        button.image = image
        button.imageHugsTitle = true
        button.toolTip = "TaskMenu"
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    /// Re-renders the pending count whenever the state it depends on changes.
    /// The count itself is kept fresh by `AppState` (background sweep and
    /// periodic loop); this only draws it.
    private func observeAppState() {
        appStateObserver.observe { [appState] in
            _ = appState.menuBarPendingCount
        } onChange: { [weak self] in
            self?.updateStatusItemTitle()
        }
    }

    /// A "Scheduled today" count rolls over at midnight without waiting for the
    /// next periodic tick.
    private func observeDayChanges() {
        dayChangeObserver = NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.updateStatusItemTitle()
            }
        }
    }

    private func updateStatusItemTitle() {
        guard let button = statusItem.button else { return }
        let title = MenuBarCounterPresentation.title(forPendingCount: appState.menuBarPendingCount)
        MenuBarCounterPresentation.apply(title: title, to: button)
        statusItem.length = MenuBarCounterPresentation.statusItemLength(forTitle: title)
    }

    private func configurePopover() {
        popover.behavior = .transient
        popover.delegate = self
        taskViewController.resizeSurroundings = { [weak self] in self?.popoverSurroundings() }
        // Animated, the popover would trail behind the pointer.
        taskViewController.onResizingChanged = { [popover] isResizing in popover.animates = !isResizing }
        popover.contentViewController = taskViewController
    }

    /// The middle of the icon, and the room for the popover's content on its
    /// screen: less the popover's arrow and border.
    private func popoverSurroundings() -> (anchorX: CGFloat, screen: NSRect)? {
        guard let window = statusItem.button?.window, let screen = window.screen else { return nil }
        var room = screen.visibleFrame.insetBy(dx: Self.popoverMargin, dy: 0)
        room.origin.y += Self.popoverMargin
        room.size.height -= Self.popoverMargin + Self.popoverArrowHeight
        return (window.frame.midX, room)
    }

    /// For tests: the popover's window while it is open.
    var popoverWindow: NSWindow? { popover.isShown ? taskViewController.view.window : nil }

    /// Internal so tests can read what the popover shows.
    private(set) lazy var taskViewController = TaskPopoverViewController(
        appState: appState,
        onRequestClose: { [weak self] in
            self?.popover.performClose(nil)
            self?.stopOutsideClickMonitoring()
        },
        onOpenInWindow: { [weak self] in
            // The popover closes as the window takes over.
            self?.popover.performClose(nil)
            self?.stopOutsideClickMonitoring()
            self?.onOpenInWindow()
        }
    )

    private func configureContextMenu() {
        contextMenu.autoenablesItems = false

        let settingsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(openSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        contextMenu.addItem(settingsItem)

        contextMenu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Quit TaskMenu",
            action: #selector(quit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        contextMenu.addItem(quitItem)
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if StatusItemClickRouting.shouldShowContextMenu(
            eventType: event?.type,
            modifierFlags: event?.modifierFlags ?? []
        ) {
            showContextMenu(from: sender)
        } else {
            togglePopover(from: sender)
        }
    }

    private func togglePopover(from button: NSStatusBarButton) {
        if popover.isShown {
            closePopover()
        } else {
            presentPopover(from: button)
        }
    }

    private func presentPopover(from button: NSStatusBarButton) {
        taskViewController.fitToScreen()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        setStatusItemHighlighted(true)
        startOutsideClickMonitoring()
    }

    /// Idempotent: presents the popover if it is not already visible. Used by
    /// widget deep-link routing (see `TaskWidgetDeepLinkRouter`), where a
    /// second link arriving while the popover is already open must not
    /// toggle it closed. Reuses `presentPopover(from:)` — the same outside-
    /// click monitoring, highlighting, and `NSPopoverDelegate` behavior as a
    /// normal status-item click. The idempotency guard itself is
    /// `PopoverPresentationDecision.shouldPresent`, a pure predicate kept
    /// separate so it is unit-testable without a live status item.
    func showPopover() {
        guard PopoverPresentationDecision.shouldPresent(isPopoverAlreadyShown: popover.isShown),
              let button = statusItem.button
        else { return }
        presentPopover(from: button)
    }

    private func showContextMenu(from button: NSStatusBarButton) {
        closePopover()

        statusItem.menu = contextMenu
        button.performClick(nil)
        statusItem.menu = nil
    }

    private func startOutsideClickMonitoring() {
        stopOutsideClickMonitoring()

        let eventMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]

        if let localMonitor = NSEvent.addLocalMonitorForEvents(matching: eventMask, handler: { [weak self] event in
            MainActor.assumeIsolated {
                self?.closePopoverIfLocalClickIsOutside(event)
            }
            return event
        }) {
            outsideClickMonitors.append(localMonitor)
        }

        if let globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: eventMask, handler: { [weak self] _ in
            Task { @MainActor in
                self?.closePopoverFromOutsideClick()
            }
        }) {
            outsideClickMonitors.append(globalMonitor)
        }
    }

    private func stopOutsideClickMonitoring() {
        for monitor in outsideClickMonitors {
            NSEvent.removeMonitor(monitor)
        }
        outsideClickMonitors = []
    }

    private func closePopoverIfLocalClickIsOutside(_ event: NSEvent) {
        guard PopoverClickHandling.shouldClosePopover(
            eventWindow: event.window,
            popoverWindow: popover.contentViewController?.view.window,
            statusItemWindow: statusItem.button?.window
        ) else {
            return
        }

        closePopoverFromOutsideClick()
    }

    private func closePopoverFromOutsideClick() {
        guard popover.isShown else {
            stopOutsideClickMonitoring()
            setStatusItemHighlighted(false)
            return
        }

        closePopover()
    }

    /// Internal for tests.
    func closePopover() {
        popover.performClose(nil)
        stopOutsideClickMonitoring()
        setStatusItemHighlighted(false)
    }

    private func setStatusItemHighlighted(_ isHighlighted: Bool) {
        StatusItemHighlighting.apply(isHighlighted, to: statusItem.button)
    }

    @objc private func openSettings() {
        closePopover()
        NSApp.activate(ignoringOtherApps: true)
        NSApp.sendAction(#selector(TaskMenuAppDelegate.showSettingsWindow(_:)), to: NSApp.delegate, from: nil)
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }
}

extension StatusBarController: DeepLinkPopoverPresenting {}

extension StatusBarController: ReminderTaskPresenting {
    func presentForReminder() { showPopover() }

    func openTask(_ taskID: String, inList listID: String) async {
        await taskViewController.openTask(taskID, inList: listID)
    }
}

extension StatusBarController: NSPopoverDelegate {
    func popoverDidShow(_ notification: Notification) {
        setStatusItemHighlighted(true)
        menuPresentationRefreshTrigger.menuDidOpen()
    }

    /// A question left open would still be there, on an old task, when the
    /// popover opens again.
    func popoverWillClose(_ notification: Notification) {
        guard let window = taskViewController.view.window, let sheet = window.attachedSheet else { return }
        window.endSheet(sheet, returnCode: .cancel)
    }

    func popoverDidClose(_ notification: Notification) {
        stopOutsideClickMonitoring()
        setStatusItemHighlighted(false)
    }
}

@MainActor
final class MenuPresentationRefreshTrigger {
    private let refresh: @MainActor () async -> Void

    init(appState: AppState) {
        refresh = { [appState] in
            await appState.refreshForMenuPresentation()
        }
    }

    init(refresh: @escaping @MainActor () async -> Void) {
        self.refresh = refresh
    }

    @discardableResult
    func menuDidOpen() -> Task<Void, Never> {
        Task { @MainActor in
            await refresh()
        }
    }
}

/// The idempotency guard behind `StatusBarController.showPopover()`, pulled
/// out as a pure predicate for the same reason as `StatusItemClickRouting`/
/// `PopoverClickHandling` below: it is unit-testable without a live
/// `NSStatusItem`/`NSPopover`.
enum PopoverPresentationDecision {
    /// Whether calling `showPopover()` should actually present the popover.
    /// A popover already shown must never be toggled closed by a second call
    /// — that is what makes `showPopover()` idempotent rather than a toggle.
    static func shouldPresent(isPopoverAlreadyShown: Bool) -> Bool {
        !isPopoverAlreadyShown
    }
}

enum StatusItemClickRouting {
    /// Right-clicks and Control+left-clicks (the standard secondary-click
    /// equivalent) open the context menu; plain left-clicks toggle the popover.
    static func shouldShowContextMenu(
        eventType: NSEvent.EventType?,
        modifierFlags: NSEvent.ModifierFlags
    ) -> Bool {
        if eventType == .rightMouseUp { return true }
        return eventType == .leftMouseUp && modifierFlags.contains(.control)
    }
}

enum PopoverClickHandling {
    static func shouldClosePopover(
        eventWindow: NSWindow?,
        popoverWindow: NSWindow?,
        statusItemWindow: NSWindow?
    ) -> Bool {
        guard let eventWindow else { return true }
        if let popoverWindow, eventWindow === popoverWindow { return false }
        // The question before a delete is a sheet on the popover.
        if let popoverWindow, eventWindow.sheetParent === popoverWindow { return false }
        if let statusItemWindow, eventWindow === statusItemWindow { return false }
        return true
    }
}

@MainActor
enum StatusItemHighlighting {
    static func apply(_ isHighlighted: Bool, to button: NSButton?) {
        button?.highlight(isHighlighted)
    }
}

/// Renders the pending count next to the status item icon: title + image
/// when there is something to show, icon only otherwise. No animation —
/// nothing here should move, with or without Reduce Motion.
@MainActor
enum MenuBarCounterPresentation {
    /// nil when nothing should be shown (count <= 0).
    static func title(forPendingCount count: Int) -> String? {
        count > 0 ? String(count) : nil
    }

    static func apply(title: String?, to button: NSButton) {
        if let title {
            button.title = title
            button.imagePosition = .imageLeading
        } else {
            button.title = ""
            button.imagePosition = .imageOnly
        }
    }

    static func statusItemLength(forTitle title: String?) -> CGFloat {
        title == nil ? NSStatusItem.squareLength : NSStatusItem.variableLength
    }
}
