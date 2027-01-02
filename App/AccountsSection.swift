import Adwaita
import AuthenticationServices
import CAdwaita
import Foundation

/// The signed-in accounts in Settings: add one, sign one in again, remove one,
/// or take back TaskMenu's access at Google (Disconnect).
@MainActor
final class AccountsSection {
    private(set) lazy var widget = makeWidget()
    private let state: AppState
    private let list = SettingsWindow.group([])
    private let hint = SettingsWindow.note("Move accounts up or down in their menus.")
    private let message = SettingsWindow.text().cssClass(.error)
    private let add = Button(label: "Add Account…")
    private let cancel = Button(label: "Cancel Sign-In")
    private lazy var disconnectAll = disconnectButton("Disconnect All…")
    private let buttons = Box(orientation: .horizontal, spacing: 8)
    private var shown: Shown?

    private struct Shown: Equatable {
        let accounts: [AccountSummary], isDemo: Bool, isDisconnecting: Bool
    }

    init(state: AppState) { self.state = state }

    private func makeWidget() -> Widget {
        add.onClicked { [state] in Task { await state.addAccount() } }
        cancel.onClicked { ASWebAuthenticationSession.cancelCurrent() }
        buttons.appendAll([add, cancel, disconnectAll.hexpand().halign(.end)])
        return SettingsWindow.section("Google Accounts", [list, hint, message, buttons])
    }

    /// Reads what it shows from `state`, inside the window's observation.
    func show() {
        // Kept while nothing changed: a name may be being typed.
        let current = Shown(accounts: state.accounts, isDemo: state.isDemoMode, isDisconnecting: state.isDisconnecting)
        if current != shown {
            shown = current
            list.removeAll()
            if current.isDemo { list.append(onlyRow("Demo mode — sample data")) }
            for account in current.isDemo ? [] : current.accounts {
                list.append(
                    current.accounts.count > 1 ? row(account) : onlyRow(account.email ?? account.displayName, account)
                )
            }
        }
        let isMultiple = current.accounts.count > 1
        hint.visible = isMultiple
        message.text = state.accountErrorMessage ?? ""
        message.visible = state.accountErrorMessage != nil
        buttons.visible = !state.isDemoMode
        add.visible = !state.isAddingAccount
        cancel.visible = state.isAddingAccount
        disconnectAll.label = state.isDisconnecting ? "Disconnecting…" : "Disconnect All…"
        disconnectAll.visible = isMultiple
        buttons.sensitive = !state.isDisconnecting
        list.sensitive = !state.isDisconnecting
    }

    private func disconnectButton(_ title: String) -> Button {
        let button = Button(label: title).cssClass(.destructiveAction)
        button.tooltipText = "Signs out and takes back TaskMenu's access to your Google account"
        button.onClicked { [weak self] in self?.askToDisconnect() }
        return button
    }

    private func askToDisconnect() {
        Task { [state, widget] in await SignOutQuestion.ask(state, disconnecting: true, over: widget) }
    }

    /// The only account, or the demo.
    private func onlyRow(_ title: String, _ account: AccountSummary? = nil) -> ListBoxRow {
        let controls = Box(orientation: .horizontal, spacing: 8)
        if let account, account.needsSignIn { controls.append(signInButton(account)) }
        if state.isDemoMode {
            let exit = Button(label: "Exit Demo")
            exit.onClicked { [state] in state.exitDemoMode() }
            controls.append(exit)
        } else {
            controls.append(disconnectButton(state.isDisconnecting ? "Disconnecting…" : "Disconnect…"))
        }
        return SettingsWindow.listRow(SettingsWindow.row(title, controls))
    }

    private func signInButton(_ account: AccountSummary) -> Widget {
        let again = Button(label: "Sign In Again").cssClass(.suggestedAction).valign(.center)
        again.onClicked { [state] in Task { await state.reauthenticateAccount(account.id) } }
        return again
    }

    /// One of several, with its icon, short name and place.
    private func row(_ account: AccountSummary) -> ListBoxRow {
        let line = Box(orientation: .horizontal, spacing: 8).margins(8)
        line.append(lookButton(account))
        let email = Label(account.email ?? account.displayName).halign(.start)
        email.ellipsize = .middle
        let names = Box(orientation: .vertical, spacing: 4).hexpand().valign(.center)
        names.append(email)
        if account.needsSignIn {
            names.append(Label("Needs to sign in again").halign(.start).cssClass(.caption).cssClass(.error))
        } else if account.isDefault {
            names.append(Label("Default").halign(.start).cssClass(.caption).cssClass(.dimLabel))
        }
        names.append(nameField(account))
        line.append(names)
        if account.needsSignIn { line.append(signInButton(account)) }

        let more = Button(icon: .viewMore).cssClass(.flat).valign(.center)
        more.setAccessibleLabel("Actions for \(account.displayName)")
        more.onClicked { [weak self, weak more] in
            guard let more else { return }
            self?.openMenu(account, from: more)
        }
        line.append(more)
        return SettingsWindow.listRow(line)
    }

    private func nameField(_ account: AccountSummary) -> Widget {
        let field = Entry(placeholder: "Short name").halign(.start)
        field.maxLength = AccountShortName.maxLength
        gtk_editable_set_width_chars(field.opaquePointer, 14)
        gtk_editable_set_max_width_chars(field.opaquePointer, 14)
        field.text = account.shortName ?? ""
        let save: @MainActor () -> Void = { [state, weak field] in
            guard let field, AccountShortName.normalized(field.text) != account.shortName else { return }
            state.setAccountShortName(field.text, for: account.id)
        }
        field.onActivate(save)
        let focus = EventControllerFocus()
        focus.onLeave(save)
        field.addController(focus)
        return field
    }

    private func lookButton(_ account: AccountSummary) -> Widget {
        let button = Button().cssClass(.flat).valign(.center)
        button.child = AccountBadge(iconName: account.iconName, colorHex: account.colorHex, size: 20).widget
        button.tooltipText = "Icon and color"
        button.setAccessibleLabel("Icon and color of \(account.displayName)")
        button.onClicked { [weak self, weak button] in
            guard let button else { return }
            self?.openLook(account, from: button)
        }
        return button
    }

    private func openLook(_ account: AccountSummary, from button: Widget) {
        let popover = Popover()
        popover.onClosed { [weak popover] in
            Task { @MainActor in popover?.unparent() }
        }
        let icons = Grid(columnSpacing: 2, rowSpacing: 2)
        for (index, name) in AccountIcon.presets.enumerated() {
            let choice = Button().cssClass(.flat)
            choice.child = AccountBadge(iconName: name, colorHex: account.colorHex, size: 20).widget
            choice.tooltipText = AccountBadge.title(name)
            choice.setAccessibleLabel(AccountBadge.title(name))
            choice.onClicked { [state, weak popover] in
                popover?.popdown()
                state.setAccountIcon(name, for: account.id)
            }
            icons.attach(choice, column: index % 6, row: index / 6)
        }
        let colors = Grid(columnSpacing: 2, rowSpacing: 2)
        for (index, hex) in AccountPalette.colors.enumerated() {
            let choice = Button().cssClass(.flat)
            choice.child = Self.swatch(hex)
            choice.setAccessibleLabel("Color \(index + 1)")
            choice.onClicked { [state, weak popover] in
                popover?.popdown()
                state.setAccountColor(hex, for: account.id)
            }
            colors.attach(choice, column: index % 6, row: index / 6)
        }
        let other = Button(label: "Other Color…").cssClass(.flat)
        other.onClicked { [weak self, weak popover] in
            popover?.popdown()
            self?.askForColor(of: account)
        }
        let box = Box(orientation: .vertical, spacing: 6)
        box.appendAll([icons, Separator(orientation: .horizontal), colors, other])
        popover.child = box
        _ = popover.present(from: button)
    }

    private static func swatch(_ hex: String) -> Widget {
        let swatch = DrawingArea()
        swatch.contentWidth = 20
        swatch.contentHeight = 20
        let color = AccountBadge.color(hex)
        swatch.setDrawFunc { context, _, _ in
            context.setSourceRGB(color.red, color.green, color.blue)
            context.arc(centerX: 10, centerY: 10, radius: 8, startAngle: 0, endAngle: 2 * .pi)
            context.fill()
        }
        return swatch
    }

    private func askForColor(of account: AccountSummary) {
        let chooser = ColorDialog()
        chooser.withAlpha = false
        Task {
            guard let color = try? await chooser.chooseRGBA(
                parent: widget, initialColor: AccountBadge.color(account.colorHex)
            ) else { return }
            let parts = [color.red, color.green, color.blue].map { Int(($0 * 255).rounded()) }
            state.setAccountColor("#" + parts.map { String(format: "%02X", $0) }.joined(), for: account.id)
        }
    }

    private func openMenu(_ account: AccountSummary, from button: Widget) {
        let menu = MenuPopover()
        let accounts = state.accounts
        let index = accounts.firstIndex { $0.id == account.id } ?? 0
        if account.needsSignIn {
            menu.item("Sign In Again…") { [state] in Task { await state.reauthenticateAccount(account.id) } }
        }
        menu.item("Make Default", isEnabled: !account.isDefault && !account.needsSignIn) { [state] in state.setDefaultAccount(account.id) }
        menu.item("Move Up", isEnabled: index > 0) { [state] in state.moveAccount(account.id, to: index - 1) }
        menu.item("Move Down", isEnabled: index < accounts.count - 1) { [state] in
            state.moveAccount(account.id, to: index + 1)
        }
        menu.separator()
        menu.item("Remove…") { [weak self] in self?.askToRemove(account) }
        menu.open(from: button)
    }

    private func askToRemove(_ account: AccountSummary) {
        let warning = PendingEditPresentation.removeAccountWarning(
            unsyncedCount: state.unsyncedChangeCount(forAccountID: account.id)
        )
        let detail = (warning.map { $0 + "\n" } ?? "") + """
            TaskMenu signs this account out and revokes its access, which can also sign it out of TaskMenu \
            on your other devices. Your other accounts stay.
            """
        Task {
            guard await Questions.confirm(
                "Remove \(account.displayName)?", detail: detail, button: "Remove", over: widget
            ) else { return }
            await state.removeAccount(account.id)
        }
    }
}
