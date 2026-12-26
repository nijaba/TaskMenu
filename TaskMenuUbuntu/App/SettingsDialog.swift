import Adwaita
import CAdwaita
import Foundation

/// The settings that have no place in a list's menu.
@MainActor
final class SettingsDialog {
    private static let width = 440
    private let state: AppState
    private let desktop: DesktopPresence
    private let reminders = Switch()
    private let icon = Switch()
    private let iconCount = DropDown(strings: MenuBarCounterMode.allCases.map(\.title))
    private let iconNote = SettingsDialog.text().cssClass(.dimLabel)
    private let login = Switch()
    private let shortcut: DesktopShortcut?
    private lazy var shortcutButton = ShortcutButton { [state] in state.setGlobalShortcut($0) }
    private let shortcutNote = SettingsDialog.text().cssClass(.dimLabel)
    private let loginError = SettingsDialog.text().cssClass(.error)
    private let dialog = Adwaita.Dialog()
    private let content: ToolbarView
    private let sync = Switch()
    private let syncAccount = Box(orientation: .horizontal, spacing: 12)
    private let syncAccountButton = Button()
    private let syncStatus = SettingsDialog.text().cssClass(.dimLabel)
    private let syncMistakes = SettingsDialog.text().cssClass(.error)
    private let clashes = SettingsDialog.text().cssClass(.error)
    private let choose = Button(label: "Choose…").halign(.start)
    private let deletions = Box(orientation: .vertical, spacing: 6)
    private var deletionButtons: [Widget] = []
    private let updates: UpdatesSection
    private let transfer: SettingsTransferSection
    private var observing: Observing?
    private var isShowing = false

    init(state: AppState, desktop: DesktopPresence, shortcut: DesktopShortcut?) {
        self.state = state
        self.shortcut = shortcut
        self.desktop = desktop
        updates = UpdatesSection(state: state)
        transfer = SettingsTransferSection(state: state, desktop: desktop)
        let scroll = ScrolledWindow()
        content = ToolbarView(content: scroll, topBar: HeaderBar(title: "Settings"))
        dialog.title = "Settings"
        dialog.contentWidth = Self.width
        dialog.child = content
        let box = Box(orientation: .vertical, spacing: 18).margins(12)
        box.appendAll([
            makeSyncSection(), makeRemindersSection(), makeDesktopSection(), transfer.widget, updates.widget,
            UpdatesSection.makeAbout(),
        ])
        scroll.child = box
        scroll.setPolicy(horizontal: .never, vertical: .automatic)
        scroll.propagateNaturalHeight = true
    }

    func present(over parent: Widget, onClosed: @escaping @MainActor () -> Void) {
        dialog.onClosed { [weak self] in
            self?.observing?.stop()
            onClosed()
        }
        observing = Observing { [weak self] in self?.show() }
        dialog.present(parent)
    }

    private func show() {
        isShowing = true
        defer { isShowing = false }
        showSync()
        showDesktop()
        updates.show()
        // An open dialog keeps the height it opened with.
        dialog.contentHeight = min(
            content.measure(orientation: GTK_ORIENTATION_VERTICAL, forSize: Self.width).natural, 640
        )
    }

    static func text() -> Label {
        let label = Label("").cssClass(.caption)
        label.wrap = true
        label.xalign = 0
        return label
    }

    static func section(_ title: String, _ rows: [Widget]) -> Widget {
        let section = Box(orientation: .vertical, spacing: 8)
        section.append(Label(title).halign(.start).cssClass(.heading))
        section.appendAll(rows)
        return section
    }

    static func row(_ title: String, _ control: Widget, wraps: Bool = true) -> Box {
        let row = Box(orientation: .horizontal, spacing: 12)
        let label = Label(title).halign(.start).hexpand()
        label.wrap = wraps
        row.appendAll([label, control.valign(.center)])
        control.setAccessibleLabel(title)
        return row
    }

    // MARK: - Reminders and desktop

    private func makeRemindersSection() -> Widget {
        reminders.onActiveChanged { [weak self] (isOn: Bool) in
            guard let self, !isShowing else { return }
            state.dueDateNotificationsEnabled = isOn
        }
        let note = Self.text().cssClass(.dimLabel)
        note.text = "At 9 AM on the day a task is scheduled for, "
            + (ReminderTimer.isPossible ? "even when TaskMenu is closed." : "while TaskMenu is running.")
        return Self.section("Reminders", [Self.row("Remind me of scheduled tasks", reminders), note])
    }

    private func makeDesktopSection() -> Widget {
        icon.onActiveChanged { [weak self] (isOn: Bool) in
            guard let self, !isShowing else { return }
            desktop.wantsIcon = isOn
        }
        iconCount.onSelectedChanged { [weak self] in
            guard let self, !isShowing, let index = iconCount.selectedIndex else { return }
            desktop.iconCount = MenuBarCounterMode.allCases[index]
        }
        login.onActiveChanged { [weak self] (isOn: Bool) in
            guard let self, !isShowing else { return }
            desktop.setStartsAtLogin(isOn)
        }
        return Self.section("Desktop", [
            Self.row("Show an icon in the top bar", icon), iconNote,
            Self.row("Number beside the icon", iconCount, wraps: false), Self.row("Start at login", login), loginError,
            Self.row("Shortcut to open TaskMenu", shortcutButton.button, wraps: false), shortcutNote,
        ])
    }

    private func showDesktop() {
        reminders.active = state.dueDateNotificationsEnabled
        icon.active = desktop.wantsIcon
        iconCount.selected = MenuBarCounterMode.allCases.firstIndex(of: desktop.iconCount) ?? 0
        iconCount.sensitive = desktop.wantsIcon
        iconNote.text = !desktop.wantsIcon
            ? "Closing the window ends TaskMenu."
            : desktop.isIconShown
                ? "Closing the window keeps TaskMenu running there. Quit is in both menus."
                : "This desktop shows no such icons now, so closing the window ends TaskMenu."
        login.active = desktop.startsAtLogin
        let canHaveShortcut = shortcut?.isPossible ?? false
        shortcutButton.show(state.globalShortcut)
        shortcutButton.button.sensitive = canHaveShortcut
        shortcutNote.text = !canHaveShortcut
            ? "This needs TaskMenu's add-on for GNOME."
            : state.globalShortcutRefusal != nil || shortcut?.isTaken ?? false
                ? "These keys are taken by the desktop or another app."
                : "It works in every app. Click it to choose other keys, or Backspace for none."
        loginError.visible = desktop.loginError != nil
        loginError.text = desktop.loginError ?? ""
    }

    // MARK: - Settings sync

    private func makeSyncSection() -> Widget {
        sync.onActiveChanged { [weak self] (isOn: Bool) in
            guard let self, !isShowing else { return }
            if isOn, let account = state.settingsSyncAccounts.first {
                state.settingsSync.turnOn(accountID: account.id)
            } else {
                state.settingsSync.turnOff()
            }
        }
        syncAccountButton.onClicked { [weak self] in self?.openSyncAccounts() }
        syncAccount.appendAll([Label("Keep them in").halign(.start).hexpand(), syncAccountButton])
        choose.onClicked { [state, dialog] in
            _ = dialog.close()
            state.settingsSync.askAgainAboutClashes()
        }
        return Self.section("Settings Sync", [
            Self.row("Sync settings between devices", sync), syncAccount, syncStatus, syncMistakes, clashes, choose,
            deletions,
        ])
    }

    private func showSync() {
        let settingsSync = state.settingsSync
        let accounts = state.settingsSyncAccounts
        sync.active = settingsSync.isOn
        sync.sensitive = settingsSync.isOn || !accounts.isEmpty
        syncAccount.visible = settingsSync.isOn && accounts.count > 1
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
                button: "Delete", over: dialog
            ) else { return }
            await state.settingsSync.deleteList(accountID: accountID)
        }
    }
}
