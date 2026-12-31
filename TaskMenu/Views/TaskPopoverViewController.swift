import AppKit

/// Where the task UI is shown: the fixed-size menu bar popover (and the
/// `--testing-window` stand-in for it), or the resizable window.
enum TaskContentHost: Equatable {
    case popover
    case window
}

@MainActor
final class TaskPopoverViewController: NSViewController {
    private enum Mode: Equatable {
        case initialLoading
        case signedOut
        case disconnecting
        /// `isDemo` and `isSideBySide` are part of the mode so toggling either
        /// re-renders (the banner, or the number of panes and the width).
        /// `window` is the pane layout of the resizable window, or of a
        /// popover that shows panes (nil in one with the usual one or two lists).
        case signedIn(isDemo: Bool, isSideBySide: Bool, window: WindowPanesMode?)
    }

    /// What the resizable window, or a popover with panes, shows. Only the
    /// layout's shape is part of it, not its shares, so dragging a divider
    /// never rebuilds the panes.
    enum WindowPanesMode: Equatable {
        /// One list, the editor sliding over it: tiny, or too small for the
        /// layout (which comes back once the window is big enough again).
        case single(TaskListPaneID)
        case panes(WindowPaneNode)
    }

    private let appState: AppState
    private let onRequestClose: () -> Void
    private let onContentSizeChanged: (NSSize) -> Void
    private let host: TaskContentHost
    private let onOpenInWindow: (() -> Void)?
    private let clearsWindowBackground: Bool
    /// The popover draws the app's questions, and the window its own, so a
    /// question shows only where it was asked.
    private(set) lazy var alerts = host == .popover ? appState.alerts : AlertService()
    private let backgroundView = AlertHostView()
    private let opaqueBackgroundView = NSBox()
    private let rootStack = NSStackView()
    private var widthConstraint: NSLayoutConstraint?
    private var currentMode: Mode?
    /// The second list while the popover shows one: it keeps what is typed in
    /// its add field until it comes back.
    private var hiddenSecondList: TaskListAppKitViewController?
    /// The panes the popover has no room for, in the order they went.
    private var hiddenPaneIDs: [TaskListPaneID] = []
    /// Their lists, which keep what is typed in their add fields.
    private var hiddenPaneLists: [TaskListAppKitViewController] = []
    private var signedInContentHeightConstraint: NSLayoutConstraint?
    private var errorSeparator: NSView?
    private var errorStrip: NSView?
    private var syncSeparator: NSView?
    private var syncStrip: NSView?
    private var isReviewingConflicts = false
    private var isOnScreen = false
    /// What the question about another account's edits was asked for.
    private var otherAccountQuestion: (alertID: AlertService.ID, edits: OtherAccountEdits)?
    /// Asks what to do with one conflict: true for Keep Mine (or Try Again),
    /// false for Keep Google's (or Discard), nil for Later. Tests answer
    /// here, because an `NSAlert` would wait for a click.
    var askAboutConflict: @MainActor (PendingEditPresentation.ConflictAlert) -> Bool? =
        TaskPopoverViewController.runConflictAlert
    /// Asks a new device's one question about the settings sync: whether to
    /// turn it on. Tests answer here too.
    var askAboutSettingsSync: @MainActor (SettingsSyncPresentation.Offer) -> Bool = SettingsSyncAlerts.ask
    /// Asks which of two views with one name to keep; nil for Later.
    var askAboutViewClash: @MainActor (SettingsSyncPresentation.ClashQuestion) -> SettingsSyncViewClash.Choice? =
        SettingsSyncAlerts.ask
    /// The popover and the window are both this class: only one may ask.
    private static var isAskingAboutSettingsSync = false
    private var signInButton: NSButton?
    private var signInErrorLabel: NSTextField?
    private let appStateObserver = TaskMenuAppStateObserver()
    private let textScaleObserver = TaskMenuAppStateObserver()
    private let activePaneObserver = TaskMenuAppStateObserver()
    private var mouseDownMonitor: Any?
    private var resizeHandles: [PopoverResizeHandle] = []
    /// While an edge is dragged: how it began, and the size so far.
    private var resizeStart: PopoverResizing.Start?
    private var resizedSize: NSSize?
    /// The middle of the menu bar icon and the part of its screen a popover
    /// may cover. nil outside the menu bar (`--testing-window`), where the
    /// window's own middle and screen are used.
    var resizeSurroundings: () -> (anchorX: CGFloat, screen: NSRect)? = { nil }
    /// Called with true when an edge drag begins and false when it ends.
    var onResizingChanged: (Bool) -> Void = { _ in }

    init(
        appState: AppState,
        host: TaskContentHost = .popover,
        onRequestClose: @escaping () -> Void,
        onContentSizeChanged: @escaping (NSSize) -> Void = { _ in },
        onOpenInWindow: (() -> Void)? = nil,
        clearsWindowBackground: Bool = true
    ) {
        self.appState = appState
        self.host = host
        self.onOpenInWindow = onOpenInWindow
        self.onRequestClose = onRequestClose
        self.onContentSizeChanged = onContentSizeChanged
        self.clearsWindowBackground = clearsWindowBackground
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        backgroundView.material = .popover
        backgroundView.blendingMode = .behindWindow
        backgroundView.state = .active
        // The popover sizes itself from the width constraint below; the
        // window sizes the view, which follows through autoresizing.
        backgroundView.translatesAutoresizingMaskIntoConstraints = host == .popover
            ? false
            : true
        backgroundView.autoresizingMask = [.width, .height]
        view = backgroundView

        // A native color keeps light/dark appearance changes automatic. This
        // surface covers the visual effect without rebuilding task editors.
        opaqueBackgroundView.boxType = .custom
        opaqueBackgroundView.borderWidth = 0
        opaqueBackgroundView.titlePosition = .noTitle
        opaqueBackgroundView.cornerRadius = 0
        opaqueBackgroundView.fillColor = .windowBackgroundColor
        opaqueBackgroundView.translatesAutoresizingMaskIntoConstraints = false
        backgroundView.addSubview(opaqueBackgroundView)
        TaskMenuAppKit.pin(opaqueBackgroundView, to: backgroundView)

        rootStack.orientation = .vertical
        rootStack.alignment = .width
        rootStack.spacing = 0
        backgroundView.addSubview(rootStack)
        TaskMenuAppKit.pin(rootStack, to: backgroundView)
        guard host == .popover else {
            // In the window the pane row takes whatever height the strips leave.
            rootStack.distribution = .fill
            return
        }
        let widthConstraint = backgroundView.widthAnchor.constraint(equalToConstant: TaskMenuMetrics.popoverWidth)
        widthConstraint.isActive = true
        self.widthConstraint = widthConstraint
        addResizeHandles()
    }

    // MARK: - Resizing

    private func addResizeHandles() {
        resizeHandles = PopoverResizeHandle.addAll(to: backgroundView)
        for handle in resizeHandles {
            handle.onBegin = { [weak self] in self?.beginResizing(at: $0) }
            handle.onDrag = { [weak self, edge = handle.edge] in self?.resize(edge, to: $0) }
            handle.onEnd = { [weak self] in self?.endResizing() }
            handle.isPinned = { [weak self, edge = handle.edge] in self?.isPinned(edge) ?? false }
        }
    }

    private func isPinned(_ edge: PopoverResizing.Edge) -> Bool {
        guard let window = view.window, let surroundings = resizeSurroundings() else { return false }
        let frame = window.convertToScreen(view.convert(view.bounds, to: nil))
        return PopoverResizing.isPinned(edge, frame: frame, anchorX: surroundings.anchorX)
    }

    private func beginResizing(at pointer: NSPoint) {
        guard let mode = currentMode, case .signedIn = mode, let window = view.window else { return }
        var frame = window.convertToScreen(view.convert(view.bounds, to: nil))
        // The demo banner's hairline makes the view a little taller than the
        // size it was given. Starting from that, it would grow with every drag.
        let height = signedInSize(for: mode).height
        frame.origin.y = frame.maxY - height
        frame.size.height = height
        let surroundings = resizeSurroundings()
        resizeStart = PopoverResizing.Start(
            frame: frame,
            pointer: pointer,
            anchorX: surroundings?.anchorX ?? frame.midX,
            screen: surroundings?.screen ?? window.screen?.visibleFrame ?? frame
        )
        onResizingChanged(true)
    }

    private func resize(_ edge: PopoverResizing.Edge, to pointer: NSPoint) {
        guard let resizeStart, let mode = currentMode, case .signedIn = mode else { return }
        resizedSize = PopoverResizing.size(
            dragging: edge,
            from: resizeStart,
            to: pointer,
            minimum: minimumSize(for: mode)
        )
        // Panes come and go with the room.
        if currentMode != desiredMode {
            renderIfNeeded()
        } else {
            applyContentSize()
        }
    }

    private func endResizing() {
        guard resizeStart != nil else { return }
        if let resizedSize, case let .signedIn(_, isSideBySide, panes) = currentMode {
            if case .panes? = panes {
                appState.setPopoverPanesSize(resizedSize)
            } else {
                appState.setPopoverSize(resizedSize, sideBySide: isSideBySide)
            }
        }
        resizeStart = nil
        resizedSize = nil
        onResizingChanged(false)
    }

    /// Before the popover opens, which may be on another screen than last time.
    func fitToScreen() {
        guard isViewLoaded else { return }
        if appState.popoverShowsPanes {
            // The panes may fit this screen and not the last one.
            renderIfNeeded()
        } else {
            applyContentSize()
        }
    }

    private func minimumSize(for mode: Mode) -> NSSize {
        guard case let .signedIn(_, isSideBySide, _) = mode else {
            return TaskMenuMetrics.minimumPopoverSize(sideBySide: false)
        }
        return TaskMenuMetrics.minimumPopoverSize(sideBySide: isSideBySide)
    }

    /// With panes: the dragged size, no bigger than the screen, whether or
    /// not every pane fits in it. Until one is dragged, what the panes need,
    /// starting at the size of the popover they replace.
    private func popoverPanesSize() -> NSSize {
        let usual = TaskMenuMetrics.minimumPopoverSize(sideBySide: false)
        let size: NSSize
        if let dragged = resizedSize ?? appState.popoverPanesSize {
            size = dragged
        } else {
            let replaced = appState.popoverSize(sideBySide: appState.sideBySideListsEnabled)
            let needed = TaskMenuMetrics.minimumPopoverSize(panes: appState.windowPaneLayout)
            size = NSSize(
                width: max(replaced?.width ?? 0, needed.width),
                height: max(replaced?.height ?? 0, needed.height)
            )
        }
        return PopoverResizing.clamped(size, minimum: usual, maximum: resizeSurroundings()?.screen.size)
    }

    /// The dragged size, no bigger than the screen; the usual one until then.
    private func signedInSize(for mode: Mode) -> NSSize {
        if case .signedIn(_, _, .some(.panes)) = mode { return popoverPanesSize() }
        let minimum = minimumSize(for: mode)
        var stored: NSSize?
        if case let .signedIn(_, isSideBySide, _) = mode {
            stored = appState.popoverSize(sideBySide: isSideBySide)
        }
        return PopoverResizing.clamped(
            resizedSize ?? stored ?? minimum,
            minimum: minimum,
            maximum: resizeSurroundings()?.screen.size
        )
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        guard host == .window else { return }
        let tier = TaskLayoutTier.tier(for: view.bounds.size, previous: layoutTier)
        let tierChanged = tier != layoutTier
        layoutTier = tier
        // A size that no longer fits the panes (or fits them again) rebuilds.
        let modeChanged = currentMode != desiredMode
        guard tierChanged || modeChanged else { return }
        // Not during this layout pass: the change hides and shows views, and
        // may rebuild the panes.
        DispatchQueue.main.async { [weak self] in
            self?.applyLayoutTier()
        }
    }

    private func applyLayoutTier() {
        renderIfNeeded()
        listControllers.forEach {
            $0.isTiny = layoutTier.isTiny
            if !isShowingWindowPanes {
                $0.notesPreviewLineLimit = layoutTier.notesPreviewLines
            }
            $0.textScale = textScale
        }
    }

    /// A popover this wide with one list shows the open task beside it. (The
    /// window has its editor pane for that.) Crossing the limit takes the
    /// open editor along; one that is sliding follows once it has settled.
    private func applyEditorBeside(popoverWidth: CGFloat) {
        guard host == .popover else { return }
        let lists = listControllers
        for list in lists where list.canMoveEditor {
            let slack = list.showsEditorBeside ? TaskLayoutTier.hysteresis : 0
            list.showsEditorBeside = lists.count == 1 && !isShowingWindowPanes
                && popoverWidth >= TaskLayoutTier.wideMinimumWidth - slack
        }
    }

    private var listControllers: [TaskListAppKitViewController] {
        children.compactMap { $0 as? TaskListAppKitViewController }
    }

    /// The window's editor pane, while its layout is shown.
    private var editorPaneController: WindowEditorPaneViewController? {
        children.lazy.compactMap { $0 as? WindowEditorPaneViewController }.first
    }

    private var isShowingWindowPanes: Bool {
        if case .signedIn(_, _, .some(.panes)) = currentMode { return true }
        return false
    }

    /// Pane hosts of the shown layout, by pane id.
    private var paneLeafViews: [TaskListPaneID: WindowPaneLeafView] = [:]

    /// The window's current layout tier; always compact in the popover.
    private(set) var layoutTier: TaskLayoutTier = .compact

    override func viewDidLoad() {
        super.viewDidLoad()
        renderIfNeeded(force: true)
        observeAppState()
        alerts.onChange = { [weak self] in
            self?.renderAlert()
            // After the answer, or once another question is out of the way.
            Task { self?.askAboutOtherAccountEdits() }
        }
        renderAlert()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        isOnScreen = true
        askAboutOtherAccountEdits()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if clearsWindowBackground {
            MenuBarWindowChrome.applyLiquidGlassSupport(to: view.window)
        }
        installPaneClickMonitor()
        askAboutSettingsSyncIfNeeded()
    }

    /// A question does not outlive the popover it was asked in; dropping it
    /// opens or deletes nothing.
    override func viewDidDisappear() {
        super.viewDidDisappear()
        isOnScreen = false
        alerts.dismissCurrent()
        if let mouseDownMonitor {
            NSEvent.removeMonitor(mouseDownMonitor)
            self.mouseDownMonitor = nil
        }
    }

    /// A click in a list pane makes it the one the editor pane follows.
    private func installPaneClickMonitor() {
        guard mouseDownMonitor == nil else { return }
        mouseDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, event.window === self.view.window, alerts.current == nil else { return event }
            for (id, leafView) in self.paneLeafViews {
                let point = leafView.convert(event.locationInWindow, from: nil)
                if leafView.bounds.contains(point), self.appState.windowPaneLayout.leaf(id)?.role == .list {
                    self.appState.activateWindowListPane(id)
                    break
                }
            }
            return event
        }
    }

    /// Unlike the others this question comes back each time the popover opens
    /// until it is answered: a sign-in waits for it.
    private func askAboutOtherAccountEdits() {
        if alerts.current == nil { otherAccountQuestion = nil }
        let edits = appState.otherAccountEdits
        if let asked = otherAccountQuestion, asked.edits != edits {
            otherAccountQuestion = nil
            alerts.dismiss(asked.alertID)
        }
        guard isOnScreen, otherAccountQuestion == nil, let edits else { return }
        let alertID = alerts.present(PendingEditPresentation.otherAccountAlert(for: edits)) { [appState] button in
            appState.resolveOtherAccountEdits(deleting: button.role == .destructive)
        }
        otherAccountQuestion = alertID.map { ($0, edits) }
    }

    /// Over everything in the popover, so both panes, the task editor and the
    /// demo banner are blocked until the question is answered.
    private func renderAlert() {
        backgroundView.show(alerts.current) { [alerts] button in
            alerts.answer(button)
        }
    }

    private var desiredMode: Mode {
        if appState.isDisconnecting {
            return .disconnecting
        } else if appState.isShowingInitialTaskLoad {
            return .initialLoading
        } else if !appState.isSignedIn {
            return .signedOut
        } else {
            guard host == .window || appState.popoverShowsPanes else {
                return .signedIn(isDemo: appState.isDemoMode, isSideBySide: appState.sideBySideListsEnabled, window: nil)
            }
            return .signedIn(isDemo: appState.isDemoMode, isSideBySide: false, window: windowPanesMode())
        }
    }

    private func renderIfNeeded(force: Bool = false) {
        opaqueBackgroundView.isHidden = !appState.reduceTransparency
        let mode = desiredMode
        if force || currentMode != mode {
            // What it asked about (a list, a task's link) is going away.
            if currentMode != nil { alerts.dismissCurrent() }
            render(mode)
        } else {
            updateSignedOutState()
            updateErrorStrip()
        }
        // The window's size is the user's; only the popover follows the mode.
        guard host == .popover else { return }
        applyContentSize()
    }

    private func applyContentSize() {
        guard let currentMode else { return }
        let contentSize = contentSize(for: currentMode)
        signedInContentHeightConstraint?.constant = signedInContentHeight()
        // The popover animates to the new preferred size; the testing window
        // follows through `onContentSizeChanged`.
        widthConstraint?.constant = contentSize.width
        preferredContentSize = contentSize
        applyEditorBeside(popoverWidth: contentSize.width)
        onContentSizeChanged(contentSize)
    }

    private func render(_ mode: Mode) {
        let staysInPanes = keepsPanes(for: mode)
        // The dragged size belongs to the mode that goes away. Panes that
        // come and go with the size don't end the drag.
        if !staysInPanes { endResizing() }
        hiddenPaneIDs = panesToHide()
        // The panes are rebuilt: keep what was typed in their editors.
        editorPaneController?.saveIfEdited()
        let keptEditorPane = staysInPanes ? editorPaneController : nil
        let keptLists = listsToKeep(for: mode)
        listControllers.filter { !keptLists.contains($0) }.forEach { $0.saveOpenEditors() }
        currentMode = mode
        if case .signedIn = mode {
            resizeHandles.forEach { $0.isHidden = false }
        } else {
            resizeHandles.forEach { $0.isHidden = true }
        }
        // A list that stays may hold it itself.
        signedInContentHeightConstraint?.isActive = false
        signedInContentHeightConstraint = nil
        signInButton = nil
        signInErrorLabel = nil
        // The stack is emptied below; forget its strips so `updateErrorStrip`
        // does not ask the stack to remove them a second time, which
        // NSStackView raises on.
        errorStrip = nil
        errorSeparator = nil
        syncStrip = nil
        syncSeparator = nil
        hiddenSecondList = nil
        hiddenPaneLists = []
        children.forEach { child in
            child.view.removeFromSuperview()
            child.removeFromParent()
        }
        rootStack.arrangedSubviews.forEach { view in
            rootStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        switch mode {
        case .initialLoading:
            rootStack.addArrangedSubview(loadingView("Loading tasks…"))
        case .disconnecting:
            rootStack.addArrangedSubview(loadingView("Disconnecting…"))
        case .signedOut:
            rootStack.addArrangedSubview(signInView())
        case let .signedIn(isDemo, isSideBySide, windowMode):
            // The banner and the error strip live in the root stack, so they
            // span the full width above and below the pane row.
            if isDemo {
                rootStack.addArrangedSubview(demoBanner())
                rootStack.addArrangedSubview(TaskMenuAppKit.separator())
            }
            paneLeafViews = [:]
            let paneRow: NSView
            switch windowMode {
            case let .single(paneID)?:
                let controller = makeListController(for: appState.listPane(for: paneID))
                addChild(controller)
                paneRow = controller.view
            case .some(.panes):
                paneRow = makeWindowPanes(keeping: keptLists, editorPane: keptEditorPane)
            case nil:
                let panes = isSideBySide ? [appState.primaryPane, appState.secondaryPane] : [appState.primaryPane]
                let controllers = panes.map { pane in
                    keptLists.first { $0.paneID == pane.id } ?? makeListController(for: pane)
                }
                hiddenSecondList = keptLists.first { !controllers.contains($0) }
                controllers.forEach(addChild)
                paneRow = makePaneRow(controllers.map(\.view))
            }
            rootStack.addArrangedSubview(paneRow)
            // The stack's `.width` alignment only stretches at its low
            // hugging priority, so a pane would shrink to a filling editor's
            // narrower fitting width; pin the row to the full width instead.
            paneRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true
            if host == .popover {
                let heightConstraint = paneRow.heightAnchor.constraint(equalToConstant: signedInContentHeight())
                heightConstraint.isActive = true
                signedInContentHeightConstraint = heightConstraint
            } else {
                paneRow.setContentHuggingPriority(.init(1), for: .vertical)
                paneRow.setContentCompressionResistancePriority(.init(1), for: .vertical)
            }
            updateErrorStrip()
        }
    }

    /// Between one list and two, the lists stay as they are, with their open
    /// editor and what is typed in their add field. Anything else, such as
    /// signing out, makes new ones.
    private func listsToKeep(for mode: Mode) -> [TaskListAppKitViewController] {
        if keepsPanes(for: mode) {
            let shown = shownPaneLayout.listLeaves.map(\.paneID)
            let all = appState.windowPaneLayout.listLeaves.map(\.paneID)
            return (listControllers + hiddenPaneLists).filter { list in
                shown.contains(list.paneID) || (all.contains(list.paneID) && list.putAway())
            }
        }
        guard case let .signedIn(wasDemo, wasSideBySide, nil) = currentMode,
              case let .signedIn(isDemo, isSideBySide, nil) = mode,
              wasDemo == isDemo, wasSideBySide != isSideBySide
        else { return [] }
        if isSideBySide {
            return listControllers + [hiddenSecondList].compactMap { $0 }
        }
        return listControllers.filter { $0.paneID == .primary || $0.putAway() }
    }

    /// From one arrangement of the popover's panes to another: those in both
    /// stay as they are.
    private func keepsPanes(for mode: Mode) -> Bool {
        guard host == .popover,
              case let .signedIn(wasDemo, _, .some(.panes)) = currentMode,
              case let .signedIn(isDemo, _, .some(.panes)) = mode
        else { return false }
        return wasDemo == isDemo
    }

    private func makeListController(for pane: TaskListPane) -> TaskListAppKitViewController {
        let controller = TaskListAppKitViewController(
            appState: appState,
            pane: pane,
            onOpenSettings: { [weak self] in
                self?.openSettings()
            },
            onRequestClose: { [weak self] in
                self?.onRequestClose()
            }
        )
        controller.alerts = alerts
        controller.textScale = textScale
        switch host {
        case .popover:
            controller.onOpenInWindow = onOpenInWindow
            // Panes come from the "…" menu instead, as in the window.
            controller.showsLayoutButton = !appState.popoverShowsPanes
            controller.paneMenuItems = { [weak self] in
                guard let self else { return [] }
                return [showPanesItem()]
            }
            controller.onListWidthChange = { [weak self, weak controller] width in
                // Panes report their own widths.
                guard let self, !isShowingWindowPanes else { return }
                controller?.notesPreviewLineLimit = Self.notesPreviewLines(forPopoverListWidth: width)
            }
            controller.onPageSettled = { [weak self] in
                guard let self else { return }
                applyEditorBeside(popoverWidth: preferredContentSize.width)
            }
        case .window:
            controller.isInResizableWindow = true
            controller.showsLayoutButton = false
            controller.isTiny = layoutTier.isTiny
            controller.notesPreviewLineLimit = layoutTier.notesPreviewLines
            if pane.id == appState.windowPaneLayout.listLeaves.first?.paneID {
                controller.initialSelectionCount = TaskMenuApp.initialSelectionCount(arguments: CommandLine.arguments)
            }
        }
        return controller
    }

    // MARK: - Window Panes

    private func windowPanesMode() -> WindowPanesMode {
        let layout = appState.windowPaneLayout
        if host == .popover {
            return .panes(Self.shape(of: layout.hiding(panesToHide()).root))
        }
        guard !layoutTier.isTiny, layoutFits(layout) else {
            let active = appState.activeWindowListPaneID
            return .single(layout.leaf(active)?.role == .list ? active : layout.listLeaves.first?.paneID ?? .primary)
        }
        return .panes(Self.shape(of: layout.root))
    }

    /// The panes' room: the window less the demo banner and the strips under
    /// the list, roughly. Once the panes show they stay until the window is
    /// 16 pt under their minimum, so a size on the edge does not flip back
    /// and forth.
    private func layoutFits(_ layout: WindowPaneLayout) -> Bool {
        let slack: CGFloat = isShowingWindowPanes ? TaskLayoutTier.hysteresis : 0
        let reserved: CGFloat = (appState.isDemoMode ? 34 : 0) + 30
        let size = view.bounds.size
        return layout.fits(WindowPaneSize(
            width: Double(size.width + slack),
            height: Double(size.height - reserved + slack)
        ))
    }

    /// The panes that don't fit in the popover's size. They come back once
    /// there is room.
    private func panesToHide() -> [TaskListPaneID] {
        guard host == .popover, appState.popoverShowsPanes else { return [] }
        let size = popoverPanesSize()
        return appState.windowPaneLayout.panesToHide(
            in: WindowPaneSize(
                width: Double(size.width),
                height: Double(size.height - TaskMenuMetrics.stripsHeight)
            ),
            keeping: appState.activeWindowListPaneID,
            alreadyHidden: hiddenPaneIDs
        )
    }

    /// The layout less the panes the popover has no room for.
    private var shownPaneLayout: WindowPaneLayout {
        appState.windowPaneLayout.hiding(hiddenPaneIDs)
    }

    /// Runs a pane command. A dragged popover grows if the panes it shows,
    /// a new one included, no longer fit.
    private func changePanes(_ change: () -> Void) {
        let before = appState.windowPaneLayout
        change()
        let layout = appState.windowPaneLayout
        guard host == .popover, isShowingWindowPanes, layout != before, appState.popoverPanesSize != nil else { return }
        var hidden = hiddenPaneIDs
        while !hidden.isEmpty, layout.hiding(hidden).listLeaves.isEmpty { hidden.removeLast() }
        let size = popoverPanesSize()
        let needed = TaskMenuMetrics.minimumPopoverSize(panes: layout.hiding(hidden))
        guard needed.width > size.width || needed.height > size.height else { return }
        appState.setPopoverPanesSize(CGSize(
            width: max(size.width, needed.width),
            height: max(size.height, needed.height)
        ))
    }

    /// The layout without its shares.
    private static func shape(of node: WindowPaneNode) -> WindowPaneNode {
        guard case let .split(split) = node else { return node }
        return .split(WindowPaneSplit(axis: split.axis, children: split.children.map(shape(of:)), fractions: []))
    }

    /// Builds the layout: a split view per split, a list controller or the
    /// editor pane per leaf.
    /// `lists` and `keptEditorPane` are used where they still have a pane.
    private func makeWindowPanes(
        keeping lists: [TaskListAppKitViewController],
        editorPane keptEditorPane: WindowEditorPaneViewController?
    ) -> NSView {
        let layout = shownPaneLayout
        var editorPane: WindowEditorPaneViewController?
        if let editorLeaf = layout.editorLeaf {
            let editor = keptEditorPane ?? WindowEditorPaneViewController(appState: appState)
            editor.textScale = textScale
            editor.paneMenuItems = { [weak self] in
                self?.paneMenuItems(for: editorLeaf.paneID) ?? []
            }
            addChild(editor)
            editorPane = editor
        }
        let root = makePaneNode(layout.root, path: [], editorPane: editorPane, keeping: lists)
        hiddenPaneLists = lists.filter { list in !children.contains(list) }
        handSelectionToEditorPane(isNew: editorPane !== keptEditorPane)
        root.autoresizingMask = [.width, .height]
        root.translatesAutoresizingMaskIntoConstraints = true
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.identifier = NSUserInterfaceItemIdentifier("windowPanes")
        container.addSubview(root)
        root.frame = container.bounds
        updateActivePaneMarker()
        return container
    }

    private func makePaneNode(
        _ node: WindowPaneNode,
        path: [Int],
        editorPane: WindowEditorPaneViewController?,
        keeping lists: [TaskListAppKitViewController]
    ) -> NSView {
        switch node {
        case let .leaf(leaf):
            let content: NSView
            switch leaf.role {
            case .editor:
                guard let editorPane else { return NSView() }
                editorPane.onBeginPaneDrag = { [weak self, weak editorPane] event in
                    guard let self, let view = editorPane?.view else { return }
                    self.beginPaneDrag(leaf.paneID, view: view, event: event)
                }
                content = editorPane.view
            case .list:
                let controller = lists.first { $0.paneID == leaf.paneID }
                    ?? makeListController(for: appState.listPane(for: leaf.paneID))
                controller.textScale = textScale
                controller.editorPane = editorPane
                controller.paneMenuItems = { [weak self] in
                    self?.paneMenuItems(for: leaf.paneID) ?? []
                }
                controller.onActivate = { [weak self] in
                    self?.appState.activateWindowListPane(leaf.paneID)
                }
                controller.onBeginPaneDrag = { [weak self, weak controller] event in
                    guard let self, let view = controller?.view else { return }
                    self.beginPaneDrag(leaf.paneID, view: view, event: event)
                }
                addChild(controller)
                content = controller.view
            }
            let leafView = WindowPaneLeafView(paneID: leaf.paneID, content: content)
            leafView.onDockPane = { [weak self] dragged, edge in
                self?.changePanes {
                    self?.appState.dockWindowPane(dragged, beside: leaf.paneID, toward: edge)
                }
            }
            if leaf.role == .list {
                leafView.onWidthChange = { [weak self] width in
                    self?.listController(for: leaf.paneID)?.notesPreviewLineLimit = Self.notesPreviewLines(forPaneWidth: width)
                }
            }
            paneLeafViews[leaf.paneID] = leafView
            return leafView
        case let .split(split):
            let minimums = split.children.map { child -> CGFloat in
                let size = WindowPaneLayout(root: child).minimumSize
                return CGFloat(split.axis == .horizontal ? size.width : size.height)
            }
            let splitView = WindowPaneSplitView(
                axis: split.axis,
                fractions: split.fractions.map { CGFloat($0) },
                minimumLengths: minimums
            )
            for (index, child) in split.children.enumerated() {
                let childView = makePaneNode(child, path: path + [index], editorPane: editorPane, keeping: lists)
                childView.translatesAutoresizingMaskIntoConstraints = true
                splitView.addArrangedSubview(childView)
            }
            splitView.onFractionsChanged = { [weak self] fractions in
                guard let self else { return }
                appState.setWindowPaneFractions(fractions.map { Double($0) }, atSplit: path, hiding: hiddenPaneIDs)
            }
            return splitView
        }
    }

    /// The editor pane is back, or the list it followed is gone: it shows
    /// what the list used last has open or selected.
    private func handSelectionToEditorPane(isNew: Bool) {
        guard host == .popover, let editorPane = editorPaneController,
              let list = listController(for: appState.activeWindowListPaneID),
              isNew || !listControllers.contains(where: { $0 === editorPane.source })
        else { return }
        list.handSelectionToEditorPane()
    }

    /// Notes preview lines for a list pane this wide: like the window's
    /// tiers, one line in a narrow pane, up to three in a wide one.
    static func notesPreviewLines(forPaneWidth width: CGFloat) -> Int {
        switch width {
        case ..<320: 1
        case ..<560: 2
        default: 3
        }
    }

    /// Notes preview lines in a popover without panes: one at its usual size.
    static func notesPreviewLines(forPopoverListWidth width: CGFloat) -> Int {
        switch width {
        case ..<400: 1
        case ..<560: 2
        default: 3
        }
    }

    private func listController(for paneID: TaskListPaneID) -> TaskListAppKitViewController? {
        listControllers.first { $0.paneID == paneID }
    }

    /// Opens a task from a clicked reminder: where it is already listed,
    /// otherwise in the list used last, switched to the task's list.
    func openTask(_ taskID: String, inList listID: String) async {
        let shows: (TaskListAppKitViewController) -> Bool = { [appState] list in
            list.taskListPane.tasks.contains { $0.id == taskID }
                && appState.listID(ofTaskID: taskID, in: list.taskListPane) == listID
        }
        let followsActivePane = host == .window || isShowingWindowPanes
        let usedLast = followsActivePane ? listController(for: appState.activeWindowListPaneID) : nil
        guard let list = listControllers.first(where: shows) ?? usedLast ?? listControllers.first else { return }
        if list.openEditor?.taskID == taskID { return }
        guard await list.leaveOpenEditor() else { return }
        if !shows(list) {
            editorPaneController?.closeEditor()
            list.showList(listID)
            let pane = list.taskListPane
            if shows(list) {
                Task { [appState] in await appState.refreshTasks(in: pane) }
            } else {
                await appState.refreshTasks(in: pane)
            }
        }
        list.openTask(withID: taskID)
    }

    private func beginPaneDrag(_ paneID: TaskListPaneID, view: NSView, event: NSEvent) {
        guard shownPaneLayout.leaves.count > 1 else { return }
        WindowPaneDragSource.beginDrag(of: paneID, paneView: view, event: event)
    }

    /// The active list pane gets a thin accent line, when there is more than
    /// one list for the editor to follow.
    private func updateActivePaneMarker() {
        let layout = shownPaneLayout
        let showsMarker = layout.editorLeaf != nil && layout.listLeaves.count > 1
        for (id, leafView) in paneLeafViews {
            leafView.isActive = showsMarker && id == appState.activeWindowListPaneID
        }
    }

    /// The pane holding keyboard focus, or else the active list pane.
    private var focusedPaneID: TaskListPaneID? {
        if let responder = view.window?.firstResponder as? NSView,
           let leaf = paneLeafViews.first(where: { responder.isDescendant(of: $0.value) }) {
            return leaf.key
        }
        return isShowingWindowPanes ? appState.activeWindowListPaneID : nil
    }

    /// The "…" pane commands for `paneID`: split, move, role and close.
    /// Only while the layout is shown; tiny and a too-small window show one
    /// list and offer none.
    private func paneMenuItems(for paneID: TaskListPaneID) -> [NSMenuItem] {
        guard isShowingWindowPanes else { return [] }
        let layout = appState.windowPaneLayout
        guard let leaf = layout.leaf(paneID) else { return [] }
        let shown = shownPaneLayout
        let size = paneRoom()
        var items: [NSMenuItem] = host == .popover ? [showPanesItem()] : []
        items.append(.separator())

        for direction in [WindowPaneDirection.right, .down] {
            let item = ClosureMenuItem(title: direction == .right ? "Split Right" : "Split Down") { [weak self] in
                self?.changePanes { self?.appState.splitWindowPane(paneID, toward: direction) }
            }
            item.keyEquivalent = "d"
            item.keyEquivalentModifierMask = direction == .right ? .command : [.command, .shift]
            item.isEnabled = shown.canSplit(paneID, toward: direction, in: size)
            items.append(item)
        }

        let moveMenu = NSMenu(title: "Move Pane")
        moveMenu.autoenablesItems = false
        for direction in WindowPaneDirection.allCases {
            let neighbor = shown.neighbor(of: paneID, toward: direction)
            let item = ClosureMenuItem(title: direction.title) { [weak self] in
                guard let neighbor else { return }
                self?.changePanes { self?.appState.swapWindowPanes(paneID, with: neighbor) }
            }
            item.isEnabled = neighbor != nil
            moveMenu.addItem(item)
        }
        let move = NSMenuItem(title: "Move Pane", action: nil, keyEquivalent: "")
        move.submenu = moveMenu
        move.isEnabled = moveMenu.items.contains(where: \.isEnabled)
        items.append(move)

        let newRole: WindowPaneRole = leaf.role == .list ? .editor : .list
        let role = ClosureMenuItem(title: newRole == .editor ? "Show as Editor" : "Show as List") { [weak self] in
            self?.changePanes { self?.appState.setWindowPaneRole(paneID, to: newRole) }
        }
        role.isEnabled = layout.canSetRole(paneID, to: newRole)
        items.append(role)

        items.append(.separator())
        let close = ClosureMenuItem(title: "Close Pane") { [weak self] in
            self?.closePane(paneID)
        }
        close.keyEquivalent = "w"
        close.keyEquivalentModifierMask = [.command, .option]
        close.isEnabled = layout.canClose(paneID)
        items.append(close)
        return items
    }

    /// Switches the popover between its usual one or two lists and the panes.
    private func showPanesItem() -> NSMenuItem {
        let item = ClosureMenuItem(title: "Show Panes") { [weak appState] in
            appState?.popoverShowsPanes.toggle()
        }
        item.state = appState.popoverShowsPanes ? .on : .off
        return item
    }

    /// The room a split may use: the window's panes as they are, and in the
    /// popover, which grows, whatever its screen has left for them.
    private func paneRoom() -> WindowPaneSize {
        if host == .popover {
            guard let screen = resizeSurroundings()?.screen.size ?? view.window?.screen?.visibleFrame.size else {
                return WindowPaneSize(width: .infinity, height: .infinity)
            }
            return WindowPaneSize(width: Double(screen.width), height: Double(screen.height - TaskMenuMetrics.stripsHeight))
        }
        let room = paneLeafViews.values.reduce(NSRect.null) { $0.union($1.convert($1.bounds, to: nil)) }
        return WindowPaneSize(width: Double(room.width), height: Double(room.height))
    }

    private func closePane(_ paneID: TaskListPaneID) {
        if appState.windowPaneLayout.leaf(paneID)?.role == .editor {
            editorPaneController?.saveIfEdited()
        }
        appState.closeWindowPane(paneID)
    }

    // MARK: - Pane shortcuts (View menu: ⌘D, ⇧⌘D, ⌥⌘W, ⌃⌥ + arrows)

    @objc func splitPaneRight(_ sender: Any?) {
        guard let id = focusedPaneID else { return }
        changePanes { appState.splitWindowPane(id, toward: .right) }
    }

    @objc func splitPaneDown(_ sender: Any?) {
        guard let id = focusedPaneID else { return }
        changePanes { appState.splitWindowPane(id, toward: .down) }
    }

    @objc func closeFocusedPane(_ sender: Any?) {
        guard let id = focusedPaneID else { return }
        closePane(id)
    }

    @objc func focusPaneLeft(_ sender: Any?) { focusPane(toward: .left) }
    @objc func focusPaneRight(_ sender: Any?) { focusPane(toward: .right) }
    @objc func focusPaneUp(_ sender: Any?) { focusPane(toward: .up) }
    @objc func focusPaneDown(_ sender: Any?) { focusPane(toward: .down) }

    private func focusPane(toward direction: WindowPaneDirection) {
        guard let id = focusedPaneID,
              let target = shownPaneLayout.neighbor(of: id, toward: direction)
        else { return }
        if appState.windowPaneLayout.leaf(target)?.role == .editor {
            editorPaneController?.focusTitleField()
        } else {
            appState.activateWindowListPane(target)
            listController(for: target)?.focusPane()
        }
    }

    /// Whether a pane command can act now, for menu validation.
    private func canRunPaneCommand(_ action: Selector) -> Bool {
        guard isShowingWindowPanes, let id = focusedPaneID else { return false }
        let layout = shownPaneLayout
        let size = paneRoom()
        switch action {
        case #selector(splitPaneRight(_:)): return layout.canSplit(id, toward: .right, in: size)
        case #selector(splitPaneDown(_:)): return layout.canSplit(id, toward: .down, in: size)
        case #selector(closeFocusedPane(_:)): return appState.windowPaneLayout.canClose(id)
        case #selector(focusPaneLeft(_:)): return layout.neighbor(of: id, toward: .left) != nil
        case #selector(focusPaneRight(_:)): return layout.neighbor(of: id, toward: .right) != nil
        case #selector(focusPaneUp(_:)): return layout.neighbor(of: id, toward: .up) != nil
        case #selector(focusPaneDown(_:)): return layout.neighbor(of: id, toward: .down) != nil
        default: return false
        }
    }

    /// One pane is used as is. Two panes sit side by side, each with half of
    /// the width, with a full-height hairline between them. Explicit
    /// constraints (not a stack view) keep the row's height constraint and the
    /// divider's stretch unambiguous.
    private func makePaneRow(_ paneViews: [NSView]) -> NSView {
        guard paneViews.count == 2, let leading = paneViews.first, let trailing = paneViews.last else {
            return paneViews.first ?? NSView()
        }
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        // `NSBox.separator` follows appearance changes on its own.
        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false

        for view in [leading, divider, trailing] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: container.topAnchor),
                view.bottomAnchor.constraint(equalTo: container.bottomAnchor)
            ])
        }
        NSLayoutConstraint.activate([
            trailing.widthAnchor.constraint(equalTo: leading.widthAnchor),
            leading.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            divider.leadingAnchor.constraint(equalTo: leading.trailingAnchor),
            divider.widthAnchor.constraint(equalToConstant: TaskMenuMetrics.paneDividerWidth),
            trailing.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            trailing.trailingAnchor.constraint(equalTo: container.trailingAnchor)
        ])
        return container
    }

    /// Exact in the popover; only a preference in the window, whose height
    /// the user sets.
    private func fixedPopoverHeight(of view: NSView, _ height: CGFloat) -> NSLayoutConstraint {
        let constraint = view.heightAnchor.constraint(equalToConstant: height)
        if host == .window {
            constraint.priority = .defaultLow
        }
        return constraint
    }

    private func loadingView(_ message: String) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([fixedPopoverHeight(of: container, TaskMenuMetrics.loadingPopoverHeight)])

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])

        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.startAnimation(nil)
        stack.addArrangedSubview(spinner)
        stack.addArrangedSubview(TaskMenuAppKit.label(
            message,
            font: .systemFont(ofSize: NSFont.systemFontSize),
            color: .secondaryLabelColor
        ))
        return container
    }

    private func signInView() -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([fixedPopoverHeight(of: container, TaskMenuMetrics.signedOutPopoverHeight)])

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 16
        container.addSubview(stack)
        TaskMenuAppKit.pin(
            stack,
            to: container,
            insets: NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
        )

        let icon = NSImageView(image: TaskMenuAppKit.symbol("checklist", pointSize: 40, weight: .thin) ?? NSImage())
        icon.contentTintColor = .secondaryLabelColor
        stack.addArrangedSubview(icon)
        stack.addArrangedSubview(TaskMenuAppKit.label(
            "TaskMenu",
            font: .boldSystemFont(ofSize: 18)
        ))

        let message = TaskMenuAppKit.label(
            "Sign in with Google to access your tasks, or explore the demo with sample data.",
            font: .systemFont(ofSize: NSFont.systemFontSize),
            color: .secondaryLabelColor,
            lines: 3
        )
        message.alignment = .center
        stack.addArrangedSubview(message)

        let signInButton = NSButton(
            title: "Sign in with Google",
            target: self,
            action: #selector(signIn)
        )
        signInButton.bezelStyle = .rounded
        signInButton.controlSize = .large
        stack.addArrangedSubview(signInButton)
        signInButton.widthAnchor.constraint(equalToConstant: 250).isActive = true
        self.signInButton = signInButton

        let demoButton = NSButton(
            title: "Explore the Demo",
            target: self,
            action: #selector(enterDemoMode)
        )
        demoButton.bezelStyle = .rounded
        stack.addArrangedSubview(demoButton)
        demoButton.widthAnchor.constraint(equalToConstant: 250).isActive = true

        let quitButton = NSButton(title: "Quit TaskMenu", target: self, action: #selector(quit))
        quitButton.isBordered = false
        quitButton.controlSize = .small
        stack.addArrangedSubview(quitButton)

        let error = TaskMenuAppKit.label(
            "",
            font: .systemFont(ofSize: NSFont.smallSystemFontSize),
            color: .systemRed,
            lines: 3
        )
        stack.addArrangedSubview(error)
        signInErrorLabel = error

        updateSignedOutState()
        return container
    }

    /// Marks the sample data as such, and keeps a way back to sign-in visible.
    private func demoBanner() -> NSView {
        let banner = NSView()
        banner.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            banner.heightAnchor.constraint(equalToConstant: TaskMenuMetrics.demoBannerHeight)
        ])

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        banner.addSubview(stack)
        TaskMenuAppKit.pin(
            stack,
            to: banner,
            insets: NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 10)
        )

        let icon = NSImageView(image: TaskMenuAppKit.symbol("wand.and.stars", pointSize: 11) ?? NSImage())
        icon.contentTintColor = .secondaryLabelColor
        stack.addArrangedSubview(icon)
        stack.addArrangedSubview(TaskMenuAppKit.label(
            "Demo mode — sample data",
            font: .systemFont(ofSize: NSFont.smallSystemFontSize),
            color: .secondaryLabelColor
        ))
        stack.addArrangedSubview(TaskMenuAppKit.spacer())

        let exitButton = NSButton(title: "Exit Demo", target: self, action: #selector(exitDemoMode))
        exitButton.bezelStyle = .rounded
        exitButton.controlSize = .small
        stack.addArrangedSubview(exitButton)

        return banner
    }

    /// Refreshes the signed-out controls in place. Sign-in progress and
    /// failures happen while the mode stays `.signedOut`, so a full re-render
    /// never runs; the button and error label must update from state directly.
    private func updateSignedOutState() {
        guard currentMode == .signedOut else { return }
        signInButton?.title = appState.isLoading ? "Signing in…" : "Sign in with Google"
        signInButton?.isEnabled = !appState.isLoading
        if let errorMessage = appState.errorMessage {
            signInErrorLabel?.stringValue = errorMessage
            signInErrorLabel?.isHidden = false
        } else {
            signInErrorLabel?.stringValue = ""
            signInErrorLabel?.isHidden = true
        }
    }

    private func updateErrorStrip() {
        guard case .signedIn = currentMode else { return }

        signedInContentHeightConstraint?.constant = signedInContentHeight()

        if let errorStrip {
            rootStack.removeArrangedSubview(errorStrip)
            errorStrip.removeFromSuperview()
            self.errorStrip = nil
        }
        if let errorSeparator {
            rootStack.removeArrangedSubview(errorSeparator)
            errorSeparator.removeFromSuperview()
            self.errorSeparator = nil
        }
        for view in [syncSeparator, syncStrip].compactMap({ $0 }) {
            rootStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        syncSeparator = nil
        syncStrip = nil
        defer { addSyncStripIfNeeded() }

        guard let error = appState.errorMessage else { return }

        let separator = NSBox()
        separator.boxType = .separator
        rootStack.addArrangedSubview(separator)
        errorSeparator = separator

        let strip = NSView()
        strip.translatesAutoresizingMaskIntoConstraints = false
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        strip.addSubview(stack)
        TaskMenuAppKit.pin(
            stack,
            to: strip,
            insets: NSEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)
        )

        let icon = NSImageView(image: TaskMenuAppKit.symbol("exclamationmark.triangle.fill", pointSize: 11) ?? NSImage())
        icon.contentTintColor = .systemRed
        stack.addArrangedSubview(icon)
        stack.addArrangedSubview(TaskMenuAppKit.label(
            error,
            font: .systemFont(ofSize: NSFont.smallSystemFontSize),
            color: .systemRed
        ))
        stack.addArrangedSubview(TaskMenuAppKit.spacer())

        let clearButton = TaskMenuActionButton(
            symbolName: "xmark.circle.fill",
            pointSize: 11,
            accessibilityDescription: "Dismiss error"
        ) { [weak self] in
            self?.appState.errorMessage = nil
        }
        clearButton.contentTintColor = .systemRed
        stack.addArrangedSubview(clearButton)

        rootStack.addArrangedSubview(strip)
        self.errorStrip = strip
    }

    /// The status line for this host: the Tiny window gets the short wording.
    private var statusLine: PendingEditPresentation.StatusLine? {
        appState.statusLine(compact: host == .window && layoutTier.isTiny)
    }

    /// The status line, under the error strip: offline (with the saved
    /// copy's time and changes waiting), a determinate bar while syncing,
    /// conflicts to review, or a sync that just finished.
    private func addSyncStripIfNeeded() {
        guard let line = statusLine else { return }

        let separator = NSBox()
        separator.boxType = .separator
        rootStack.addArrangedSubview(separator)
        syncSeparator = separator

        let strip = NSView()
        strip.translatesAutoresizingMaskIntoConstraints = false
        strip.heightAnchor.constraint(equalToConstant: TaskMenuMetrics.syncStripHeight).isActive = true
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        strip.addSubview(stack)
        TaskMenuAppKit.pin(stack, to: strip, insets: NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 10))

        let symbolName: String
        let tint: NSColor
        switch line.kind {
        case .offline:
            symbolName = "icloud.slash"
            tint = .secondaryLabelColor
        case .waiting:
            symbolName = "icloud.and.arrow.up"
            tint = .secondaryLabelColor
        case .syncing:
            symbolName = "arrow.triangle.2.circlepath"
            tint = .secondaryLabelColor
        case .conflicts:
            symbolName = "exclamationmark.triangle.fill"
            tint = .systemOrange
        case .synced:
            symbolName = "checkmark.circle.fill"
            tint = .systemGreen
        }
        let icon = NSImageView(image: TaskMenuAppKit.symbol(symbolName, pointSize: 11) ?? NSImage())
        icon.contentTintColor = tint
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        stack.addArrangedSubview(icon)

        let label = TaskMenuAppKit.label(
            line.text,
            font: .systemFont(ofSize: NSFont.smallSystemFontSize),
            color: line.kind == .conflicts ? .labelColor : .secondaryLabelColor,
            lines: 1
        )
        label.toolTip = line.text
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stack.addArrangedSubview(label)
        stack.addArrangedSubview(TaskMenuAppKit.spacer())

        if case let .syncing(fraction) = line.kind {
            let bar = NSProgressIndicator()
            bar.style = .bar
            bar.isIndeterminate = false
            bar.controlSize = .small
            bar.minValue = 0
            bar.maxValue = 1
            bar.doubleValue = fraction
            bar.translatesAutoresizingMaskIntoConstraints = false
            bar.widthAnchor.constraint(equalToConstant: 64).isActive = true
            bar.setAccessibilityLabel("Sync progress")
            stack.addArrangedSubview(bar)
        }
        switch line.action {
        case .cancelSignOut:
            // "Sync and Sign Out" (or "… Disconnect") is waiting on this queue.
            let title = appState.pendingSignOut == .disconnect ? "Cancel Disconnect" : "Cancel Sign Out"
            let cancel = NSButton(title: title, target: self, action: #selector(cancelPendingSignOut))
            cancel.bezelStyle = .rounded
            cancel.controlSize = .small
            cancel.setContentCompressionResistancePriority(.required, for: .horizontal)
            stack.addArrangedSubview(cancel)
        case .review:
            let review = NSButton(title: "Review", target: self, action: #selector(reviewConflicts))
            review.bezelStyle = .rounded
            review.controlSize = .small
            review.setContentCompressionResistancePriority(.required, for: .horizontal)
            stack.addArrangedSubview(review)
        case nil:
            break
        }

        rootStack.addArrangedSubview(strip)
        syncStrip = strip
    }

    @objc private func cancelPendingSignOut() {
        appState.cancelPendingSignOut()
    }

    /// Shows the conflicts one alert at a time, oldest first, until the user
    /// picks Later or none are left.
    @objc private func reviewConflicts() {
        guard !isReviewingConflicts else { return }
        isReviewingConflicts = true
        Task { [weak self] in
            await self?.reviewNextConflict()
            self?.isReviewingConflicts = false
        }
    }

    private func reviewNextConflict() async {
        while let conflict = appState.pendingEditConflicts.first {
            let content = PendingEditPresentation.conflictAlert(
                for: conflict,
                accountEmail: appState.accountEmail(for: conflict)
            )
            guard let keepingMine = askAboutConflict(content) else { return }
            await appState.resolveConflict(conflict.id, keepingMine: keepingMine)
            // A failed Keep Mine leaves the conflict in place: stop rather
            // than show the same alert again.
            if appState.pendingEditConflicts.first?.id == conflict.id { return }
        }
    }

    private static func runConflictAlert(_ content: PendingEditPresentation.ConflictAlert) -> Bool? {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = content.messageText
        alert.informativeText = content.informativeText
        var choices: [Bool?] = []
        if let keepMine = content.keepMineTitle {
            alert.addButton(withTitle: keepMine)
            choices.append(true)
        }
        alert.addButton(withTitle: content.keepGooglesTitle)
        choices.append(false)
        alert.addButton(withTitle: content.laterTitle)
        choices.append(nil)

        NSApp.activate(ignoringOtherApps: true)
        let index = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return choices.indices.contains(index) ? choices[index] : nil
    }

    /// The popover's total is the user's, so each strip around the list takes its
    /// space out of the list.
    private func signedInContentHeight() -> CGFloat {
        guard let mode = currentMode, case .signedIn = mode else { return TaskMenuMetrics.signedInPopoverHeight }
        var height = signedInSize(for: mode).height
        if appState.errorMessage != nil {
            height -= TaskMenuMetrics.errorStripHeight
        }
        if statusLine != nil {
            height -= TaskMenuMetrics.syncStripHeight
        }
        if appState.isDemoMode {
            height -= TaskMenuMetrics.demoBannerHeight
        }
        return height
    }

    private func contentSize(for mode: Mode) -> NSSize {
        switch mode {
        case .initialLoading, .disconnecting:
            return NSSize(width: TaskMenuMetrics.popoverWidth, height: TaskMenuMetrics.loadingPopoverHeight)
        case .signedOut:
            return NSSize(width: TaskMenuMetrics.popoverWidth, height: TaskMenuMetrics.signedOutPopoverHeight)
        case .signedIn:
            return signedInSize(for: mode)
        }
    }

    private func openSettings() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.sendAction(#selector(TaskMenuAppDelegate.showSettingsWindow(_:)), to: NSApp.delegate, from: nil)
        onRequestClose()
    }

    /// One text size for the window and the popover.
    private var textScale: CGFloat { CGFloat(appState.windowTextScale) }

    // MARK: - Text Size (View menu, ⌘+ ⌘− ⌘0)

    @objc func increaseTextSize(_ sender: Any?) {
        appState.increaseWindowTextSize()
    }

    @objc func decreaseTextSize(_ sender: Any?) {
        appState.decreaseWindowTextSize()
    }

    @objc func resetTextSize(_ sender: Any?) {
        appState.resetWindowTextSize()
    }

    private func observeActivePane() {
        activePaneObserver.observe { [appState] in
            _ = appState.activeWindowListPaneID
        } onChange: { [weak self] in
            self?.updateActivePaneMarker()
            self?.renderIfNeeded()
        }
    }

    private func observeTextScale() {
        textScaleObserver.observe { [appState] in
            _ = appState.windowTextScale
        } onChange: { [weak self] in
            guard let self else { return }
            listControllers.forEach { $0.textScale = self.textScale }
            editorPaneController?.textScale = textScale
        }
    }

    private func observeAppState() {
        observeTextScale()
        observeActivePane()
        appStateObserver.observe { [appState] in
            _ = appState.isShowingInitialTaskLoad
            _ = appState.isSignedIn
            _ = appState.isDisconnecting
            _ = appState.isDemoMode
            _ = appState.sideBySideListsEnabled
            _ = appState.windowPaneLayout
            _ = appState.popoverShowsPanes
            _ = appState.reduceTransparency
            _ = appState.hasCustomPopoverSize
            _ = appState.isLoading
            _ = appState.errorMessage
            _ = appState.statusLine()
            _ = appState.pendingEditSyncProgress
            _ = appState.pendingEditConflicts.count
            _ = appState.pendingSignOut
            _ = appState.settingsSync.offeredAccountIDs
            _ = appState.settingsSync.clashToAskAbout
            _ = appState.otherAccountEdits
        } onChange: { [weak self] in
            self?.renderIfNeeded()
            self?.askAboutOtherAccountEdits()
            self?.askAboutSettingsSyncIfNeeded()
        }
    }

    /// Once the tasks are on screen; otherwise when they next are.
    private func askAboutSettingsSyncIfNeeded() {
        let sync = appState.settingsSync
        guard !sync.offeredAccountIDs.isEmpty || sync.clashToAskAbout != nil, view.window?.isVisible == true
        else { return }
        // Not in a task: the app goes on working behind the alert.
        RunLoop.main.perform { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !Self.isAskingAboutSettingsSync, self.view.window?.isVisible == true else { return }
                Self.isAskingAboutSettingsSync = true
                defer { Self.isAskingAboutSettingsSync = false }
                if let offer = SettingsSyncPresentation.offer(in: self.appState) {
                    sync.answerOffer(syncing: self.askAboutSettingsSync(offer))
                }
                while let clash = sync.clashToAskAbout {
                    let question = SettingsSyncPresentation.question(about: clash, in: self.appState)
                    if let choice = self.askAboutViewClash(question) {
                        sync.settle(clash, choice)
                    } else {
                        sync.askLater(about: clash)
                    }
                }
            }
        }
    }

    @objc private func signIn() {
        appState.signIn()
    }

    @objc private func enterDemoMode() {
        appState.enterDemoMode()
    }

    @objc private func exitDemoMode() {
        appState.exitDemoMode()
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }
}

extension TaskPopoverViewController: NSMenuItemValidation {
    /// Each text size command greys out at its end of the range.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(increaseTextSize(_:)):
            return appState.canIncreaseWindowTextSize
        case #selector(decreaseTextSize(_:)):
            return appState.canDecreaseWindowTextSize
        case #selector(resetTextSize(_:)):
            return !appState.isWindowTextSizeDefault
        case #selector(splitPaneRight(_:)), #selector(splitPaneDown(_:)), #selector(closeFocusedPane(_:)),
             #selector(focusPaneLeft(_:)), #selector(focusPaneRight(_:)),
             #selector(focusPaneUp(_:)), #selector(focusPaneDown(_:)):
            return canRunPaneCommand(menuItem.action ?? #selector(splitPaneRight(_:)))
        default:
            return true
        }
    }
}
