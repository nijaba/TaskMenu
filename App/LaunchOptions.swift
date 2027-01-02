import Foundation

/// The testing switches, a subset of the Mac's and the iPhone's.
struct LaunchOptions: Equatable {
    struct Size: Equatable { var width: Int, height: Int }

    var isTesting = false
    var isDemo = false
    var isSignedOut = false
    var isOffline = false
    var hasConflict = false
    var hasTwoAccounts = false
    /// A saved view over both accounts, opened at the start.
    var showsView = false
    /// Today, Scheduled, All or Completed, opened at the start.
    var fixedView: FixedView?
    /// Settings shared by "another device", and with it a view that clashes.
    var syncsSettings = false
    var hasViewClash = false
    var showsSettingsList = false
    var asksAboutSync = false
    var showsTwoLists = false
    /// `column` or `lists`, as in the Mac's testing window.
    var panes: String?
    var opensSettings = false
    var settingsPage: String?
    /// The thank-you card, and the window it opens.
    var showsSupportCard = false
    var opensSupport = false
    /// The panel under the icon instead of the window, also without the add-on.
    var opensPanel = false
    var panelShowsPanes = false
    /// Real notifications for the seeded lists.
    var hasReminders = false
    /// A newer version to offer.
    var hasUpdate = false
    /// Started at login: no window until it is asked for.
    var isInBackground = false
    /// Started by the desktop's scheduler: shows the reminders due, and ends.
    var onlyReminds = false
    var listID: String?
    /// The window's content size, for screenshots.
    var size: Size?
    /// What GTK gets: the program, and the link that opened it.
    var applicationArguments: [String] = []

    init(arguments: [String]) {
        applicationArguments = Array(arguments.prefix(1))
        var rest = arguments.dropFirst()
        while let argument = rest.popFirst() {
            switch argument {
            case "--testing-window": isTesting = true
            case "--demo": isDemo = true
            case "--signed-out": isSignedOut = true
            case "--offline": isOffline = true
            case "--conflict": hasConflict = true
            case "--accounts": hasTwoAccounts = rest.popFirst() == "2"
            case "--view": (showsView, hasTwoAccounts) = (true, true)
            case "--fixed-view":
                let name = rest.popFirst()
                fixedView = FixedView.allCases.first { $0.name.lowercased() == name }
            case "--settings-sync": (syncsSettings, hasTwoAccounts) = (true, true)
            case "--settings-list": (showsSettingsList, syncsSettings, hasTwoAccounts) = (true, true, true)
            case "--view-clash": hasViewClash = true
            case "--sync-question": (asksAboutSync, hasTwoAccounts) = (true, true)
            case "--two-lists": showsTwoLists = true
            case "--panes": panes = rest.popFirst()
            case "--settings":
                opensSettings = true
                if let page = rest.first, !page.hasPrefix("-") { settingsPage = rest.popFirst() }
            case "--support-card": showsSupportCard = true
            case "--support": opensSupport = true
            case "--panel": opensPanel = true
            case "--popover-panes": (opensPanel, panelShowsPanes) = (true, true)
            case "--reminders": hasReminders = true
            case "--update": hasUpdate = true
            case "--background": isInBackground = true
            case "--remind": onlyReminds = true
            case "--list": listID = rest.popFirst()
            case "--size":
                let sides = (rest.popFirst() ?? "").split(separator: "x").compactMap { Int($0) }
                if sides.count == 2 { size = Size(width: sides[0], height: sides[1]) }
            default: applicationArguments.append(argument)
            }
        }
    }
}
