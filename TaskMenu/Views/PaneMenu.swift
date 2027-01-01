import AppKit

/// A pane's "…" menu: the same items in the same order in every pane, a list,
/// a view or the editor. What belongs to the list or view shown is in the list
/// picker instead, and what belongs to the selected tasks in the bar below them.
@MainActor
enum PaneMenu {
    struct App {
        var isDemoMode = false
        #if DEBUG
        var isForcingOffline = false
        var onToggleForceOffline: () -> Void = {}
        #endif
        var onOpenSettings: () -> Void = {}
        var onSignOut: () -> Void = {}
    }

    /// `extras` are Text Size, Show Panes and the pane commands.
    static func menu(extras: [NSMenuItem], app: App) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        extras.forEach(menu.addItem)
        if !extras.isEmpty {
            menu.addItem(.separator())
        }

        menu.addItem(ClosureMenuItem(title: "Settings…", action: app.onOpenSettings))
        menu.addItem(ClosureMenuItem(title: app.isDemoMode ? "Exit demo" : "Sign out", action: app.onSignOut))
        #if DEBUG
        if !app.isDemoMode {
            let forceOffline = ClosureMenuItem(title: "Force Offline", action: app.onToggleForceOffline)
            forceOffline.state = app.isForcingOffline ? .on : .off
            menu.addItem(forceOffline)
        }
        #endif
        menu.addItem(ClosureMenuItem(title: "Quit") {
            NSApplication.shared.terminate(nil)
        })
        return menu
    }

    static func signOut(_ appState: AppState) {
        guard appState.requiresSignOutConfirmation else {
            appState.signOut()
            return
        }
        // Unsynced edits would be lost: offer to sync them first.
        UnsyncedSignOutPrompt.run(appState: appState, disconnecting: false)
    }
}
