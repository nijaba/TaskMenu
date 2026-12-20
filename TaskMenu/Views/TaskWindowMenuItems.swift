import AppKit

/// Items the resizable window adds to a pane's "…" menu, under Keep on Top.
@MainActor
enum TaskWindowMenuItems {
    /// "Text Size ›" with Bigger, Smaller and Default Size, which also live
    /// in the View menu with the same shortcuts, and the current size.
    static func textSizeItem(appState: AppState) -> NSMenuItem {
        let submenu = NSMenu(title: "Text Size")
        submenu.autoenablesItems = false

        let bigger = ClosureMenuItem(title: "Bigger") { [weak appState] in
            appState?.increaseWindowTextSize()
        }
        bigger.keyEquivalent = "+"
        bigger.keyEquivalentModifierMask = .command
        bigger.isEnabled = appState.canIncreaseWindowTextSize
        submenu.addItem(bigger)

        let smaller = ClosureMenuItem(title: "Smaller") { [weak appState] in
            appState?.decreaseWindowTextSize()
        }
        smaller.keyEquivalent = "-"
        smaller.keyEquivalentModifierMask = .command
        smaller.isEnabled = appState.canDecreaseWindowTextSize
        submenu.addItem(smaller)

        let reset = ClosureMenuItem(title: "Default Size") { [weak appState] in
            appState?.resetWindowTextSize()
        }
        reset.keyEquivalent = "0"
        reset.keyEquivalentModifierMask = .command
        reset.isEnabled = !appState.isWindowTextSizeDefault
        submenu.addItem(reset)

        submenu.addItem(.separator())
        let current = NSMenuItem(
            title: "Now \(WindowTextScale.percentLabel(appState.windowTextScale))",
            action: nil,
            keyEquivalent: ""
        )
        current.isEnabled = false
        submenu.addItem(current)

        let item = NSMenuItem(title: "Text Size", action: nil, keyEquivalent: "")
        item.submenu = submenu
        return item
    }
}
