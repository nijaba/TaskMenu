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
        /// `isDemo` and `isSideBySide` are part of the mode so toggling either
        /// re-renders (the banner, or the number of panes and the width).
        case signedIn(isDemo: Bool, isSideBySide: Bool)
    }

    private let appState: AppState
    private let onRequestClose: () -> Void
    private let onContentSizeChanged: (NSSize) -> Void
    private let host: TaskContentHost
    private let onOpenInWindow: (() -> Void)?
    private let backgroundView = NSVisualEffectView()
    private let opaqueBackgroundView = NSBox()
    private let rootStack = NSStackView()
    private var widthConstraint: NSLayoutConstraint?
    private var currentMode: Mode?
    private var signedInContentHeightConstraint: NSLayoutConstraint?
    private var errorSeparator: NSView?
    private var errorStrip: NSView?
    private var syncSeparator: NSView?
    private var syncStrip: NSView?
    private var isReviewingConflicts = false
    private var signInButton: NSButton?
    private var signInErrorLabel: NSTextField?
    private let appStateObserver = TaskMenuAppStateObserver()
    private let textScaleObserver = TaskMenuAppStateObserver()

    init(
        appState: AppState,
        host: TaskContentHost = .popover,
        onRequestClose: @escaping () -> Void,
        onContentSizeChanged: @escaping (NSSize) -> Void = { _ in },
        onOpenInWindow: (() -> Void)? = nil
    ) {
        self.appState = appState
        self.host = host
        self.onOpenInWindow = onOpenInWindow
        self.onRequestClose = onRequestClose
        self.onContentSizeChanged = onContentSizeChanged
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
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        guard host == .window else { return }
        let tier = TaskLayoutTier.tier(for: view.bounds.size, previous: layoutTier)
        guard tier != layoutTier else { return }
        layoutTier = tier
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
            $0.notesPreviewLineLimit = layoutTier.notesPreviewLines
            $0.textScale = textScale
        }
        applyEditorBeside()
    }

    /// Wide shows the editor beside the one list; so does two-lists when
    /// side by side is off.
    private var showsEditorBeside: Bool {
        guard host == .window else { return false }
        switch layoutTier {
        case .wide:
            return true
        case .twoLists:
            return !appState.sideBySideListsEnabled
        case .tiny, .compact:
            return false
        }
    }

    private func applyEditorBeside() {
        let showsEditor = showsEditorBeside
        listControllers.forEach { $0.showsEditorBeside = showsEditor }
    }

    private var listControllers: [TaskListAppKitViewController] {
        children.compactMap { $0 as? TaskListAppKitViewController }
    }

    /// The window's current layout tier; always compact in the popover.
    private(set) var layoutTier: TaskLayoutTier = .compact

    override func viewDidLoad() {
        super.viewDidLoad()
        renderIfNeeded(force: true)
        observeAppState()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        MenuBarWindowChrome.applyLiquidGlassSupport(to: view.window)
    }

    private var desiredMode: Mode {
        if appState.isShowingInitialTaskLoad {
            return .initialLoading
        } else if !appState.isSignedIn {
            return .signedOut
        } else {
            // The window shows two lists only from the two-lists tier; below
            // it, wide shows the editor beside one list instead.
            let hasRoomForTwo = host == .popover || layoutTier == .twoLists
            let isSideBySide = appState.sideBySideListsEnabled && hasRoomForTwo
            return .signedIn(isDemo: appState.isDemoMode, isSideBySide: isSideBySide)
        }
    }

    private func renderIfNeeded(force: Bool = false) {
        opaqueBackgroundView.isHidden = !appState.reduceTransparency
        let mode = desiredMode
        if force || currentMode != mode {
            render(mode)
        } else {
            updateSignedOutState()
            updateErrorStrip()
        }
        // The window's size is the user's; only the popover follows the mode.
        guard host == .popover else { return }
        let contentSize = contentSize(for: mode)
        // The popover animates to the new preferred size; the testing window
        // follows through `onContentSizeChanged`.
        widthConstraint?.constant = contentSize.width
        preferredContentSize = contentSize
        onContentSizeChanged(contentSize)
    }

    private func render(_ mode: Mode) {
        currentMode = mode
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
            rootStack.addArrangedSubview(loadingView())
        case .signedOut:
            rootStack.addArrangedSubview(signInView())
        case let .signedIn(isDemo, isSideBySide):
            // The banner and the error strip live in the root stack, so they
            // span the full width above and below the pane row.
            if isDemo {
                rootStack.addArrangedSubview(demoBanner())
                rootStack.addArrangedSubview(TaskMenuAppKit.separator())
            }
            let panes = isSideBySide ? [appState.primaryPane, appState.secondaryPane] : [appState.primaryPane]
            let controllers = panes.map { pane in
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
                switch host {
                case .popover:
                    controller.onOpenInWindow = onOpenInWindow
                case .window:
                    controller.isInResizableWindow = true
                    controller.textScale = textScale
                    controller.isTiny = layoutTier.isTiny
                    controller.notesPreviewLineLimit = layoutTier.notesPreviewLines
                    controller.showsEditorBeside = showsEditorBeside
                    if pane.id == .primary {
                        controller.initialSelectionCount = TaskMenuApp.initialSelectionCount(arguments: CommandLine.arguments)
                    }
                }
                return controller
            }
            controllers.forEach(addChild)
            let paneRow = makePaneRow(controllers.map(\.view))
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

    /// One pane is used as is. Two panes sit side by side, each at the
    /// single-pane width, with a full-height hairline between them. Explicit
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
        // The popover pins each pane to its own width; the window splits
        // whatever width it has evenly.
        let paneWidths = host == .popover
            ? [
                leading.widthAnchor.constraint(equalToConstant: TaskMenuMetrics.popoverWidth),
                trailing.widthAnchor.constraint(equalToConstant: TaskMenuMetrics.popoverWidth)
            ]
            : [trailing.widthAnchor.constraint(equalTo: leading.widthAnchor)]
        NSLayoutConstraint.activate(paneWidths + [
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

    private func loadingView() -> NSView {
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
            "Loading tasks…",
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
        case .waiting, .syncing:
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
            // "Sync and Sign Out" is waiting on this queue.
            let cancel = NSButton(title: "Cancel Sign Out", target: self, action: #selector(cancelPendingSignOut))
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
            guard choices.indices.contains(index), let keepingMine = choices[index] else { return }
            await appState.resolveConflict(conflict.id, keepingMine: keepingMine)
            // A failed Keep Mine leaves the conflict in place: stop rather
            // than show the same alert again.
            if appState.pendingEditConflicts.first?.id == conflict.id { return }
        }
    }

    /// The popover total is fixed, so each strip around the list takes its
    /// space out of the list.
    private func signedInContentHeight() -> CGFloat {
        var height = TaskMenuMetrics.signedInPopoverHeight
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
        case .initialLoading:
            return NSSize(width: TaskMenuMetrics.popoverWidth, height: TaskMenuMetrics.loadingPopoverHeight)
        case .signedOut:
            return NSSize(width: TaskMenuMetrics.popoverWidth, height: TaskMenuMetrics.signedOutPopoverHeight)
        case let .signedIn(_, isSideBySide):
            return NSSize(
                width: isSideBySide ? TaskMenuMetrics.sideBySidePopoverWidth : TaskMenuMetrics.popoverWidth,
                height: TaskMenuMetrics.signedInPopoverHeight
            )
        }
    }

    private func openSettings() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.sendAction(#selector(TaskMenuAppDelegate.showSettingsWindow(_:)), to: NSApp.delegate, from: nil)
        onRequestClose()
    }

    /// The window's text size; the popover keeps the normal size.
    private var textScale: CGFloat {
        host == .window ? CGFloat(appState.windowTextScale) : 1
    }

    // MARK: - Text Size (View menu, ⌘+ ⌘− ⌘0)

    @objc func increaseTextSize(_ sender: Any?) {
        guard host == .window else { return }
        appState.increaseWindowTextSize()
    }

    @objc func decreaseTextSize(_ sender: Any?) {
        guard host == .window else { return }
        appState.decreaseWindowTextSize()
    }

    @objc func resetTextSize(_ sender: Any?) {
        guard host == .window else { return }
        appState.resetWindowTextSize()
    }

    private func observeTextScale() {
        guard host == .window else { return }
        textScaleObserver.observe { [appState] in
            _ = appState.windowTextScale
        } onChange: { [weak self] in
            guard let self else { return }
            listControllers.forEach { $0.textScale = self.textScale }
        }
    }

    private func observeAppState() {
        observeTextScale()
        appStateObserver.observe { [appState] in
            _ = appState.isShowingInitialTaskLoad
            _ = appState.isSignedIn
            _ = appState.isDemoMode
            _ = appState.sideBySideListsEnabled
            _ = appState.reduceTransparency
            _ = appState.isLoading
            _ = appState.errorMessage
            _ = appState.statusLine()
            _ = appState.pendingEditSyncProgress
            _ = appState.pendingEditConflicts.count
            _ = appState.pendingSignOut
        } onChange: { [weak self] in
            self?.renderIfNeeded()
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
    /// The text size commands work only in the resizable window, and each
    /// greys out at its end of the range.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(increaseTextSize(_:)):
            return host == .window && appState.canIncreaseWindowTextSize
        case #selector(decreaseTextSize(_:)):
            return host == .window && appState.canDecreaseWindowTextSize
        case #selector(resetTextSize(_:)):
            return host == .window && !appState.isWindowTextSizeDefault
        default:
            return true
        }
    }
}
