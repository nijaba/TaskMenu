import Adwaita
import AuthenticationServices
import CAdwaita
import Foundation

/// The signed-in accounts: add one, sign one in again, remove one, sign out.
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
    private var observing: Observing?

    init(state: AppState) {
        self.state = state
        let scroll = ScrolledWindow()
        content = ToolbarView(content: scroll, topBar: HeaderBar(title: "Accounts"))
        dialog.title = "Accounts"
        dialog.contentWidth = Self.width
        list.selectionMode = .none
        message.wrap = true
        let signOut = Button(label: "Sign Out…").cssClass(.destructiveAction).halign(.start).hexpand()
        let buttons = Box(orientation: .horizontal, spacing: 8)
        buttons.appendAll([signOut, cancel, add])
        let box = Box(orientation: .vertical, spacing: 12).margins(12)
        box.appendAll([list, message, buttons])
        scroll.child = box
        scroll.setPolicy(horizontal: .never, vertical: .automatic)
        scroll.propagateNaturalHeight = true
        dialog.child = content

        add.onClicked { Task { await state.addAccount() } }
        cancel.onClicked { ASWebAuthenticationSession.cancelCurrent() }
        signOut.onClicked { [weak self] in self?.askToSignOut() }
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
        list.removeAll()
        let accounts = state.accounts
        for account in accounts {
            let line = Box(orientation: .horizontal, spacing: 8).margins(10)
            let name = Label(account.email ?? account.displayName).halign(.start).hexpand()
            name.ellipsize = .middle
            line.append(name)
            if account.needsSignIn {
                let again = Button(label: "Sign In Again").cssClass(.suggestedAction)
                again.onClicked { [state] in Task { await state.reauthenticateAccount(account.id) } }
                line.append(again)
            }
            if accounts.count > 1 {
                let remove = Button(label: "Remove…").cssClass(.flat)
                remove.onClicked { [weak self] in self?.askToRemove(account) }
                line.append(remove)
            }
            let row = ListBoxRow()
            row.activatable = false
            row.child = line
            list.append(row)
        }
        message.text = state.accountErrorMessage ?? ""
        message.visible = state.accountErrorMessage != nil
        add.visible = !state.isDemoMode && !state.isAddingAccount
        cancel.visible = state.isAddingAccount
        // An open dialog keeps the height it opened with, which would hide
        // the buttons once an account is added.
        dialog.contentHeight = content.measure(orientation: GTK_ORIENTATION_VERTICAL, forSize: Self.width).natural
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

    private func askToSignOut() {
        Task {
            guard state.requiresSignOutConfirmation else {
                let detail = state.isDemoMode ? "The sample tasks go away." : "Your tasks stay in Google Tasks."
                if await Questions.confirm("Sign out?", detail: detail, button: "Sign Out", over: dialog) { signOut() }
                return
            }
            let question = PendingEditPresentation.signOutConfirmation(
                queuedCount: state.unsentChangeCount,
                conflictCount: state.pendingEditConflicts.count,
                action: "Sign Out"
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
                await state.signOutAfterSync()
            case "discard":
                signOut()
            default:
                break
            }
        }
    }

    private func signOut() {
        // An old error would show on the sign-in screen.
        state.errorMessage = nil
        state.signOut()
    }
}
