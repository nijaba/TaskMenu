import AppKit

/// The Settings window: a toolbar tab per `SettingsPane`, as in Apple's own
/// apps. It is as tall as the selected pane, is titled after it, cannot be
/// resized or minimized, and reopens on the pane that was last shown.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let appState: AppState
    private let tabViewController: SettingsTabViewController
    private var hasCenteredWindow = false

    /// `pasteboard` and `now` are injectable so tests never touch the
    /// developer's clipboard and get a fixed `exportedAt`; tests and the
    /// testing window inject `launchAtLoginService` so they never register a
    /// real login item.
    init(
        appState: AppState,
        pasteboard: NSPasteboard = .general,
        now: @escaping @MainActor () -> Date = { Date() },
        launchAtLoginService: any LaunchAtLoginServicing = SystemLaunchAtLoginService()
    ) {
        self.appState = appState
        tabViewController = SettingsTabViewController(context: SettingsPaneContext(
            appState: appState,
            launchAtLoginService: launchAtLoginService,
            pasteboard: pasteboard,
            now: now
        ))

        let window = NSWindow(contentViewController: tabViewController)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.autorecalculatesKeyViewLoop = true

        super.init(window: window)
        window.delegate = self
        tabViewController.fitWindow(animated: false)
        refreshAccountProfile()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var selectedPane: SettingsPane { tabViewController.selectedPane }

    func select(_ pane: SettingsPane) {
        tabViewController.select(pane)
    }

    func showSettings() {
        prepareToShow()
        showWindow(nil)
        if !hasCenteredWindow {
            // After the first showing: the toolbar tabs, installed as the
            // window appears, are part of its height.
            tabViewController.fitWindow(animated: false)
            window?.center()
            hasCenteredWindow = true
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    /// Brings the rows and the account profile up to date for a fresh opening.
    /// `showSettings()` calls it before showing the window; tests call it
    /// directly, without activating the app.
    func prepareToShow() {
        tabViewController.prepareForOpening()
        tabViewController.refreshSelectedPane()
        refreshAccountProfile()
    }

    /// ⌘W. The File menu's Close item finds this only while Settings is key,
    /// so the shortcut leaves the popover alone.
    @objc func closeSettingsWindow(_ sender: Any?) {
        window?.performClose(sender)
    }

    /// Launch at login can change in System Settings, which nothing observes,
    /// so read it again when the user comes back.
    func windowDidBecomeKey(_ notification: Notification) {
        tabViewController.refreshSelectedPane()
    }

    private func refreshAccountProfile() {
        Task { [appState] in
            await appState.refreshGoogleAccountProfileIfNeeded()
        }
    }
}

@MainActor
private final class SettingsTabViewController: NSTabViewController {
    private let panes: [SettingsPaneViewController]

    init(context: SettingsPaneContext) {
        panes = SettingsPane.allCases.map { $0.makeViewController(context: context) }
        super.init(nibName: nil, bundle: nil)
        tabStyle = .toolbar
        transitionOptions = []
        for (pane, controller) in zip(SettingsPane.allCases, panes) {
            // The tab view controller titles the window from this.
            controller.title = pane.title
            let item = NSTabViewItem(viewController: controller)
            item.identifier = pane.rawValue
            item.label = pane.title
            item.image = NSImage(systemSymbolName: pane.symbolName, accessibilityDescription: nil)
            addTabViewItem(item)
            controller.onContentSizeChange = { [weak self, weak controller] in
                guard let self, let controller, controller === selectedController else { return }
                fitWindow(animated: true)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var selectedController: SettingsPaneViewController? {
        panes.indices.contains(selectedTabViewItemIndex) ? panes[selectedTabViewItemIndex] : nil
    }

    var selectedPane: SettingsPane {
        let index = selectedTabViewItemIndex
        return SettingsPane.allCases.indices.contains(index) ? SettingsPane.allCases[index] : .general
    }

    func select(_ pane: SettingsPane) {
        selectedTabViewItemIndex = SettingsPane.allCases.firstIndex(of: pane) ?? 0
    }

    func prepareForOpening() {
        panes.forEach { $0.prepareForOpening() }
    }

    func refreshSelectedPane() {
        selectedController?.refresh()
    }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        refreshSelectedPane()
        fitWindow(animated: true)
    }

    /// Sizes the window to the selected pane's rows, keeping the title bar
    /// where it is.
    func fitWindow(animated: Bool) {
        guard isViewLoaded, let window = view.window, let selectedController else { return }
        let size = window.frameRect(forContentRect: NSRect(origin: .zero, size: selectedController.contentSize)).size
        var frame = window.frame
        guard frame.size != size else { return }
        frame.origin.y += frame.height - size.height
        frame.size = size
        let animates = animated && window.isVisible
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        window.setFrame(frame, display: true, animate: animates)
    }
}

/// The "Import Settings…" sheet: an editable text (pre-filled from the
/// clipboard), a live preview of exactly what will change and what is
/// skipped, and Cancel / Apply. Applying goes through `AppState`.
@MainActor
final class SettingsImportViewController: NSViewController, NSTextViewDelegate {
    private let appState: AppState
    private let initialText: String
    private let onApplied: (Int) -> Void
    private let textView = NSTextView()
    private let previewLabel = NSTextField(wrappingLabelWithString: "")
    private var applyButton: NSButton?
    private var preview: SettingsImportPreview?

    init(appState: AppState, initialText: String, onApplied: @escaping (Int) -> Void) {
        self.appState = appState
        self.initialText = initialText
        self.onApplied = onApplied
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 420))

        let title = TaskMenuAppKit.label(
            "Import Settings",
            font: .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold),
            color: .labelColor
        )
        let help = TaskMenuAppKit.label(
            "Paste exported settings below. Only the settings in the text are changed.",
            font: .systemFont(ofSize: NSFont.smallSystemFontSize),
            color: .secondaryLabelColor,
            lines: 0
        )

        textView.string = initialText
        textView.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        textView.isRichText = false
        textView.allowsUndo = true
        // Keep what is typed: JSON needs straight quotes.
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.setAccessibilityLabel("Settings text")
        textView.delegate = self

        let textScroll = NSScrollView()
        textScroll.translatesAutoresizingMaskIntoConstraints = false
        textScroll.hasVerticalScroller = true
        textScroll.borderType = .bezelBorder
        textScroll.documentView = textView

        previewLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        previewLabel.isSelectable = true
        previewLabel.translatesAutoresizingMaskIntoConstraints = false
        previewLabel.setAccessibilityLabel("Import preview")
        let previewScroll = NSScrollView()
        previewScroll.translatesAutoresizingMaskIntoConstraints = false
        previewScroll.hasVerticalScroller = true
        previewScroll.drawsBackground = false
        previewScroll.borderType = .noBorder
        let previewDocument = FlippedView()
        previewDocument.translatesAutoresizingMaskIntoConstraints = false
        previewDocument.addSubview(previewLabel)
        previewScroll.documentView = previewDocument
        TaskMenuAppKit.pin(previewLabel, to: previewDocument)

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel(_:)))
        cancel.keyEquivalent = "\u{1b}"
        let apply = NSButton(title: "Apply", target: self, action: #selector(apply(_:)))
        apply.bezelColor = .controlAccentColor
        applyButton = apply

        let buttons = NSStackView(views: [NSView(), cancel, apply])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        let stack = NSStackView(views: [title, help, textScroll, previewScroll, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        TaskMenuAppKit.pin(stack, to: root, insets: NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16))

        for view in [help, textScroll, previewScroll, buttons] {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            textScroll.heightAnchor.constraint(equalToConstant: 180),
            previewScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 80),
            previewDocument.widthAnchor.constraint(equalTo: previewScroll.contentView.widthAnchor)
        ])
        view = root
        updatePreview()
    }

    func textDidChange(_ notification: Notification) {
        updatePreview()
    }

    private func updatePreview() {
        do {
            let preview = try appState.previewSettingsImport(textView.string)
            self.preview = preview
            previewLabel.stringValue = preview.text
            previewLabel.textColor = .labelColor
            applyButton?.isEnabled = !preview.changes.isEmpty
        } catch {
            preview = nil
            previewLabel.stringValue = (error as? SettingsTransferError)?.message
                ?? SettingsTransferError.invalidJSON.message
            previewLabel.textColor = .systemRed
            applyButton?.isEnabled = false
        }
    }

    @objc private func cancel(_ sender: Any?) {
        dismiss(self)
    }

    @objc private func apply(_ sender: Any?) {
        // Re-check against the current settings, which may have changed
        // while the sheet was open.
        updatePreview()
        guard let preview, !preview.changes.isEmpty else { return }
        let count = appState.applySettingsImport(preview)
        dismiss(self)
        onApplied(count)
    }
}

@MainActor
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
