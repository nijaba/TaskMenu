import Adwaita
import AuthenticationServices
import CAdwaita
import Foundation

/// The signed-in accounts: add one, sign one in again, remove one, sign out,
/// or also take back TaskMenu's access at Google (Disconnect).
@MainActor
final class AccountsDialog {
    private let state: AppState
    private static let width = 400
    private let dialog = Adwaita.Dialog()
    private let content: ToolbarView
    private let list = ListBox().cssClass(.boxedList)
    private let message = Label("").cssClass(.error)
    private let add = Button(label: "Add Account…")
    private let cancel = Button(label: "Cancel Sign-In")
    private let signOutButton = Button(label: "Sign Out…").cssClass(.destructiveAction)
    private let disconnect = Button(label: "Disconnect…").cssClass(.flat)
    private let buttons = Box(orientation: .horizontal, spacing: 8)
    private var shown: [GoogleAccount] = []
    private var observing: Observing?

    init(state: AppState) {
        self.state = state
        let scroll = ScrolledWindow()
        content = ToolbarView(content: scroll, topBar: HeaderBar(title: "Accounts"))
        dialog.title = "Accounts"
        dialog.contentWidth = Self.width
        list.selectionMode = .none
        message.wrap = true
        disconnect.addCSSClass(.error)
        disconnect.tooltipText = "Signs out and takes back TaskMenu's access to your Google account"
        buttons.appendAll([signOutButton, disconnect.halign(.start).hexpand(), cancel, add])
        let box = Box(orientation: .vertical, spacing: 12).margins(12)
        box.appendAll([list, message, buttons])
        scroll.child = box
        scroll.setPolicy(horizontal: .never, vertical: .automatic)
        scroll.propagateNaturalHeight = true
        dialog.child = content

        add.onClicked { Task { await state.addAccount() } }
        cancel.onClicked { ASWebAuthenticationSession.cancelCurrent() }
        signOutButton.onClicked { [weak self] in self?.askToSignOut(disconnecting: false) }
        disconnect.onClicked { [weak self] in self?.askToSignOut(disconnecting: true) }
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
        guard state.isSignedIn else {
            // Not from inside the observation of the change.
            Task { @MainActor in _ = self.dialog.close() }
            return
        }
        // Kept while nothing changed: a name may be being typed.
        if state.accounts != shown {
            shown = state.accounts
            list.removeAll()
            for account in shown { list.append(row(account)) }
        }
        message.text = state.accountErrorMessage ?? ""
        message.visible = state.accountErrorMessage != nil
        add.visible = !state.isDemoMode && !state.isAddingAccount
        cancel.visible = state.isAddingAccount
        // The demo has no access to take back.
        disconnect.opacity = state.isDemoMode ? 0 : 1
        disconnect.sensitive = !state.isDemoMode
        disconnect.label = state.isDisconnecting ? "Disconnecting…" : shown.count > 1 ? "Disconnect All…" : "Disconnect…"
        buttons.sensitive = !state.isDisconnecting
        list.sensitive = !state.isDisconnecting
        // An open dialog keeps the height it opened with, which would hide
        // the buttons once an account is added.
        dialog.contentHeight = content.measure(orientation: GTK_ORIENTATION_VERTICAL, forSize: Self.width).natural
    }

    /// With several accounts each has its icon, short name and place.
    private func row(_ account: GoogleAccount) -> ListBoxRow {
        let line = Box(orientation: .horizontal, spacing: 8).margins(10)
        let isOneOfSeveral = shown.count > 1
        if isOneOfSeveral { line.append(lookButton(account)) }

        let email = Label(account.email ?? account.displayName).halign(.start)
        email.ellipsize = .middle
        let title = Box(orientation: .horizontal, spacing: 8)
        title.append(email)
        if isOneOfSeveral, account.isDefault {
            title.append(Label("Default").cssClass(.caption).cssClass(.dimLabel))
        }
        let names = Box(orientation: .vertical, spacing: 4).hexpand().valign(.center)
        names.append(title)
        if isOneOfSeveral { names.append(nameField(account)) }
        line.append(names)

        if account.needsSignIn {
            let again = Button(label: "Sign In Again").cssClass(.suggestedAction).valign(.center)
            again.onClicked { [state] in Task { await state.reauthenticateAccount(account.id) } }
            line.append(again)
        }
        if isOneOfSeveral {
            let more = Button(icon: .viewMore).cssClass(.flat).valign(.center)
            more.setAccessibleLabel("More for \(account.displayName)")
            more.onClicked { [weak self, weak more] in
                guard let more else { return }
                self?.openMenu(account, from: more)
            }
            line.append(more)
        }
        let row = ListBoxRow()
        row.activatable = false
        row.child = line
        return row
    }

    private func nameField(_ account: GoogleAccount) -> Widget {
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

    private func lookButton(_ account: GoogleAccount) -> Widget {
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

    private func openLook(_ account: GoogleAccount, from button: Widget) {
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

    private func askForColor(of account: GoogleAccount) {
        let chooser = ColorDialog()
        chooser.withAlpha = false
        Task {
            guard let color = try? await chooser.chooseRGBA(
                parent: dialog, initialColor: AccountBadge.color(account.colorHex)
            ) else { return }
            let parts = [color.red, color.green, color.blue].map { Int(($0 * 255).rounded()) }
            state.setAccountColor("#" + parts.map { String(format: "%02X", $0) }.joined(), for: account.id)
        }
    }

    private func openMenu(_ account: GoogleAccount, from button: Widget) {
        let menu = MenuPopover()
        let index = shown.firstIndex { $0.id == account.id } ?? 0
        menu.item("Make Default", isEnabled: !account.isDefault) { [state] in state.setDefaultAccount(account.id) }
        menu.item("Move Up", isEnabled: index > 0) { [state] in state.moveAccount(account.id, to: index - 1) }
        menu.item("Move Down", isEnabled: index < shown.count - 1) { [state] in
            state.moveAccount(account.id, to: index + 1)
        }
        menu.separator()
        menu.item("Remove…") { [weak self] in self?.askToRemove(account) }
        menu.open(from: button)
    }

    private func askToRemove(_ account: GoogleAccount) {
        let warning = PendingEditPresentation.removeAccountWarning(
            unsyncedCount: state.unsyncedChangeCount(forAccountID: account.id)
        )
        let detail = (warning.map { $0 + "\n" } ?? "") + """
            TaskMenu signs this account out and revokes its access, which can also sign it out of TaskMenu \
            on your other devices. Your other accounts stay.
            """
        Task {
            guard await Questions.confirm(
                "Remove \(account.displayName)?", detail: detail, button: "Remove", over: dialog
            ) else { return }
            await state.removeAccount(account.id)
        }
    }

    private func askToSignOut(disconnecting: Bool) {
        Task {
            guard state.requiresSignOutConfirmation else {
                if disconnecting {
                    let isMultiple = state.hasMultipleAccounts
                    if await Questions.confirm(
                        isMultiple ? "Disconnect All Google Accounts?" : "Disconnect Google Account?",
                        detail: """
                            TaskMenu will revoke its access at Google, clear its stored Google credentials and remove \
                            local task data from this computer. This can also sign you out of TaskMenu on your other devices.
                            """,
                        button: isMultiple ? "Disconnect All" : "Disconnect", over: dialog
                    ) { signOut(disconnecting: true) }
                    return
                }
                let detail = state.isDemoMode ? "The sample tasks go away." : "Your tasks stay in Google Tasks."
                if await Questions.confirm("Sign out?", detail: detail, button: "Sign Out", over: dialog) { signOut(disconnecting: false) }
                return
            }
            let question = PendingEditPresentation.signOutConfirmation(
                queuedCount: state.unsentChangeCount,
                conflictCount: state.pendingEditConflicts.count,
                action: disconnecting ? "Disconnect" : "Sign Out"
            )
            var choices = [Questions.Choice(id: "discard", title: question.discardTitle, appearance: .destructive)]
            if let syncFirst = question.syncFirstTitle {
                choices.append(.init(id: "sync", title: syncFirst, appearance: .suggested))
            }
            switch await Questions.ask(
                question.messageText, detail: question.informativeText, choices: choices, over: dialog
            ) {
            case "sync":
                _ = dialog.close()
                await state.signOutAfterSync(disconnecting: disconnecting)
            case "discard":
                signOut(disconnecting: disconnecting)
            default:
                break
            }
        }
    }

    private func signOut(disconnecting: Bool) {
        // An old error would show on the sign-in screen.
        state.errorMessage = nil
        if disconnecting {
            Task { await state.disconnectGoogleAccount() }
        } else {
            state.signOut()
        }
    }
}
