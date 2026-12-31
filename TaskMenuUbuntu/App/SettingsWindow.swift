import Adwaita
import CAdwaita
import Foundation

/// Settings, in a window of its own with the parts, names and order the Mac's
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
    private let twoLists = Switch()
    private let shortcut: DesktopShortcut?
    private lazy var shortcutButton = ShortcutButton { [state] in state.setGlobalShortcut($0) }
    private let shortcutNote = SettingsWindow.text()
    private let updateChecks = Switch()
    private let sync = Switch()
    private let syncAccountButton = Button()
    private lazy var syncAccount = Self.row("Keep them in", syncAccountButton)
    private let syncStatus = SettingsWindow.text().cssClass(.dimLabel)
    private let syncMistakes = SettingsWindow.text().cssClass(.error)
    private let clashes = SettingsWindow.text().cssClass(.error)
    private let choose = Button(label: "Choose…").halign(.start)
    private let deletions = Box(orientation: .vertical, spacing: 6)
    private var deletionButtons: [Widget] = []
    private lazy var syncSection = makeSyncSection()
    private let accounts: AccountsSection
    private let updates: UpdatesSection
    private let transfer: SettingsTransferSection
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
        transfer = SettingsTransferSection(state: state, desktop: desktop)
        window = ApplicationWindow(application: application, title: "TaskMenu Settings", width: Self.width, height: 640)
        window.setSizeRequest(width: 340, height: 300)
        let box = Box(orientation: .vertical, spacing: 18).margins(16)
        box.appendAll([
            makeGeneralSection(), updates.widget, accounts.widget, syncSection, UpdatesSection.makeSupport(), makeAbout(),
        ])
        let scroll = ScrolledWindow(child: box)
        scroll.setPolicy(horizontal: .never, vertical: .automatic)
        window.setContent(ToolbarView(content: scroll, topBar: HeaderBar(title: "Settings")))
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

    // MARK: - Parts of the page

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

    // MARK: - General

    private func makeGeneralSection() -> Widget {
        follow(login) { $0.desktop.setStartsAtLogin($1) }
        follow(reminders) { $0.state.dueDateNotificationsEnabled = $1 }
        follow(icon) { $0.desktop.wantsIcon = $1 }
        iconCount.onSelectedChanged { [weak self] in
            guard let self, !isShowing, let index = iconCount.selectedIndex else { return }
            desktop.iconCount = MenuBarCounterMode.allCases[index]
        }
        follow(frost) { $0.desktop.wantsFrost = $1 }
        follow(notes) { $0.state.notesPreviewEnabled = $1 }
        follow(markdown) { $0.state.markdownNotesEnabled = $1 }
        follow(twoLists) { $0.state.sideBySideListsEnabled = $1 }
        follow(updateChecks) { _, isOn in SoftwareUpdateService.shared.automaticallyChecksForUpdates = isOn }
        let remindersNote = Self.note(
            "At 9 AM on the day, " + (ReminderTimer.isPossible ? "even when TaskMenu is closed." : "while TaskMenu is running.")
        )
        return Self.section("General", [Self.group([
            Self.row("Launch at login", login, note: loginNote),
            Self.row("Scheduled task notifications", reminders, note: remindersNote),
            Self.row("Icon in the top bar", icon, note: iconNote),
            Self.row("Show in top bar", iconCount),
            Self.row("Frosted background (experimental)", frost, note: frostNote),
            Self.row("Show notes in the task list", notes),
            Self.row("Format notes as Markdown", markdown),
            Self.row("Show two lists side by side", twoLists),
            Self.row("Window shortcut", shortcutButton.button, note: shortcutNote),
            Self.row("Automatically check for updates", updateChecks),
            transfer.widget,
        ])])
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
        twoLists.active = state.sideBySideListsEnabled
        updateChecks.active = SoftwareUpdateService.shared.automaticallyChecksForUpdates
        shortcutButton.show(state.globalShortcut)
        shortcutButton.button.sensitive = hasAddOn
        shortcutButton.button.tooltipText = "Click to choose other keys, or press Backspace for none"
        let isTaken = state.globalShortcutRefusal != nil || shortcut?.isTaken ?? false
        shortcutNote.visible = !hasAddOn || isTaken
        shortcutNote.setClass("error", hasAddOn)
        shortcutNote.text = hasAddOn
            ? "These keys are taken by the desktop or another app." : "This needs TaskMenu's add-on for GNOME."
    }

    private func makeAbout() -> Widget {
        let keys = Button(label: "Keyboard Shortcuts…").halign(.start)
        keys.onClicked { [weak self] in
            guard let self else { return }
            openShortcuts(window)
        }
        return Self.section("About", [UpdatesSection.makeLinks(), keys])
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
        ])
    }

    private func showSync() {
        let settingsSync = state.settingsSync
        let accounts = state.settingsSyncAccounts
        syncSection.visible = settingsSync.isOn || !accounts.isEmpty
        sync.active = settingsSync.isOn
        // Its row in the list goes with it.
        syncAccount.parent?.visible = settingsSync.isOn && accounts.count > 1
        syncAccountButton.label = accounts.first { $0.id == settingsSync.accountID }?.displayName ?? "Choose…"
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
            let button = Button(label: accounts.count > 1
                ? "Delete Synced Settings from \(account.displayName)…" : "Delete Synced Settings…").halign(.start)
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
            menu.item(account.displayName, isChecked: account.id == state.settingsSync.accountID) { [state] in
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
