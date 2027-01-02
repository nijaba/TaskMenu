import Adwaita
import CAdwaita
import Foundation

/// Settings, in a window of its own with the tabs, names and order the Mac's
/// has. What Ubuntu does differently: the icon in the top bar can be turned
/// off, and the keys are listed here, as there is no menu bar to name them.
@MainActor
final class SettingsWindow {
    private static let width = 480
    let window: ApplicationWindow
    private let state: AppState
    private let desktop: DesktopPresence
    private let login = Switch()
    private let loginNote = SettingsWindow.text().cssClass(.error)
    private let reminders = Switch()
    private let icon = Switch()
    private let iconNote = SettingsWindow.text().cssClass(.dimLabel)
    private let iconCount = DropDown(strings: MenuBarCounterMode.allCases.map(\.title))
    private let frost = Switch()
    private let frostNote = SettingsWindow.text().cssClass(.dimLabel)
    private let notes = Switch()
    private let markdown = Switch()
    private let panelSize = Button(label: "Reset")
    private let pages = ViewStack()
    private let shortcut: DesktopShortcut?
    private lazy var shortcutButton = ShortcutButton { [state] in state.setGlobalShortcut($0) }
    private let shortcutNote = SettingsWindow.text()
    private let shortcutKeepsOpen = Switch()
    private let sync = Switch()
    private let syncAccountButton = Button()
    private let syncAccountName = Label("")
    private let syncAccountBadge = AccountBadge(iconName: nil, colorHex: nil)
    private lazy var syncAccount = Self.row("Keep them in", syncAccountButton)
    private let syncStatus = SettingsWindow.text().cssClass(.dimLabel)
    private let syncMistakes = SettingsWindow.text().cssClass(.error)
    private let clashes = SettingsWindow.text().cssClass(.error)
    private let choose = Button(label: "Choose…").halign(.start)
    private let deletions = Box(orientation: .vertical, spacing: 6)
    private var deletionButtons: [Widget] = []
    private let settingsList = Switch()
    private let settingsListNote = SettingsWindow.text().cssClass(.dimLabel)
    private let accounts: AccountsSection
    private let updates: UpdatesSection
    private let openShortcuts: @MainActor (Widget) -> Void
    private var observing: Observing?
    private var isShowing = false

    init(
        application: Application, state: AppState, desktop: DesktopPresence, shortcut: DesktopShortcut?,
        openShortcuts: @escaping @MainActor (Widget) -> Void
    ) {
        self.state = state
        self.shortcut = shortcut
        self.desktop = desktop
        self.openShortcuts = openShortcuts
        accounts = AccountsSection(state: state)
        updates = UpdatesSection(state: state)
        window = ApplicationWindow(application: application, title: "TaskMenu Settings", width: Self.width, height: 640)
        window.setSizeRequest(width: 340, height: 300)
        add(.general, [makeGeneral(), updates.widget], icon: "preferences-system-symbolic")
        add(.tasks, makeTasks(), icon: "view-list-symbolic")
        add(.account, [accounts.widget], icon: "avatar-default-symbolic")
        add(.sync, [makeSyncSection()], icon: "emblem-synchronizing-symbolic")
        add(.about, [UpdatesSection.makeAbout(state: state), makeKeys(), UpdatesSection.makeSupport { [desktop] in desktop.openSupport(nil) }], icon: "help-about-symbolic")
        let tabs = ViewSwitcher()
        tabs.stack = pages
        let header = HeaderBar()
        header.titleWidget = tabs
        window.setContent(ToolbarView(content: pages, topBar: header))
        for keys in ["Escape", "<Control>w"] {
            window.addKeyboardShortcut(keys) { [weak self] in
                self?.window.close()
                return true
            }
        }
    }

    /// Over `parent`, which it stays in front of, if there is one.
    func present(over parent: ApplicationWindow?, token: String?, onClosed: @escaping @MainActor () -> Void) {
        window.onCloseRequest { [weak self] in
            self?.observing?.stop()
            onClosed()
            return false
        }
        window.transientFor = parent
        observing = Observing { [weak self] in self?.show() }
        window.present(token: token)
    }

    private func show() {
        guard state.isSignedIn else {
            // Not from inside the observation of the change.
            Task { self.window.close() }
            return
        }
        isShowing = true
        defer { isShowing = false }
        showGeneral()
        showSync()
        accounts.show()
        updates.show()
    }

    // MARK: - Tabs

    enum Page: String, CaseIterable {
        case general, tasks, account, sync, about
    }

    func open(_ page: Page) { pages.visibleChildName = page.rawValue }

    private func add(_ page: Page, _ parts: [Widget], icon: String) {
        let box = Box(orientation: .vertical, spacing: 18).margins(16)
        box.appendAll(parts)
        let scroll = ScrolledWindow(child: box)
        scroll.setPolicy(horizontal: .never, vertical: .automatic)
        _ = pages.addTitledWithIcon(scroll, name: page.rawValue, title: page.rawValue.capitalized, iconName: icon)
    }

    // MARK: - Parts of a page

    static func text() -> Label {
        let label = Label("").cssClass(.caption)
        label.wrap = true
        label.xalign = 0
        return label
    }

    static func note(_ text: String) -> Label {
        let label = Self.text().cssClass(.dimLabel)
        label.text = text
        return label
    }

    static func section(_ title: String, _ parts: [Widget]) -> Widget {
        let section = Box(orientation: .vertical, spacing: 8)
        section.append(Label(title).halign(.start).cssClass(.heading))
        section.appendAll(parts)
        return section
    }

    /// Rows in one frame.
    static func group(_ rows: [Widget]) -> ListBox {
        let list = ListBox().cssClass(.boxedList)
        list.selectionMode = .none
        for row in rows { list.append(listRow(row)) }
        return list
    }

    static func listRow(_ content: Widget) -> ListBoxRow {
        let row = ListBoxRow()
        row.activatable = false
        row.child = content
        return row
    }

    /// A title with its control at the end, and `note` under the title.
    static func row(_ title: String, _ control: Widget, note: Widget? = nil) -> Box {
        let row = Box(orientation: .horizontal, spacing: 12)
        row.setMargins(8)
        row.marginStart = 12
        row.marginEnd = 12
        let label = Label(title).halign(.start)
        label.wrap = true
        label.xalign = 0
        let texts = Box(orientation: .vertical, spacing: 2).hexpand().valign(.center)
        texts.append(label)
        if let note { texts.append(note) }
        row.appendAll([texts, control.valign(.center)])
        control.setAccessibleLabel(title)
        return row
    }

    // MARK: - General and Tasks

    private func makeGeneral() -> Widget {
        follow(login) { $0.desktop.setStartsAtLogin($1) }
        follow(reminders) { $0.state.dueDateNotificationsEnabled = $1 }
        follow(shortcutKeepsOpen) { $0.state.shortcutKeepsPopoverOpen = $1 }
        follow(icon) { $0.desktop.wantsIcon = $1 }
        iconCount.onSelectedChanged { [weak self] in
            guard let self, !isShowing, let index = iconCount.selectedIndex else { return }
            desktop.iconCount = MenuBarCounterMode.allCases[index]
        }
        let remindersNote = Self.note(
            "A reminder at 9 AM on the day a task is scheduled, " + (ReminderTimer.isPossible ? "even when TaskMenu is closed." : "while TaskMenu is running.")
        )
        return Self.group([
            Self.row("Launch at login", login, note: loginNote),
            Self.row("Icon in the top bar", icon, note: iconNote),
            Self.row("Show in top bar", iconCount, note: Self.note("The number of tasks next to the icon.")),
            Self.row("Scheduled task notifications", reminders, note: remindersNote),
            Self.row("Keyboard shortcut", shortcutButton.button, note: shortcutNote),
            Self.row(
                "Keep open when opened with the shortcut", shortcutKeepsOpen,
                note: Self.note("TaskMenu then stays open until you press the shortcut again, or click its icon or the pin.")
            ),
        ])
    }

    private func makeTasks() -> [Widget] {
        follow(frost) { $0.desktop.wantsFrost = $1 }
        follow(notes) { $0.state.notesPreviewEnabled = $1 }
        follow(markdown) { $0.state.markdownNotesEnabled = $1 }
        panelSize.onClicked { [state] in state.resetPopoverSizes() }
        return [
            Self.section("Appearance", [Self.group([
                Self.row("Frosted background (experimental)", frost, note: frostNote),
                Self.row(
                    "Panel size", panelSize,
                    note: Self.note("Drag the sides, the bottom or a bottom corner of the panel under the icon to make it bigger.")
                ),
            ])]),
            Self.section("Notes", [Self.group([
                Self.row(
                    "Show notes in the task list", notes, note: Self.note("The start of a task's notes under its title.")
                ),
                Self.row(
                    "Format notes as Markdown", markdown,
                    note: Self.note("Shows headings, lists, links and code with formatting.")
                ),
            ])]),
        ]
    }

    /// Runs `change` for a click, and not when `show` sets the switch.
    private func follow(_ control: Switch, _ change: @escaping @MainActor (SettingsWindow, Bool) -> Void) {
        control.onActiveChanged { [weak self] (isOn: Bool) in
            guard let self, !isShowing else { return }
            change(self, isOn)
        }
    }

    private func showGeneral() {
        login.active = desktop.startsAtLogin
        loginNote.visible = desktop.loginError != nil
        loginNote.text = desktop.loginError ?? ""
        reminders.active = state.dueDateNotificationsEnabled
        icon.active = desktop.wantsIcon
        iconNote.visible = !desktop.isIconShown
        iconNote.text = desktop.wantsIcon
            ? "This desktop shows no such icons now, so closing the window ends TaskMenu."
            : "Closing the window ends TaskMenu."
        iconCount.selected = MenuBarCounterMode.allCases.firstIndex(of: desktop.iconCount) ?? 0
        iconCount.sensitive = desktop.wantsIcon
        let hasAddOn = shortcut?.isPossible ?? false
        frost.active = desktop.wantsFrost && hasAddOn
        frost.sensitive = hasAddOn
        frostNote.text = hasAddOn
            ? "Windows are see-through. This can flicker or leave marks on some screens."
            : "This needs TaskMenu's add-on for GNOME."
        notes.active = state.notesPreviewEnabled
        markdown.active = state.markdownNotesEnabled
        panelSize.sensitive = state.hasCustomPopoverSize
        shortcutKeepsOpen.active = state.shortcutKeepsPopoverOpen
        // Only the panel closes when something else is clicked.
        shortcutKeepsOpen.sensitive = hasAddOn && desktop.isPanelShown
        shortcutButton.show(state.globalShortcut)
        shortcutButton.button.sensitive = hasAddOn
        shortcutButton.button.tooltipText = "Click to choose other keys, or press Backspace for none"
        let isTaken = state.globalShortcutRefusal != nil || shortcut?.isTaken ?? false
        shortcutNote.setClass("error", hasAddOn && isTaken)
        shortcutNote.setClass("dim-label", !hasAddOn || !isTaken)
        shortcutNote.text = !hasAddOn ? "This needs TaskMenu's add-on for GNOME."
            : isTaken ? "These keys are taken by the desktop or another app."
            : "Opens and closes TaskMenu from any app."
    }

    private func makeKeys() -> Widget {
        let keys = Button(label: "Keyboard Shortcuts…").halign(.center)
        keys.onClicked { [weak self] in
            guard let self else { return }
            openShortcuts(window)
        }
        return keys
    }

    // MARK: - Settings sync

    private func makeSyncSection() -> Widget {
        follow(sync) { settings, isOn in
            let state = settings.state
            if isOn, let account = state.settingsSyncAccounts.first {
                state.settingsSync.turnOn(accountID: account.id)
            } else {
                state.settingsSync.turnOff()
            }
        }
        follow(settingsList) { $0.state.settingsSync.showsList = $1 }
        let syncAccountContent = Box(orientation: .horizontal, spacing: 6)
        syncAccountContent.appendAll([syncAccountBadge.widget, syncAccountName])
        syncAccountButton.child = syncAccountContent
        syncAccountButton.onClicked { [weak self] in self?.openSyncAccounts() }
        choose.onClicked { [weak self] in
            guard let self else { return }
            // The questions come over the window with the tasks.
            window.close()
            desktop.open(nil)
            state.settingsSync.askAgainAboutClashes()
        }
        let status = Box(orientation: .vertical, spacing: 6).margins(12)
        status.appendAll([syncStatus, syncMistakes, clashes, choose, deletions])
        return Self.section("Settings Sync", [
            Self.group([Self.row("Sync settings between devices", sync), syncAccount, status]),
            Self.group([Self.row(SettingsSyncPresentation.showListTitle, settingsList, note: settingsListNote)]),
        ])
    }

    private func showSync() {
        let settingsSync = state.settingsSync
        let accounts = state.settingsSyncAccounts
        sync.active = settingsSync.isOn
        sync.sensitive = settingsSync.isOn || !accounts.isEmpty
        // Its row in the list goes with it.
        syncAccount.parent?.visible = settingsSync.isOn && accounts.count > 1
        settingsList.active = settingsSync.showsList
        settingsListNote.text = SettingsSyncPresentation.showListNote(of: settingsSync)
        let syncedAccount = accounts.first { $0.id == settingsSync.accountID }
        syncAccountName.text = syncedAccount?.displayName ?? "Choose…"
        syncAccountBadge.show(syncedAccount)
        syncStatus.text = SettingsSyncPresentation.status(of: settingsSync)
        let mistakes = SettingsSyncPresentation.mistakes(of: settingsSync)
        syncMistakes.visible = mistakes != nil
        syncMistakes.text = mistakes ?? ""
        let waiting = SettingsSyncPresentation.clashes(of: settingsSync)
        clashes.visible = waiting != nil
        clashes.text = waiting ?? ""
        choose.visible = waiting != nil

        for button in deletionButtons { deletions.remove(button) }
        deletionButtons = accounts.filter { SettingsSyncPresentation.canDeleteList(of: $0.id, in: settingsSync) }.map {
            account in
            let title = accounts.count > 1
                ? "Delete Synced Settings from \(account.displayName)…" : "Delete Synced Settings…"
            let button = Button(label: title).halign(.start)
            if accounts.count > 1 {
                let content = Box(orientation: .horizontal, spacing: 6)
                // In the color of the text: the account's own may not show on red.
                content.appendAll([AccountBadge(iconName: account.iconName, colorHex: "#FFFFFF").widget, Label(title)])
                button.child = content
                button.setAccessibleLabel(title)
            }
            button.addCSSClass(.destructiveAction)
            button.onClicked { [weak self] in self?.askToDeleteList(of: account.id) }
            return button
        }
        deletions.appendAll(deletionButtons)
        deletions.visible = !deletionButtons.isEmpty
    }

    private func openSyncAccounts() {
        let menu = MenuPopover()
        for account in state.settingsSyncAccounts {
            menu.item(
                account.displayName, isChecked: account.id == state.settingsSync.accountID, badge: AccountBadge(account)
            ) { [state] in
                state.settingsSync.turnOn(accountID: account.id)
            }
        }
        menu.open(from: syncAccountButton)
    }

    private func askToDeleteList(of accountID: String) {
        Task {
            guard await Questions.confirm(
                SettingsSyncPresentation.deleteQuestion, detail: SettingsSyncPresentation.deleteExplanation,
                button: "Delete", over: window
            ) else { return }
            await state.settingsSync.deleteList(accountID: accountID)
        }
    }
}
