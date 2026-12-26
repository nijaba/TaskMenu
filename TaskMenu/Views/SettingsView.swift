import AppKit
import ServiceManagement

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let settingsViewController: SettingsViewController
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
        settingsViewController = SettingsViewController(
            appState: appState,
            pasteboard: pasteboard,
            now: now,
            launchAtLoginService: launchAtLoginService
        )

        let window = NSWindow(contentViewController: settingsViewController)
        window.title = "Settings"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.contentMinSize = NSSize(
            width: SettingsLayout.windowWidth,
            height: SettingsLayout.minimumWindowHeight
        )
        window.setContentSize(NSSize(
            width: SettingsLayout.windowWidth,
            height: SettingsLayout.windowHeight
        ))
        window.isReleasedWhenClosed = false

        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showSettings() {
        prepareToShow()
        if !hasCenteredWindow {
            window?.center()
            hasCenteredWindow = true
        }
        showWindow(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    /// Resets the page for a fresh opening (scrolled to the top, account
    /// profile refreshed). `showSettings()` calls it before showing the
    /// window; tests call it directly, without activating the app.
    func prepareToShow() {
        settingsViewController.prepareToShow()
    }
}

@MainActor
private enum SettingsLayout {
    static let windowWidth: CGFloat = 360
    static let windowHeight: CGFloat = 570
    static let minimumWindowHeight: CGFloat = 460
    static let contentInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
    static let contentWidth: CGFloat = windowWidth - contentInsets.left - contentInsets.right
}

@MainActor
private final class SettingsViewController: NSViewController {
    private let appState: AppState
    private let pasteboard: NSPasteboard
    private let now: @MainActor () -> Date
    private let launchAtLoginService: any LaunchAtLoginServicing
    private let observer = TaskMenuAppStateObserver()
    /// Confirmation under the Export/Import buttons ("Settings copied to the
    /// clipboard", "Applied 2 settings."); cleared when Settings reopens.
    private var settingsTransferStatus: String?
    /// The page's scroll view, replaced on every render; read before each
    /// rebuild to carry the scroll position over.
    private weak var scrollView: NSScrollView?
    private let syncObserver = TaskMenuAppStateObserver()
    /// Rebuilt alone when a sync starts or ends: a whole new page would take
    /// the keyboard from an account's name field.
    private let syncSection = NSStackView()

    #if !APP_STORE_BUILD
    private let coffeeURL = URL(string: "https://buymeacoffee.com/crazytan")!
    #endif
    private let discordURL = URL(string: "https://discord.gg/2QaR8xVJJm")!
    private let githubURL = URL(string: "https://github.com/crazytan/TaskMenu")!

    init(
        appState: AppState,
        pasteboard: NSPasteboard,
        now: @escaping @MainActor () -> Date,
        launchAtLoginService: any LaunchAtLoginServicing
    ) {
        self.appState = appState
        self.pasteboard = pasteboard
        self.now = now
        self.launchAtLoginService = launchAtLoginService
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = NSView(frame: NSRect(
            origin: .zero,
            size: NSSize(width: SettingsLayout.windowWidth, height: SettingsLayout.windowHeight)
        ))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        render()
        observeAppState()
        syncObserver.observe { [sync = appState.settingsSync] in
            _ = sync.record
            _ = sync.isSyncing
            _ = sync.problem
            _ = sync.deleteError
            _ = sync.mistakes
            _ = sync.note
            _ = sync.foundLists
            _ = sync.viewClashes
        } onChange: { [weak self] in
            self?.renderSyncSection()
        }
        refreshAccountProfile()
    }

    func prepareToShow() {
        settingsTransferStatus = nil
        // A freshly opened Settings window starts at the top.
        render(preservingScrollPosition: false)
        refreshAccountProfile()
    }

    private func observeAppState() {
        observer.observe { [appState] in
            _ = appState.isSignedIn
            _ = appState.isDisconnecting
            _ = appState.isDemoMode
            _ = appState.googleAccountProfile?.displayEmail
            _ = appState.accounts
            _ = appState.isAddingAccount
            _ = appState.accountErrorMessage
            _ = appState.dueDateNotificationsEnabled
            _ = appState.menuBarCounterMode
            _ = appState.sideBySideListsEnabled
            _ = appState.notesPreviewEnabled
            _ = appState.markdownNotesEnabled
            _ = appState.reduceTransparency
            _ = appState.globalShortcut
            _ = appState.globalShortcutRefusal
            #if !APP_STORE_BUILD
            _ = appState.automaticUpdateChecksEnabled
            _ = appState.isCheckingForUpdates
            _ = appState.updateCheckErrorMessage
            _ = appState.latestAvailableUpdate
            _ = appState.lastUpdateCheckDate
            #endif
            _ = appState.currentAppVersionDisplay
        } onChange: { [weak self] in
            self?.render()
        }
    }

    private func refreshAccountProfile() {
        Task { [appState] in
            await appState.refreshGoogleAccountProfileIfNeeded()
        }
    }

    /// Rebuilds the whole Settings page. Every change (a switch, a picker, an
    /// update-check result) re-renders, so by default the page keeps the
    /// scroll position it had instead of jumping back to the top.
    private func render(preservingScrollPosition: Bool = true) {
        let previousScrollOffset = preservingScrollPosition
            ? scrollView?.contentView.bounds.origin.y ?? 0
            : 0
        view.subviews.forEach { $0.removeFromSuperview() }

        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        // Flipped so a clip-view origin of 0 is the top of the page and a
        // saved offset means the same thing after the page is rebuilt.
        let documentView = SettingsDocumentView(frame: NSRect(
            origin: .zero,
            size: NSSize(width: SettingsLayout.windowWidth, height: SettingsLayout.windowHeight)
        ))
        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView
        self.scrollView = scrollView

        let stack = rootStack()
        documentView.addSubview(stack)

        view.addSubview(scrollView)

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            documentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            documentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            documentView.heightAnchor.constraint(greaterThanOrEqualTo: scrollView.contentView.heightAnchor),

            stack.leadingAnchor.constraint(
                equalTo: documentView.leadingAnchor,
                constant: SettingsLayout.contentInsets.left
            ),
            stack.trailingAnchor.constraint(
                equalTo: documentView.trailingAnchor,
                constant: -SettingsLayout.contentInsets.right
            ),
            stack.topAnchor.constraint(
                equalTo: documentView.topAnchor,
                constant: SettingsLayout.contentInsets.top
            ),
            // Let the stack hug its natural height instead of stretching to
            // fill a taller window; the document still grows to contain it.
            stack.bottomAnchor.constraint(
                lessThanOrEqualTo: documentView.bottomAnchor,
                constant: -SettingsLayout.contentInsets.bottom
            )
        ])

        restoreScrollOffset(previousScrollOffset, in: scrollView)
    }

    private func restoreScrollOffset(_ offset: CGFloat, in scrollView: NSScrollView) {
        guard offset > 0 else { return }
        view.layoutSubtreeIfNeeded()
        let documentHeight = scrollView.documentView?.frame.height ?? 0
        let visibleHeight = scrollView.contentView.bounds.height
        let clampedOffset = min(offset, max(0, documentHeight - visibleHeight))
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: clampedOffset))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func rootStack() -> NSStackView {
        let stack = verticalStack(spacing: 18)

        stack.addArrangedSubview(preferencesSection())
        if appState.canSignIn { stack.addArrangedSubview(updatesSection()) }
        stack.addArrangedSubview(accountSection())
        if !appState.settingsSyncAccounts.isEmpty || appState.settingsSync.isOn {
            renderSyncSection()
            stack.addArrangedSubview(syncSection)
        }
        #if !APP_STORE_BUILD
        stack.addArrangedSubview(communitySection())
        #endif
        stack.addArrangedSubview(aboutSection())

        return stack
    }

    private func preferencesSection() -> NSView {
        var rows = [
            switchRow(
                title: "Launch at login",
                isOn: launchAtLoginService.status == .enabled,
                onChange: { [weak self] isOn in
                    self?.setLaunchAtLogin(isOn)
                }
            ),
            switchRow(
                title: "Scheduled task notifications",
                isOn: appState.dueDateNotificationsEnabled,
                onChange: { [appState] isOn in
                    appState.dueDateNotificationsEnabled = isOn
                }
            ),
            popUpRow(
                title: "Show in menu bar",
                options: MenuBarCounterMode.allCases.map(\.title),
                selectedIndex: MenuBarCounterMode.allCases.firstIndex(of: appState.menuBarCounterMode) ?? 0,
                onChange: { [appState] index in
                    guard MenuBarCounterMode.allCases.indices.contains(index) else { return }
                    appState.menuBarCounterMode = MenuBarCounterMode.allCases[index]
                }
            ),
            switchRow(
                title: "Reduce transparency",
                isOn: appState.reduceTransparency,
                onChange: { [appState] isOn in
                    appState.reduceTransparency = isOn
                }
            ),
            switchRow(
                title: "Show notes in the task list",
                isOn: appState.notesPreviewEnabled,
                onChange: { [appState] isOn in
                    appState.notesPreviewEnabled = isOn
                }
            ),
            switchRow(
                title: "Format notes as Markdown",
                isOn: appState.markdownNotesEnabled,
                onChange: { [appState] isOn in
                    appState.markdownNotesEnabled = isOn
                }
            ),
            switchRow(
                title: "Show two lists side by side",
                isOn: appState.sideBySideListsEnabled,
                onChange: { [appState] isOn in
                    appState.sideBySideListsEnabled = isOn
                }
            ),
            windowShortcutRow()
        ]

        // No update loop to toggle in Mac App Store builds.
        #if !APP_STORE_BUILD
        if appState.canSignIn {
            rows.append(
                switchRow(
                    title: "Automatically check for updates",
                    isOn: appState.automaticUpdateChecksEnabled,
                    onChange: { [appState] isOn in
                        appState.automaticUpdateChecksEnabled = isOn
                    }
                )
            )
        }
        #endif

        rows.append(settingsTransferRow())

        return section("General", views: [groupBox(rows: rows)])
    }

    /// Shows and hides the resizable window from any app. A refused
    /// combination (macOS's own, or another app's) leaves the previous one
    /// and says why under the title.
    private func windowShortcutRow() -> NSView {
        let recorder = ShortcutRecorderButton(
            shortcut: appState.globalShortcut,
            accessibilityLabel: "Window shortcut"
        )
        recorder.onChange = { [appState] shortcut in
            appState.setGlobalShortcut(shortcut)
        }
        return settingRow(
            title: "Window shortcut",
            subtitle: appState.globalShortcutRefusal?.message,
            subtitleColor: .systemRed,
            control: recorder
        )
    }

    /// "Export Settings" copies the settings to the clipboard as text;
    /// "Import Settings…" opens the import sheet pre-filled from it.
    private func settingsTransferRow() -> NSView {
        let exportButton = actionButton(title: "Export Settings", onPress: { [weak self] _ in
            self?.exportSettings()
        })
        exportButton.controlSize = .small
        let importButton = actionButton(title: "Import Settings…", onPress: { [weak self] _ in
            self?.showImportSettings()
        })
        importButton.controlSize = .small

        let buttons = horizontalStack(spacing: 8)
        buttons.addArrangedSubview(exportButton)
        buttons.addArrangedSubview(importButton)

        let stack = verticalStack(spacing: 4)
        stack.addArrangedSubview(buttons)
        let status = label(
            settingsTransferStatus ?? "Copy settings as text, or paste them from another device.",
            font: .callout,
            color: .secondaryLabelColor,
            lines: 0
        )
        status.preferredMaxLayoutWidth = SettingsLayout.contentWidth - 24
        stack.addArrangedSubview(status)

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        TaskMenuAppKit.pin(stack, to: container, insets: NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12))
        return container
    }

    /// The settings sync: a switch, the account that holds the list when
    /// there are several, how it is going, and deleting the list.
    private func renderSyncSection() {
        syncSection.orientation = .vertical
        syncSection.alignment = .leading
        syncSection.translatesAutoresizingMaskIntoConstraints = false
        syncSection.arrangedSubviews.forEach { $0.removeFromSuperview() }

        let sync = appState.settingsSync
        let accounts = appState.settingsSyncAccounts
        var rows = [
            switchRow(title: "Sync settings between devices", isOn: sync.isOn) { [appState] isOn in
                if isOn, let account = appState.settingsSyncAccounts.first {
                    appState.settingsSync.turnOn(accountID: account.id)
                } else {
                    appState.settingsSync.turnOff()
                }
            }
        ]
        if sync.isOn, accounts.count > 1 {
            rows.append(popUpRow(
                title: "Keep them in",
                options: accounts.map(\.displayName),
                selectedIndex: accounts.firstIndex { $0.id == sync.accountID } ?? -1,
                onChange: { index in
                    guard accounts.indices.contains(index) else { return }
                    sync.turnOn(accountID: accounts[index].id)
                }
            ))
        }
        let status = verticalStack(spacing: 4)
        for (text, color) in [
            (SettingsSyncPresentation.status(of: sync), NSColor.secondaryLabelColor),
            (SettingsSyncPresentation.mistakes(of: sync), NSColor.systemRed),
            (SettingsSyncPresentation.clashes(of: sync), NSColor.systemRed)
        ] {
            guard let text else { continue }
            let line = label(text, font: .callout, color: color, lines: 0)
            line.preferredMaxLayoutWidth = SettingsLayout.contentWidth - 24
            status.addArrangedSubview(line)
        }
        if !sync.viewClashes.isEmpty {
            let button = actionButton(title: "Choose…") { [weak self] _ in self?.chooseBetweenViews() }
            button.controlSize = .small
            status.addArrangedSubview(button)
        }
        for account in accounts where SettingsSyncPresentation.canDeleteList(of: account.id, in: sync) {
            let name = accounts.count > 1 ? " from \(account.displayName)" : ""
            let button = actionButton(title: "Delete Synced Settings\(name)…", role: .destructive) { [weak self] _ in
                self?.confirmDeleteSettingsList(accountID: account.id)
            }
            button.controlSize = .small
            status.addArrangedSubview(button)
        }
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(status)
        TaskMenuAppKit.pin(status, to: container, insets: NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12))
        rows.append(container)
        syncSection.addArrangedSubview(section("Settings Sync", views: [groupBox(rows: rows)]))
    }

    private func chooseBetweenViews() {
        let sync = appState.settingsSync
        for clash in sync.viewClashes {
            let question = SettingsSyncPresentation.question(about: clash, in: appState)
            guard let choice = SettingsSyncAlerts.ask(question) else { return }
            sync.settle(clash, choice)
        }
    }

    private func confirmDeleteSettingsList(accountID: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = SettingsSyncPresentation.deleteQuestion
        alert.informativeText = SettingsSyncPresentation.deleteExplanation
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        let delete: () -> Void = { [appState] in
            Task { await appState.settingsSync.deleteList(accountID: accountID) }
        }
        if let window = view.window {
            alert.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { delete() } }
        } else if alert.runModal() == .alertFirstButtonReturn {
            delete()
        }
    }

    private func exportSettings() {
        pasteboard.clearContents()
        pasteboard.setString(appState.exportSettingsText(now: now()), forType: .string)
        settingsTransferStatus = "Settings copied to the clipboard"
        render()
    }

    private func showImportSettings() {
        let sheet = SettingsImportViewController(
            appState: appState,
            initialText: pasteboard.string(forType: .string) ?? "",
            onApplied: { [weak self] count in
                self?.settingsTransferStatus = "Applied \(count) \(count == 1 ? "setting" : "settings")."
                self?.render()
            }
        )
        presentAsSheet(sheet)
    }

    #if APP_STORE_BUILD
    /// Version only; the Mac App Store handles updates.
    private func updatesSection() -> NSView {
        section("Version", views: [
            groupBox(rows: [
                settingRow(
                    title: "Version \(appState.currentAppVersionDisplay)",
                    subtitle: "Updates are delivered through the Mac App Store.",
                    control: TaskMenuAppKit.spacer()
                )
            ])
        ])
    }
    #else
    private func updatesSection() -> NSView {
        let checkButton = actionButton(
            title: appState.isCheckingForUpdates ? "Checking…" : "Check Now",
            onPress: { [appState] _ in
                Task {
                    await appState.checkForUpdatesManually()
                }
            }
        )
        checkButton.controlSize = .small
        checkButton.isEnabled = !appState.isCheckingForUpdates

        var rows = [
            settingRow(
                title: "Version \(appState.currentAppVersionDisplay)",
                subtitle: updateStatusText,
                subtitleColor: appState.updateCheckErrorMessage == nil ? .secondaryLabelColor : .systemRed,
                control: checkButton
            )
        ]

        if let update = appState.latestAvailableUpdate {
            let downloadButton = actionButton(
                title: "Download",
                symbolName: "arrow.down.circle",
                role: .prominent,
                onPress: { [weak self] _ in
                    self?.openUpdateRelease(update)
                }
            )
            downloadButton.controlSize = .small
            rows.append(settingRow(
                title: "\(update.displayVersion) is available",
                control: downloadButton
            ))
        }

        return section("Updates", views: [groupBox(rows: rows)])
    }
    #endif

    private func accountSection() -> NSView {
        // Demo mode holds no credentials, so there is nothing to revoke.
        let isDemoMode = appState.isDemoMode
        let accounts = appState.accounts
        guard appState.isSignedIn, !accounts.isEmpty else {
            return singleAccountSection()
        }
        guard isDemoMode || accounts.count > 1 else {
            return section("Accounts", views: [
                singleAccountBox(),
                accountButtons(showsDisconnectAll: false)
            ] + accountErrorLabel())
        }

        let list = SettingsAccountsListView(
            accounts: accounts,
            makeRow: { [weak self] account in
                self?.accountRow(account, accountCount: accounts.count) ?? NSView()
            },
            onMove: { [appState] accountID, index in
                appState.moveAccount(accountID, to: index)
            }
        )
        let box = groupBox(rows: [list])
        if isDemoMode {
            return section("Accounts", views: [box, singleAccountBox()])
        }
        return section("Accounts", views: [
            box,
            label(
                "Drag to reorder. The default account is the one the widget shows.",
                font: .callout,
                color: .secondaryLabelColor,
                lines: 0
            ),
            accountButtons(showsDisconnectAll: true)
        ] + accountErrorLabel())
    }

    /// Why the last Add Account failed, under the Add Account button.
    private func accountErrorLabel() -> [NSView] {
        guard let message = appState.accountErrorMessage else { return [] }
        return [label(message, font: .callout, color: .systemRed, lines: 0)]
    }

    /// Signed out: the one row Settings always had.
    private func singleAccountSection() -> NSView {
        section("Account", views: [singleAccountBox()])
    }

    private func singleAccountBox() -> NSView {
        let isDemoMode = appState.isDemoMode
        let disconnectButton = actionButton(
            title: isDemoMode ? "Exit Demo" : appState.isDisconnecting ? "Disconnecting…" : "Disconnect…",
            role: isDemoMode ? .standard : .destructive,
            onPress: { [weak self] _ in
                guard let self else { return }
                if isDemoMode {
                    self.appState.exitDemoMode()
                } else {
                    self.confirmDisconnect()
                }
            }
        )
        disconnectButton.controlSize = .small
        disconnectButton.isEnabled = appState.isSignedIn && !appState.isDisconnecting

        let title = label(accountTitle)
        title.lineBreakMode = .byTruncatingMiddle

        return groupBox(rows: [
            settingRow(titleView: title, control: disconnectButton)
        ])
    }

    /// One account among several: its email, whether it is the default or
    /// needs to sign in again, and its actions.
    private func accountRow(_ account: GoogleAccount, accountCount: Int) -> NSView {
        let title = label(account.email ?? "Google Account")
        title.lineBreakMode = .byTruncatingMiddle
        let index = appState.accounts.firstIndex(of: account) ?? 0

        var actions: [SettingsActionsMenuButton.Action?] = []
        if account.needsSignIn {
            actions.append(.init(title: "Sign In Again…") { [appState] in
                Task { await appState.reauthenticateAccount(account.id) }
            })
        }
        actions.append(.init(title: "Make Default", isEnabled: !account.isDefault && !account.needsSignIn) {
            [appState] in appState.setDefaultAccount(account.id)
        })
        actions.append(.init(title: "Move Up", isEnabled: index > 0) { [appState] in
            appState.moveAccount(account.id, to: index - 1)
        })
        actions.append(.init(title: "Move Down", isEnabled: index < accountCount - 1) { [appState] in
            appState.moveAccount(account.id, to: index + 1)
        })
        // The demo's two accounts come and go with it.
        if !appState.isDemoMode {
            actions.append(nil)
            actions.append(.init(title: "Remove…", isDestructive: true) { [weak self] in
                self?.confirmRemove(account)
            })
        }
        let menuButton = SettingsActionsMenuButton(
            accessibilityLabel: "Actions for \(account.email ?? "Google Account")",
            actions: actions
        )

        let controls = horizontalStack(spacing: 6)
        if account.needsSignIn {
            let signIn = actionButton(title: "Sign In Again", onPress: { [appState] _ in
                Task { await appState.reauthenticateAccount(account.id) }
            })
            signIn.controlSize = .small
            signIn.isEnabled = !appState.isAddingAccount
            controls.addArrangedSubview(signIn)
        }
        controls.addArrangedSubview(menuButton)

        let subtitle: String?
        let subtitleColor: NSColor
        if account.needsSignIn {
            subtitle = "Needs to sign in again"
            subtitleColor = .systemRed
        } else {
            subtitle = account.isDefault ? "Default" : nil
            subtitleColor = .secondaryLabelColor
        }

        let row = horizontalStack(spacing: 8)
        let handle = NSImageView()
        handle.image = TaskMenuAppKit.symbol("line.3.horizontal", pointSize: 11)
        handle.contentTintColor = .tertiaryLabelColor
        handle.setAccessibilityElement(false)
        row.addArrangedSubview(handle)
        // The look sits under the email, so a narrow window keeps the email
        // readable: icon, color, then short name.
        let look = horizontalStack(spacing: 6)
        look.addArrangedSubview(AccountIconButton(
            iconName: account.iconName ?? AccountIcon.defaultName,
            colorHex: account.colorHex
        ) { [appState] name in
            appState.setAccountIcon(name, for: account.id)
        })
        look.addArrangedSubview(colorWell(for: account))
        look.addArrangedSubview(shortNameField(for: account))
        let content = settingRow(
            titleView: title,
            subtitle: subtitle,
            subtitleColor: subtitleColor,
            below: look,
            control: controls
        )
        row.addArrangedSubview(content)
        row.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 0)
        return row
    }

    /// The account's color, shown wherever two or more accounts meet.
    private func colorWell(for account: GoogleAccount) -> NSView {
        let well = NSColorWell(style: .minimal)
        well.translatesAutoresizingMaskIntoConstraints = false
        well.color = account.colorHex.flatMap { NSColor(accountHex: $0) } ?? .systemBlue
        well.target = self
        well.action = #selector(accountColorChanged(_:))
        well.identifier = NSUserInterfaceItemIdentifier(account.id)
        well.setAccessibilityLabel("Color for \(account.email ?? "Google Account")")
        well.toolTip = "Account color"
        NSLayoutConstraint.activate([
            well.widthAnchor.constraint(equalToConstant: 26),
            well.heightAnchor.constraint(equalToConstant: 16)
        ])
        return well
    }

    /// Up to 12 characters shown instead of the email, e.g. "Work".
    private func shortNameField(for account: GoogleAccount) -> NSView {
        let field = NSTextField(string: account.shortName ?? "")
        field.placeholderString = "Short name"
        field.controlSize = .small
        field.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.target = self
        field.action = #selector(accountShortNameChanged(_:))
        field.cell?.sendsActionOnEndEditing = true
        field.identifier = NSUserInterfaceItemIdentifier(account.id)
        field.setAccessibilityLabel("Short name for \(account.email ?? "Google Account")")
        field.toolTip = "Shown instead of the email, up to \(AccountShortName.maxLength) characters"
        field.widthAnchor.constraint(equalToConstant: 110).isActive = true
        return field
    }

    @objc private func accountColorChanged(_ sender: NSColorWell) {
        guard let accountID = sender.identifier?.rawValue else { return }
        appState.setAccountColor(sender.color.accountHex, for: accountID)
    }

    @objc private func accountShortNameChanged(_ sender: NSTextField) {
        guard let accountID = sender.identifier?.rawValue else { return }
        let name = AccountShortName.normalized(sender.stringValue)
        guard name != appState.accounts.first(where: { $0.id == accountID })?.shortName else { return }
        appState.setAccountShortName(sender.stringValue, for: accountID)
    }

    private func accountButtons(showsDisconnectAll: Bool) -> NSView {
        let addButton = actionButton(
            title: appState.isAddingAccount ? "Waiting for Google…" : "Add Account…",
            symbolName: "plus",
            onPress: { [appState] _ in
                Task { await appState.addAccount() }
            }
        )
        addButton.controlSize = .small
        addButton.isEnabled = !appState.isAddingAccount

        let row = horizontalStack(spacing: 8)
        row.addArrangedSubview(addButton)
        row.addArrangedSubview(TaskMenuAppKit.spacer())
        if showsDisconnectAll {
            let disconnectAll = actionButton(
                title: "Disconnect All…",
                role: .destructive,
                onPress: { [weak self] _ in self?.confirmDisconnect() }
            )
            disconnectAll.controlSize = .small
            row.addArrangedSubview(disconnectAll)
        }
        constrainToContentWidth(row)
        return row
    }

    private func confirmRemove(_ account: GoogleAccount) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Remove \(account.email ?? "this Google account")?"
        alert.informativeText = "TaskMenu will sign this account out and revoke its access. "
            + "Its lists leave TaskMenu; your other accounts stay."
        // Only this account's unsynced changes are lost.
        if let warning = PendingEditPresentation.removeAccountWarning(
            unsyncedCount: appState.unsyncedChangeCount(forAccountID: account.id)
        ) {
            alert.informativeText += "\n\n" + warning
        }
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")

        let remove: () -> Void = { [appState] in
            Task { await appState.removeAccount(account.id) }
        }
        if let window = view.window {
            alert.beginSheetModal(for: window) { response in
                if response == .alertFirstButtonReturn {
                    remove()
                }
            }
        } else if alert.runModal() == .alertFirstButtonReturn {
            remove()
        }
    }

    // Guideline 3.1.1: donations must use In-App Purchase, so Mac App Store
    // builds drop this section.
    #if !APP_STORE_BUILD
    private func communitySection() -> NSView {
        let coffeeButton = actionButton(
            title: "Buy Me a Coffee",
            symbolName: "heart.fill",
            role: .prominent,
            onPress: { [coffeeURL] _ in
                NSWorkspace.shared.open(coffeeURL)
            }
        )

        return section("Support TaskMenu", views: [
            label(
                "TaskMenu is free and developed by one person. Tips keep it going.",
                font: .callout,
                color: .secondaryLabelColor,
                lines: 0
            ),
            centered(coffeeButton)
        ])
    }
    #endif

    private func aboutSection() -> NSView {
        let links = horizontalStack(spacing: 16)
        links.addArrangedSubview(linkButton(title: "GitHub", url: githubURL))
        links.addArrangedSubview(linkButton(title: "Discord", url: discordURL))
        links.addArrangedSubview(linkButton(title: "Support", url: Constants.supportURL))
        links.addArrangedSubview(linkButton(title: "Privacy", url: Constants.privacyURL))
        return section("About", views: [links])
    }

    private var accountTitle: String {
        if appState.isDemoMode { return "Demo mode — sample data" }
        guard appState.isSignedIn else { return "Not signed in" }
        return appState.googleAccountProfile?.displayEmail ?? "Google Account"
    }

    #if !APP_STORE_BUILD
    private var updateStatusText: String {
        if appState.isCheckingForUpdates {
            return "Checking for updates…"
        }

        if let errorMessage = appState.updateCheckErrorMessage {
            return "Update check failed: \(errorMessage)"
        }

        if let update = appState.latestAvailableUpdate {
            return "\(update.displayVersion) is available."
        }

        if let lastUpdateCheckDate = appState.lastUpdateCheckDate {
            return "Up to date · checked \(relativeDateString(for: lastUpdateCheckDate))"
        }

        return "Not checked yet"
    }
    #endif

    private func confirmDisconnect() {
        if appState.requiresSignOutConfirmation {
            // Unsynced edits would be lost: offer to sync them first.
            UnsyncedSignOutPrompt.run(appState: appState, disconnecting: true)
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        let isMultiple = appState.hasMultipleAccounts
        alert.messageText = isMultiple ? "Disconnect All Google Accounts?" : "Disconnect Google Account?"
        alert.informativeText = "TaskMenu will clear its stored Google credentials and remove local task data from this Mac."
        alert.addButton(withTitle: isMultiple ? "Disconnect All" : "Disconnect")
        alert.addButton(withTitle: "Cancel")

        let disconnect: () -> Void = { [appState] in
            Task {
                await appState.disconnectGoogleAccount()
            }
        }

        if let window = view.window {
            alert.beginSheetModal(for: window) { response in
                if response == .alertFirstButtonReturn {
                    disconnect()
                }
            }
        } else if alert.runModal() == .alertFirstButtonReturn {
            disconnect()
        }
    }

    #if !APP_STORE_BUILD
    private func openUpdateRelease(_ release: AppUpdateRelease) {
        appState.markUpdateAlertShown(for: release)
        NSWorkspace.shared.open(release.releaseURL)
    }
    #endif

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try launchAtLoginService.register()
            } else {
                try launchAtLoginService.unregister()
            }

            // register() can return without throwing while the login item is
            // held at .requiresApproval; without a nudge the toggle silently
            // snaps back on the next render.
            if SettingsLaunchAtLogin.needsApprovalNotice(
                enabling: enabled,
                status: launchAtLoginService.status
            ) {
                presentLaunchAtLoginNotice(
                    style: .informational,
                    title: "Approval Needed for Launch at Login",
                    message: "macOS needs your approval before TaskMenu can launch at login. "
                        + "Approve TaskMenu under Login Items in System Settings."
                )
            }
        } catch {
            // macOS can reject the request (e.g. the login item was disabled
            // in System Settings); retrying from here fails identically, so
            // point the user at Login Items settings.
            presentLaunchAtLoginNotice(
                style: .warning,
                title: enabled
                    ? "Couldn't Enable Launch at Login"
                    : "Couldn't Disable Launch at Login",
                message: "\(error.localizedDescription)\n\n"
                    + "You can manage TaskMenu under Login Items in System Settings."
            )
        }

        // The toggle re-renders from the service's actual status.
        render()
    }

    private func presentLaunchAtLoginNotice(
        style: NSAlert.Style,
        title: String,
        message: String
    ) {
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Open Login Items Settings")

        let openLoginItems: () -> Void = { [launchAtLoginService] in
            launchAtLoginService.openSystemSettingsLoginItems()
        }

        if let window = view.window {
            alert.beginSheetModal(for: window) { response in
                if response == .alertSecondButtonReturn {
                    openLoginItems()
                }
            }
        } else if alert.runModal() == .alertSecondButtonReturn {
            openLoginItems()
        }
    }

    private func relativeDateString(for date: Date) -> String {
        guard abs(date.timeIntervalSinceNow) >= 60 else { return "just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    private func section(_ title: String, views: [NSView]) -> NSView {
        let stack = verticalStack(spacing: 8)
        let titleLabel = label(title, font: .sectionTitle, color: .secondaryLabelColor)
        stack.addArrangedSubview(titleLabel)

        for view in views {
            if view is NSTextField {
                constrainToContentWidth(view)
            }
            stack.addArrangedSubview(view)
        }

        constrainToContentWidth(stack)
        return stack
    }

    /// A rounded inset box holding setting rows separated by hairlines,
    /// matching the meta group styling in the task detail screen.
    private func groupBox(rows: [NSView]) -> NSView {
        let box = SettingsGroupBoxView()
        let stack = verticalStack(spacing: 0)
        stack.alignment = .width
        for (index, row) in rows.enumerated() {
            if index > 0 {
                stack.addArrangedSubview(TaskMenuAppKit.separator())
            }
            stack.addArrangedSubview(row)
        }
        box.addSubview(stack)
        TaskMenuAppKit.pin(stack, to: box)
        constrainToContentWidth(box)
        return box
    }

    private func settingRow(
        title: String,
        subtitle: String? = nil,
        subtitleColor: NSColor = .secondaryLabelColor,
        control: NSView
    ) -> NSView {
        settingRow(titleView: label(title), subtitle: subtitle, subtitleColor: subtitleColor, control: control)
    }

    private func settingRow(
        titleView: NSTextField,
        subtitle: String? = nil,
        subtitleColor: NSColor = .secondaryLabelColor,
        below: NSView? = nil,
        control: NSView
    ) -> NSView {
        let titles = verticalStack(spacing: 2)
        titleView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titles.addArrangedSubview(titleView)
        if let subtitle {
            let subtitleLabel = label(subtitle, font: .callout, color: subtitleColor, lines: 0)
            subtitleLabel.preferredMaxLayoutWidth = SettingsLayout.contentWidth - 120
            titles.addArrangedSubview(subtitleLabel)
        }
        if let below {
            titles.setCustomSpacing(6, after: titles.arrangedSubviews.last ?? titleView)
            titles.addArrangedSubview(below)
        }

        let row = horizontalStack(spacing: 8)
        row.addArrangedSubview(titles)
        row.addArrangedSubview(TaskMenuAppKit.spacer())
        row.addArrangedSubview(control)

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(row)
        TaskMenuAppKit.pin(
            row,
            to: container,
            insets: NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        )
        container.heightAnchor.constraint(greaterThanOrEqualToConstant: 38).isActive = true
        return container
    }

    private func switchRow(
        title: String,
        isOn: Bool,
        onChange: @escaping (Bool) -> Void
    ) -> NSView {
        let toggle = SettingsSwitch(onChange: onChange)
        toggle.controlSize = .small
        toggle.state = isOn ? .on : .off
        toggle.setAccessibilityLabel(title)
        return settingRow(title: title, control: toggle)
    }

    private func popUpRow(
        title: String,
        options: [String],
        selectedIndex: Int,
        onChange: @escaping (Int) -> Void
    ) -> NSView {
        let popUp = SettingsPopUpButton(options: options, selectedIndex: selectedIndex, onChange: onChange)
        popUp.controlSize = .small
        popUp.font = .callout
        popUp.setAccessibilityLabel(title)
        return settingRow(title: title, control: popUp)
    }

    private func linkButton(title: String, url: URL) -> NSButton {
        let button = SettingsButton(title: title) { _ in
            NSWorkspace.shared.open(url)
        }
        button.isBordered = false
        button.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .foregroundColor: NSColor.linkColor,
                .font: NSFont.callout
            ]
        )
        return button
    }

    private func actionButton(
        title: String,
        symbolName: String? = nil,
        image: NSImage? = nil,
        role: SettingsButtonRole = .standard,
        onPress: @escaping (SettingsButton) -> Void
    ) -> SettingsButton {
        let button = SettingsButton(title: title, onPress: onPress)
        button.bezelStyle = .rounded
        button.controlSize = .regular
        button.imagePosition = .imageLeading

        if let symbolName {
            button.image = TaskMenuAppKit.symbol(symbolName, pointSize: 12)
        } else if let image {
            let buttonImage = image.copy() as? NSImage ?? image
            // Single-color asset icons follow the title color as templates.
            buttonImage.isTemplate = true
            buttonImage.size = NSSize(width: 14, height: 14)
            button.image = buttonImage
        }

        switch role {
        case .standard:
            break
        case .prominent:
            button.bezelColor = .controlAccentColor
            // bezelColor does not recolor the title or template image; do both.
            button.attributedTitle = NSAttributedString(
                string: title,
                attributes: [.foregroundColor: NSColor.white]
            )
            if let symbolName {
                button.image = TaskMenuAppKit.symbol(symbolName, pointSize: 12)?
                    .withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [.white]))
            }
        case .destructive:
            button.hasDestructiveAction = true
            button.attributedTitle = NSAttributedString(
                string: title,
                attributes: [.foregroundColor: NSColor.systemRed]
            )
        }

        return button
    }

    private func centered(_ view: NSView) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            view.topAnchor.constraint(equalTo: container.topAnchor),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        constrainToContentWidth(container)
        return container
    }

    private func label(
        _ text: String,
        font: NSFont = .body,
        color: NSColor = .labelColor,
        lines: Int = 1
    ) -> NSTextField {
        let label = TaskMenuAppKit.label(text, font: font, color: color, lines: lines)
        label.preferredMaxLayoutWidth = SettingsLayout.contentWidth
        return label
    }

    private func verticalStack(spacing: CGFloat) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    private func horizontalStack(spacing: CGFloat) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    private func constrainToContentWidth(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalToConstant: SettingsLayout.contentWidth).isActive = true
    }
}

/// Pure decision logic for the "Launch at login" toggle, kept off the view
/// controller so unit tests can pin it without presenting alerts.
enum SettingsLaunchAtLogin {
    /// `SMAppService.register()` can return without throwing while the login
    /// item stays at `.requiresApproval` ("registered, but the user needs to
    /// take action in System Settings"). Surface a notice in that case so the
    /// toggle snapping back is explained.
    static func needsApprovalNotice(enabling: Bool, status: SMAppService.Status) -> Bool {
        enabling && status == .requiresApproval
    }
}

@MainActor
private enum SettingsButtonRole {
    case standard
    case prominent
    case destructive
}

/// Rounded inset background for a group of setting rows; reapplies its
/// layer colors on appearance changes so light/dark switches stay correct.
@MainActor
private final class SettingsGroupBoxView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        applyBackgroundColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyBackgroundColors()
    }

    private func applyBackgroundColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.65).cgColor
            layer?.backgroundColor = NSColor.textBackgroundColor.withAlphaComponent(0.42).cgColor
        }
    }
}

@MainActor
private final class SettingsSwitch: NSSwitch {
    private let onChange: (Bool) -> Void

    init(onChange: @escaping (Bool) -> Void) {
        self.onChange = onChange
        super.init(frame: .zero)
        target = self
        action = #selector(changed)
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func changed() {
        onChange(state == .on)
    }
}

@MainActor
private final class SettingsPopUpButton: NSPopUpButton {
    private let onChange: (Int) -> Void

    init(options: [String], selectedIndex: Int, onChange: @escaping (Int) -> Void) {
        self.onChange = onChange
        super.init(frame: .zero, pullsDown: false)
        addItems(withTitles: options)
        if itemArray.indices.contains(selectedIndex) {
            selectItem(at: selectedIndex)
        }
        target = self
        action = #selector(changed)
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func changed() {
        onChange(indexOfSelectedItem)
    }
}

@MainActor
private final class SettingsButton: NSButton {
    private let onPress: (SettingsButton) -> Void

    init(
        title: String,
        onPress: @escaping (SettingsButton) -> Void
    ) {
        self.onPress = onPress
        super.init(frame: .zero)
        self.title = title
        target = self
        action = #selector(press)
        translatesAutoresizingMaskIntoConstraints = false
        setButtonType(.momentaryPushIn)
        isBordered = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func press() {
        onPress(self)
    }
}

@MainActor
private extension NSFont {
    static var body: NSFont {
        NSFont.systemFont(ofSize: NSFont.systemFontSize)
    }

    static var mediumBody: NSFont {
        NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
    }

    static var callout: NSFont {
        NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
    }

    static var sectionTitle: NSFont {
        NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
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

/// Top-down coordinates for the Settings page, so scroll offsets count from
/// the top.
private final class SettingsDocumentView: NSView {
    override var isFlipped: Bool { true }
}
