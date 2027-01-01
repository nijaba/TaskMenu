import AppKit
import ServiceManagement

/// The tabs of the Settings window, in toolbar order. Add a case here and a
/// controller in `makeViewController` to add a pane.
enum SettingsPane: String, CaseIterable, Sendable {
    case general
    case tasks
    case account
    case sync
    case about

    var title: String {
        switch self {
        case .general: "General"
        case .tasks: "Tasks"
        case .account: "Account"
        case .sync: "Sync"
        case .about: "About"
        }
    }

    var symbolName: String {
        switch self {
        case .general: "gearshape"
        case .tasks: "checklist"
        case .account: "person.crop.circle"
        case .sync: "arrow.triangle.2.circlepath"
        case .about: "info.circle"
        }
    }

    @MainActor
    func makeViewController(context: SettingsPaneContext) -> SettingsPaneViewController {
        switch self {
        case .general:
            GeneralSettingsViewController(
                appState: context.appState,
                launchAtLoginService: context.launchAtLoginService
            )
        case .tasks:
            TasksSettingsViewController(appState: context.appState)
        case .account:
            AccountSettingsViewController(appState: context.appState)
        case .sync:
            SyncSettingsViewController(appState: context.appState)
        case .about:
            AboutSettingsViewController(appState: context.appState)
        }
    }
}

/// What the panes are built from.
@MainActor
struct SettingsPaneContext {
    let appState: AppState
    let launchAtLoginService: any LaunchAtLoginServicing
}

/// Base for the panes: builds its rows once, then keeps them current. Every
/// row registers a refresh closure that copies state into its control; those
/// closures run inside observation tracking, so whatever state they read is
/// what the pane follows, with no separate list to keep in sync.
@MainActor
class SettingsPaneViewController: NSViewController {
    let appState: AppState
    /// Called when the pane's rows may have changed height.
    var onContentSizeChange: (() -> Void)?
    private let observer = TaskMenuAppStateObserver()
    private var refreshers: [() -> Void] = []
    private var formView: SettingsFormView?
    private weak var versionView: NSView?
    private var versionClicks = VersionClicks()
    private var versionMonitor: Any?
    /// The tallest a pane gets before it scrolls, which only several accounts
    /// can reach. Tests replace it.
    static var maximumContentHeight: () -> CGFloat = {
        let screenHeight = NSScreen.main?.visibleFrame.height ?? 800
        // The title bar with the tabs, and some room around the window.
        return max(300, screenHeight - 140)
    }

    init(appState: AppState) {
        self.appState = appState
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The pane's sections, top to bottom. Called once.
    func makeSections() -> [NSView] { [] }

    override func loadView() {
        let form = SettingsFormView(sections: makeSections())
        form.translatesAutoresizingMaskIntoConstraints = false
        formView = form
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        TaskMenuAppKit.configureTaskListScrollIndicators(scrollView)
        scrollView.verticalScrollElasticity = .none
        scrollView.documentView = form
        let clip = scrollView.contentView
        NSLayoutConstraint.activate([
            form.topAnchor.constraint(equalTo: clip.topAnchor),
            form.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            form.widthAnchor.constraint(equalTo: clip.widthAnchor),
            form.heightAnchor.constraint(greaterThanOrEqualTo: clip.heightAnchor)
        ])
        view = scrollView
        observer.observe({ [weak self] in self?.refresh() }, onChange: {})
        view.setFrameSize(contentSize)
    }

    var contentSize: NSSize {
        loadViewIfNeeded()
        guard let formView else { return view.fittingSize }
        let size = formView.contentSize
        return NSSize(width: size.width, height: min(size.height, Self.maximumContentHeight()))
    }

    /// The window is about to be shown anew.
    func prepareForOpening() {}

    /// Copies the current state into every row.
    func refresh() {
        refreshers.forEach { $0() }
        onContentSizeChange?()
    }

    func onRefresh(_ refresher: @escaping () -> Void) {
        refreshers.append(refresher)
    }

    // MARK: - Rows

    func switchRow(
        _ title: String,
        detail: String = "",
        isOn: @escaping () -> Bool,
        onChange: @escaping (Bool) -> Void
    ) -> SettingsRowView {
        let toggle = SettingsSwitch(title: title, help: detail, onChange: onChange)
        onRefresh { toggle.state = isOn() ? .on : .off }
        return SettingsRowView(title: title, detail: detail, control: toggle)
    }

    func popUpRow(
        _ title: String,
        detail: String = "",
        options: [String],
        selectedIndex: @escaping () -> Int?,
        onChange: @escaping (Int) -> Void
    ) -> SettingsRowView {
        let popUp = SettingsPopUpButton(title: title, help: detail, options: options, onChange: onChange)
        onRefresh { popUp.selectItem(at: selectedIndex() ?? 0) }
        return SettingsRowView(title: title, detail: detail, control: popUp)
    }

    /// The hidden switch under the version number, which five clicks on
    /// `version` bring up, already on. Off, it goes again.
    func settingsListRow(clicksOn version: NSView) -> SettingsRowView {
        let sync = appState.settingsSync
        versionView = version
        let row = switchRow(
            SettingsSyncPresentation.showListTitle, isOn: { sync.showsList }, onChange: { sync.showsList = $0 }
        )
        onRefresh {
            row.isHidden = !sync.showsList
            row.detailText = SettingsSyncPresentation.showListNote(of: sync)
        }
        return row
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        guard versionView != nil, versionMonitor == nil else { return }
        // A selectable label takes its clicks before any gesture on it.
        versionMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, let versionView, event.window === versionView.window,
                  versionView.bounds.contains(versionView.convert(event.locationInWindow, from: nil))
            else { return event }
            versionClicked()
            return event
        }
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        versionMonitor.map(NSEvent.removeMonitor)
        versionMonitor = nil
    }

    func versionClicked(at now: Date = Date()) {
        if versionClicks.click(at: now) { appState.settingsSync.showsList = true }
    }

    /// Shows `alert` as a sheet on the Settings window.
    func present(_ alert: NSAlert, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        if let window = view.window {
            alert.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(alert.runModal())
        }
    }
}

// MARK: - General

@MainActor
private final class GeneralSettingsViewController: SettingsPaneViewController {
    private let launchAtLoginService: any LaunchAtLoginServicing

    init(appState: AppState, launchAtLoginService: any LaunchAtLoginServicing) {
        self.launchAtLoginService = launchAtLoginService
        super.init(appState: appState)
    }

    override func makeSections() -> [NSView] {
        let recorder = ShortcutRecorderButton(
            shortcut: appState.globalShortcut,
            accessibilityLabel: "Keyboard shortcut"
        )
        recorder.onChange = { [appState] in appState.setGlobalShortcut($0) }
        let shortcutRow = SettingsRowView(title: "Keyboard shortcut", control: recorder)
        // A refused combination (macOS's own, or another app's) leaves the
        // previous one and says why under the title.
        onRefresh { [appState] in
            if recorder.shortcut != appState.globalShortcut { recorder.shortcut = appState.globalShortcut }
            shortcutRow.detailText = appState.globalShortcutRefusal?.message
                ?? "Opens and pins TaskMenu from any app, or closes it."
            shortcutRow.detailColor = appState.globalShortcutRefusal == nil ? .secondaryLabelColor : .systemRed
        }

        var sections: [NSView] = [
            SettingsSectionView(rows: [
                switchRow(
                    "Launch at login",
                    isOn: { [launchAtLoginService] in launchAtLoginService.status == .enabled },
                    onChange: { [weak self] in self?.setLaunchAtLogin($0) }
                ),
                popUpRow(
                    "Show in menu bar",
                    detail: "The number of tasks next to the menu bar icon.",
                    options: MenuBarCounterMode.allCases.map(\.title),
                    selectedIndex: { [appState] in
                        MenuBarCounterMode.allCases.firstIndex(of: appState.menuBarCounterMode)
                    },
                    onChange: { [appState] index in
                        guard MenuBarCounterMode.allCases.indices.contains(index) else { return }
                        appState.menuBarCounterMode = MenuBarCounterMode.allCases[index]
                    }
                ),
                switchRow(
                    "Scheduled task notifications",
                    detail: "A reminder at 9 AM on the day a task is scheduled.",
                    isOn: { [appState] in appState.dueDateNotificationsEnabled },
                    onChange: { [appState] in appState.dueDateNotificationsEnabled = $0 }
                ),
                shortcutRow
            ])
        ]
        // Only the direct download updates itself (guideline 2.4.5(vii)).
        #if DIRECT_DOWNLOAD_BUILD
        sections.append(updatesSection())
        #endif
        return sections
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try launchAtLoginService.register()
            } else {
                try launchAtLoginService.unregister()
            }

            // register() can return without throwing while the login item is
            // held at .requiresApproval; without a nudge the toggle silently
            // snaps back on the refresh below.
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

        // The switch follows the service's actual status.
        refresh()
    }

    private func presentLaunchAtLoginNotice(style: NSAlert.Style, title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Open Login Items Settings")
        present(alert) { [launchAtLoginService] response in
            if response == .alertSecondButtonReturn {
                launchAtLoginService.openSystemSettingsLoginItems()
            }
        }
    }

    #if DIRECT_DOWNLOAD_BUILD
    /// Sparkle shows the result of a check, and the update itself, in its own
    /// window.
    private func updatesSection() -> NSView {
        let updates = SoftwareUpdateService.shared
        let checkButton = SettingsButton(title: "Check Now") { updates.checkForUpdates() }
        onRefresh { checkButton.isEnabled = updates.canCheckForUpdates }
        let version = SettingsRowView(title: "Version \(appState.currentAppVersionDisplay)", control: checkButton)
        return SettingsSectionView(title: "Updates", rows: [
            switchRow(
                "Automatically check for updates",
                isOn: { updates.automaticallyChecksForUpdates },
                onChange: { updates.automaticallyChecksForUpdates = $0 }
            ),
            version,
            settingsListRow(clicksOn: version.titleView)
        ])
    }
    #endif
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

// MARK: - Tasks

@MainActor
private final class TasksSettingsViewController: SettingsPaneViewController {
    override func makeSections() -> [NSView] {
        [
            SettingsSectionView(title: "Appearance", rows: [
                switchRow(
                    "Reduce transparency",
                    detail: "Uses a solid background behind your tasks.",
                    isOn: { [appState] in appState.reduceTransparency },
                    onChange: { [appState] in appState.reduceTransparency = $0 }
                ),
                popoverSizeRow()
            ]),
            SettingsSectionView(title: "Notes", rows: [
                switchRow(
                    "Show notes in the task list",
                    detail: "One line of a task's notes under its title.",
                    isOn: { [appState] in appState.notesPreviewEnabled },
                    onChange: { [appState] in appState.notesPreviewEnabled = $0 }
                ),
                switchRow(
                    "Format notes as Markdown",
                    detail: "Shows headings, lists, links and code with formatting.",
                    isOn: { [appState] in appState.markdownNotesEnabled },
                    onChange: { [appState] in appState.markdownNotesEnabled = $0 }
                )
            ])
        ]
    }

    private func popoverSizeRow() -> SettingsRowView {
        let title = "Popover size"
        let detail = "Drag the sides, the bottom or a bottom corner to make it bigger."
        let button = SettingsButton(title: "Reset") { [appState] in appState.resetPopoverSizes() }
        button.setAccessibilityLabel("Reset popover size")
        button.setAccessibilityHelp(detail)
        onRefresh { [appState] in button.isEnabled = appState.hasCustomPopoverSize }
        return SettingsRowView(title: title, detail: detail, control: button)
    }
}

// MARK: - Account

@MainActor
private final class AccountSettingsViewController: SettingsPaneViewController {
    private let accountsStack = NSStackView()
    /// What `accountsStack` was last built from. It is rebuilt only when this
    /// changes, so an unrelated change never takes the keyboard from a name.
    private var shownAccounts: [AccountSummary] = []
    private var shownIsAdding = false

    override func makeSections() -> [NSView] {
        let single = singleAccountSection()

        accountsStack.orientation = .vertical
        accountsStack.alignment = .leading
        accountsStack.translatesAutoresizingMaskIntoConstraints = false

        let addButton = SettingsButton(title: "Add Account…") { [appState] in
            Task { await appState.addAccount() }
        }
        addButton.image = TaskMenuAppKit.symbol("plus", pointSize: 11)
        addButton.imagePosition = .imageLeading
        let disconnectAll = SettingsButton(title: "Disconnect All…") { [weak self] in self?.confirmDisconnect() }
        disconnectAll.hasDestructiveAction = true
        let buttonRow = NSStackView(views: [addButton, TaskMenuAppKit.spacer(), disconnectAll])
        buttonRow.translatesAutoresizingMaskIntoConstraints = false
        // Why the last Add Account failed, under the button.
        let error = SettingsRowView.detailLabel("")
        error.textColor = .systemRed
        error.preferredMaxLayoutWidth = SettingsFormMetrics.groupWidth
        let actions = NSStackView(views: [buttonRow, error])
        actions.orientation = .vertical
        actions.alignment = .leading
        actions.spacing = 8
        actions.translatesAutoresizingMaskIntoConstraints = false
        buttonRow.widthAnchor.constraint(equalTo: actions.widthAnchor).isActive = true

        onRefresh { [weak self, appState] in
            let isConnected = appState.isSignedIn && !appState.isDemoMode && !appState.accounts.isEmpty
            let hasSeveral = isConnected && appState.accounts.count > 1
            single.isHidden = hasSeveral
            self?.accountsStack.isHidden = !hasSeveral
            self?.showAccounts(hasSeveral ? appState.accounts : [])
            actions.isHidden = !isConnected
            addButton.title = appState.isAddingAccount ? "Waiting for Google…" : "Add Account…"
            addButton.isEnabled = !appState.isAddingAccount
            disconnectAll.isHidden = !hasSeveral
            disconnectAll.isEnabled = !appState.isDisconnecting
            error.stringValue = appState.accountErrorMessage ?? ""
            error.isHidden = error.stringValue.isEmpty
        }
        return [single, accountsStack, actions]
    }

    private func singleAccountSection() -> NSView {
        let button = SettingsButton(title: "") { [weak self] in
            guard let self else { return }
            // Demo mode holds no credentials, so there is nothing to revoke.
            if appState.isDemoMode {
                appState.exitDemoMode()
            } else {
                confirmDisconnect()
            }
        }
        let row = SettingsRowView(
            title: "",
            image: TaskMenuAppKit.symbol("person.crop.circle.fill", pointSize: 28),
            control: button
        )
        onRefresh { [appState] in
            if appState.isDemoMode {
                row.title = "Demo mode"
                row.detailText = "Sample data. Nothing is saved or sent to Google."
            } else if appState.isSignedIn {
                row.title = appState.googleAccountProfile?.displayEmail ?? "Google Account"
                row.detailText = "Connected to Google Tasks"
            } else {
                row.title = "Not signed in"
                row.detailText = "Click the menu bar icon to sign in with Google."
            }
            button.title = appState.isDemoMode
                ? "Exit Demo"
                : appState.isDisconnecting ? "Disconnecting…" : "Disconnect…"
            button.hasDestructiveAction = !appState.isDemoMode
            button.isHidden = !appState.isSignedIn
            button.isEnabled = !appState.isDisconnecting
        }
        return SettingsSectionView(title: "Google Account", rows: [row])
    }

    /// Several accounts: one row each, in the user's order.
    private func showAccounts(_ accounts: [AccountSummary]) {
        let isAdding = appState.isAddingAccount
        guard accounts != shownAccounts || isAdding != shownIsAdding else { return }
        shownAccounts = accounts
        shownIsAdding = isAdding
        accountsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard !accounts.isEmpty else { return }
        let list = SettingsAccountsListView(
            accounts: accounts,
            makeRow: { [weak self] account in
                self?.accountRow(account, accountCount: accounts.count) ?? NSView()
            },
            onMove: { [appState] accountID, index in
                appState.moveAccount(accountID, to: index)
            }
        )
        accountsStack.addArrangedSubview(SettingsSectionView(
            title: "Google Accounts",
            rows: [SettingsCustomRowView(list, insets: NSEdgeInsets())],
            footer: "Drag to reorder. The default account is the one the widget shows."
        ))
    }

    /// One account among several: its email, whether it is the default or
    /// needs to sign in again, its look, and its actions.
    private func accountRow(_ account: AccountSummary, accountCount: Int) -> NSView {
        let handle = NSImageView(image: TaskMenuAppKit.symbol("line.3.horizontal", pointSize: 11) ?? NSImage())
        handle.contentTintColor = .tertiaryLabelColor
        handle.setAccessibilityElement(false)
        handle.setContentHuggingPriority(.required, for: .horizontal)

        let title = TaskMenuAppKit.label(account.email ?? "Google Account")
        title.lineBreakMode = .byTruncatingMiddle
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let status = SettingsRowView.detailLabel(
            account.needsSignIn ? "Needs to sign in again" : account.isDefault ? "Default" : ""
        )
        status.textColor = account.needsSignIn ? .systemRed : .secondaryLabelColor
        status.isHidden = status.stringValue.isEmpty

        // The look sits under the email: icon, color, then short name.
        let look = NSStackView(views: [
            AccountIconButton(
                iconName: account.iconName ?? AccountIcon.defaultName,
                colorHex: account.colorHex
            ) { [appState] name in
                appState.setAccountIcon(name, for: account.id)
            },
            colorWell(for: account),
            shortNameField(for: account)
        ])
        look.spacing = 6

        let text = NSStackView(views: [title, status, look])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        text.setCustomSpacing(6, after: status.isHidden ? title : status)

        let row = NSStackView(views: [handle, text, TaskMenuAppKit.spacer()])
        row.spacing = 8
        if account.needsSignIn {
            let signIn = SettingsButton(title: "Sign In Again") { [appState] in
                Task { await appState.reauthenticateAccount(account.id) }
            }
            signIn.isEnabled = !appState.isAddingAccount
            row.addArrangedSubview(signIn)
        }
        row.addArrangedSubview(actionsMenu(for: account, accountCount: accountCount))
        let inset = SettingsFormMetrics.rowInset
        row.edgeInsets = NSEdgeInsets(top: 0, left: inset, bottom: 0, right: inset)
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    private func actionsMenu(for account: AccountSummary, accountCount: Int) -> NSView {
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
        actions.append(nil)
        actions.append(.init(title: "Remove…", isDestructive: true) { [weak self] in
            self?.confirmRemove(account)
        })
        return SettingsActionsMenuButton(
            accessibilityLabel: "Actions for \(account.email ?? "Google Account")",
            actions: actions
        )
    }

    /// The account's color, shown wherever two or more accounts meet.
    private func colorWell(for account: AccountSummary) -> NSView {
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
    private func shortNameField(for account: AccountSummary) -> NSView {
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

    private func confirmRemove(_ account: AccountSummary) {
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

        present(alert) { [appState] response in
            guard response == .alertFirstButtonReturn else { return }
            Task { await appState.removeAccount(account.id) }
        }
    }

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
        present(alert) { [appState] response in
            guard response == .alertFirstButtonReturn else { return }
            Task { await appState.disconnectGoogleAccount() }
        }
    }
}

// MARK: - Sync

/// Taking the settings to other devices.
@MainActor
private final class SyncSettingsViewController: SettingsPaneViewController {
    private let syncStatus = NSStackView()
    /// The titles and colors `syncStatus` was last built from.
    private var shownSyncStatus: [String]?

    /// A switch, the account that holds the list when there are several, how
    /// the sync is going, and deleting the list.
    override func makeSections() -> [NSView] {
        let sync = appState.settingsSync
        let toggle = SettingsSwitch(title: "Sync settings between devices", help: "") { [appState] isOn in
            if isOn, let account = appState.settingsSyncAccounts.first {
                sync.turnOn(accountID: account.id)
            } else {
                sync.turnOff()
            }
        }
        let accountPopUp = SettingsPopUpButton(title: "Keep them in", help: "", options: []) { [appState] index in
            let accounts = appState.settingsSyncAccounts
            guard accounts.indices.contains(index) else { return }
            sync.turnOn(accountID: accounts[index].id)
        }
        let accountRow = SettingsRowView(title: "Keep them in", control: accountPopUp)
        syncStatus.orientation = .vertical
        syncStatus.alignment = .leading
        syncStatus.spacing = 6
        onRefresh { [weak self, appState] in
            let accounts = appState.settingsSyncAccounts
            toggle.state = sync.isOn ? .on : .off
            toggle.isEnabled = sync.isOn || !accounts.isEmpty
            let names = accounts.map(\.displayName)
            if accountPopUp.itemTitles != names {
                accountPopUp.removeAllItems()
                accountPopUp.addItems(withTitles: names)
            }
            // `addItems` drops a name that is there already.
            if accountPopUp.numberOfItems == accounts.count {
                for (item, account) in zip(accountPopUp.itemArray, accounts) {
                    item.image = AccountBadge.icon(of: account)
                    item.alwaysShowsImage()
                }
            }
            accountPopUp.selectItem(at: accounts.firstIndex { $0.id == sync.accountID } ?? -1)
            accountRow.isHidden = !sync.isOn || accounts.count < 2
            self?.showSyncStatus()
        }
        return [SettingsSectionView(title: "Settings Sync", rows: [
            SettingsRowView(title: "Sync settings between devices", control: toggle),
            accountRow,
            SettingsCustomRowView(syncStatus)
        ])]
    }

    private func showSyncStatus() {
        let sync = appState.settingsSync
        let accounts = appState.settingsSyncAccounts
        // Not while a sign-in's account ID is still being looked up.
        let needsSignIn = !sync.isOn && appState.accounts.allSatisfy(\.needsSignIn)
        let lines: [(text: String, color: NSColor)] = [
            (SettingsSyncPresentation.status(of: sync), NSColor.secondaryLabelColor),
            (needsSignIn ? "Sign in with Google to turn this on." : nil, NSColor.secondaryLabelColor),
            (SettingsSyncPresentation.mistakes(of: sync), NSColor.systemRed),
            (SettingsSyncPresentation.clashes(of: sync), NSColor.systemRed)
        ].compactMap { text, color in text.map { ($0, color) } }
        let hasClashes = !sync.viewClashes.isEmpty
        let deletable = accounts.filter { SettingsSyncPresentation.canDeleteList(of: $0.id, in: sync) }

        // Rebuilt only when it says something else, so the keyboard stays
        // where it is.
        let shown = lines.map(\.text) + ["\(hasClashes)", "\(accounts.count > 1)"]
            + deletable.map { "\($0.id) \($0.displayName) \($0.iconName ?? "") \($0.colorHex ?? "")" }
        guard shown != shownSyncStatus else { return }
        shownSyncStatus = shown
        syncStatus.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (text, color) in lines {
            let line = SettingsRowView.detailLabel(text)
            line.textColor = color
            line.preferredMaxLayoutWidth = SettingsFormMetrics.groupWidth - 2 * SettingsFormMetrics.rowInset
            syncStatus.addArrangedSubview(line)
        }
        if hasClashes {
            syncStatus.addArrangedSubview(SettingsButton(title: "Choose…") { [weak self] in
                self?.chooseBetweenViews()
            })
        }
        for account in deletable {
            let name = accounts.count > 1 ? " from \(account.displayName)" : ""
            let button = SettingsButton(title: "Delete Synced Settings\(name)…") { [weak self] in
                self?.confirmDeleteSettingsList(accountID: account.id)
            }
            button.hasDestructiveAction = true
            if accounts.count > 1 {
                button.image = AccountBadge.icon(of: account)
                button.imagePosition = .imageLeading
                button.imageHugsTitle = true
            }
            syncStatus.addArrangedSubview(button)
        }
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
        present(alert) { [appState] response in
            guard response == .alertFirstButtonReturn else { return }
            Task { await appState.settingsSync.deleteList(accountID: accountID) }
        }
    }
}

// MARK: - About

@MainActor
private final class AboutSettingsViewController: SettingsPaneViewController {
    #if !APP_STORE_BUILD
    private let coffeeURL = URL(string: "https://buymeacoffee.com/crazytan")!
    #endif
    private let discordURL = URL(string: "https://discord.gg/2QaR8xVJJm")!
    private let githubURL = URL(string: "https://github.com/crazytan/TaskMenu")!

    override func makeSections() -> [NSView] {
        let version = versionLabel()
        let settingsList = SettingsSectionView(rows: [settingsListRow(clicksOn: version)])
        onRefresh { [appState] in settingsList.isHidden = !appState.settingsSync.showsList }
        var sections: [NSView] = [identityView(version: version), settingsList]
        // Guideline 3.1.1: donations must use In-App Purchase, so Mac App
        // Store builds drop this section.
        #if !APP_STORE_BUILD
        sections.append(SettingsSectionView(rows: [
            SettingsRowView(
                title: "Support TaskMenu",
                detail: "TaskMenu is free and open source, built with help from its contributors. Tips help keep it going.",
                control: SettingsButton(title: "Buy Me a Coffee") { [coffeeURL] in
                    NSWorkspace.shared.open(coffeeURL)
                }
            )
        ]))
        #endif
        return sections
    }

    private func versionLabel() -> NSTextField {
        // Selectable, so the version can be pasted into a bug report.
        let version = TaskMenuAppKit.label(
            "Version \(appState.currentAppVersionDisplay)",
            color: .secondaryLabelColor
        )
        version.isSelectable = true
        return version
    }

    private func identityView(version: NSTextField) -> NSView {
        let icon = NSImageView(image: NSApplication.shared.applicationIconImage)
        icon.setAccessibilityElement(false)
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 72),
            icon.heightAnchor.constraint(equalToConstant: 72)
        ])
        let name = TaskMenuAppKit.label("TaskMenu", font: .systemFont(ofSize: 20, weight: .semibold))

        let stack = NSStackView(views: [icon, name, version])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 4
        stack.setCustomSpacing(8, after: icon)
        #if APP_STORE_BUILD
        let updates = SettingsRowView.detailLabel("Updates are delivered through the Mac App Store.")
        stack.addArrangedSubview(updates)
        #endif

        let links = NSStackView(views: [
            SettingsButton(link: "Support", symbolName: "questionmark.circle", url: Constants.supportURL),
            SettingsButton(link: "Discord", symbolName: "bubble.left.and.bubble.right", url: discordURL),
            SettingsButton(link: "GitHub", symbolName: "chevron.left.forwardslash.chevron.right", url: githubURL),
            SettingsButton(link: "Privacy", symbolName: "hand.raised", url: Constants.privacyURL)
        ])
        links.spacing = 20
        if let last = stack.arrangedSubviews.last { stack.setCustomSpacing(16, after: last) }
        stack.addArrangedSubview(links)
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }
}
