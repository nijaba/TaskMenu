import Adwaita

/// Asks before signing out, or before Disconnect, which also takes back
/// TaskMenu's access at Google, and then does it.
@MainActor
enum SignOutQuestion {
    static func ask(_ state: AppState, disconnecting: Bool, over parent: Widget) async {
        guard state.requiresSignOutConfirmation else {
            if disconnecting {
                let isMultiple = state.hasMultipleAccounts
                guard await Questions.confirm(
                    isMultiple ? "Disconnect All Google Accounts?" : "Disconnect Google Account?",
                    detail: """
                        TaskMenu will revoke its access at Google, clear its stored Google credentials and remove \
                        local task data from this computer. This can also sign you out of TaskMenu on your other devices.
                        """,
                    button: isMultiple ? "Disconnect All" : "Disconnect", over: parent
                ) else { return }
            } else if !state.isDemoMode {
                guard await Questions.confirm(
                    "Sign out?", detail: "Your tasks stay in Google Tasks.", button: "Sign Out", over: parent
                ) else { return }
            }
            return signOut(state, disconnecting: disconnecting)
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
            question.messageText, detail: question.informativeText, choices: choices, over: parent
        ) {
        case "sync": await state.signOutAfterSync(disconnecting: disconnecting)
        case "discard": signOut(state, disconnecting: disconnecting)
        default: break
        }
    }

    private static func signOut(_ state: AppState, disconnecting: Bool) {
        // An old error would show on the sign-in screen.
        state.errorMessage = nil
        if disconnecting {
            Task { await state.disconnectGoogleAccount() }
        } else {
            state.signOut()
        }
    }
}
