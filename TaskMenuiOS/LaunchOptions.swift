import Foundation

/// The launch switches of the testing mode, named like the Mac app's. Every
/// one of them needs `--testing-window`; a normal launch ignores them.
struct LaunchOptions: Equatable {
    var isTesting = false
    /// `--signed-out`: the sign-in screen.
    var isSignedOut = false
    /// `--demo`: straight into demo mode.
    var isDemo = false
    /// `--offline`: every Google call fails like a lost connection. With one
    /// account the app opens on tasks saved 25 minutes ago, with two on none.
    var isOffline = false
    /// `--widget-offline`: only the widget cannot reach Google, so a task
    /// ticked there waits for the app.
    var isWidgetOffline = false
    /// `--conflict`: ends on a change to review, made offline to a task that
    /// also changed "on another device".
    var hasConflict = false
    /// `--reminders`: real reminders for the seeded tasks, in the Simulator's
    /// Notification Center.
    var hasReminders = false
    /// `--accounts 2`: a second fake account, `work@example.com`.
    var hasTwoAccounts = false
    /// `--view`: two accounts, on a saved view across them.
    var showsView = false
    /// `--settings-sync`: two accounts, joining the settings another device
    /// shares, with one line nobody can read.
    var syncsSettings = false
    /// `--settings-list`: the same, with the settings list shown.
    var showsSettingsList = false
    /// `--view-clash`: the same, with a view here that has the name of the
    /// synced one.
    var hasViewClash = false
    /// `--sync-question`: two accounts on a new device, neither with a
    /// settings list, so it asks about the settings sync.
    var asksAboutSync = false
    /// `--settings`: opens Settings.
    var opensSettings = false
    /// `--list <id>`: opens that seeded list once the lists have loaded.
    var listID: String?
    /// `--task <id>`: opens that task of the list.
    var taskID: String?

    /// `--side-by-side`: two lists on iPad.
    var showsTwoLists = false
    /// `--secondary-list <id>`: the list on the right.
    var secondListID: String?

    static let unitTestHost = LaunchOptions(isTesting: true, isSignedOut: true)
}

extension LaunchOptions {
    init(arguments: [String]) {
        guard arguments.contains("--testing-window") else { return }
        func value(of flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
            return arguments[index + 1]
        }
        isTesting = true
        isSignedOut = arguments.contains("--signed-out")
        isDemo = arguments.contains("--demo")
        isOffline = arguments.contains("--offline")
        isWidgetOffline = arguments.contains("--widget-offline")
        hasConflict = arguments.contains("--conflict")
        hasReminders = arguments.contains("--reminders")
        showsView = arguments.contains("--view")
        hasViewClash = arguments.contains("--view-clash")
        showsSettingsList = arguments.contains("--settings-list")
        syncsSettings = hasViewClash || showsSettingsList || arguments.contains("--settings-sync")
        asksAboutSync = arguments.contains("--sync-question")
        hasTwoAccounts = showsView || syncsSettings || asksAboutSync || value(of: "--accounts") == "2"
        opensSettings = arguments.contains("--settings")
        listID = value(of: "--list")
        taskID = value(of: "--task")
        showsTwoLists = arguments.contains("--side-by-side")
        secondListID = value(of: "--secondary-list")
    }
}
