import Foundation

enum Constants {
    /// Forwards to `SharedConstants`, which is extension-safe and shared
    /// with `TaskMenuWidget`. Kept here so existing call sites and tests
    /// referencing `Constants.googleClientId` are unaffected.
    static let googleClientId = SharedConstants.googleClientId
    static let googleRedirectScheme: String = {
        if let scheme = SharedConstants.buildSetting("GOOGLE_REDIRECT_SCHEME"),
           !scheme.isEmpty,
           !scheme.hasPrefix("$(") {
            return scheme
        }

        let suffix = ".apps.googleusercontent.com"
        guard googleClientId.hasSuffix(suffix) else {
            fatalError("GOOGLE_REDIRECT_SCHEME not set. Add it to Config.xcconfig or use a Google OAuth client ID ending in .apps.googleusercontent.com.")
        }
        return "com.googleusercontent.apps.\(googleClientId.dropLast(suffix.count))"
    }()
    static let googleAuthURL = "https://accounts.google.com/o/oauth2/v2/auth"
    static let googleTokenURL = SharedConstants.googleTokenURL
    static let googleRevocationURL = "https://oauth2.googleapis.com/revoke"
    static let googleUserInfoURL = "https://openidconnect.googleapis.com/v1/userinfo"
    static let googleTasksBaseURL = SharedConstants.googleTasksBaseURL
    static let supportURL = URL(string: "https://taskmenu.crazytan.dev/support")!
    static let privacyURL = URL(string: "https://taskmenu.crazytan.dev/privacy")!
    static let discordURL = URL(string: "https://discord.gg/2QaR8xVJJm")!
    #if !APP_STORE_BUILD
    static let coffeeURL = URL(string: "https://buymeacoffee.com/crazytan")!
    #endif
    static let googleTasksScope = SharedConstants.googleTasksScope
    static let googleAuthScopes = [
        "openid",
        "email",
        googleTasksScope,
    ].joined(separator: " ")
    static let googleRedirectPath = "/oauth2redirect"
    static let googleRedirectURI = "\(googleRedirectScheme):\(googleRedirectPath)"

    enum Keychain {
        static let service = SharedConstants.Keychain.service
        static let accessTokenKey = SharedConstants.Keychain.accessTokenKey
        static let refreshTokenKey = SharedConstants.Keychain.refreshTokenKey
        static let expirationKey = SharedConstants.Keychain.expirationKey
        static let accountProfileKey = SharedConstants.Keychain.accountProfileKey
    }

    enum UserDefaults {
        static let dueDateNotificationsEnabledKey = "dueDateNotificationsEnabled"
        /// Primary pane's sort order. Named without a pane prefix because it
        /// predates panes, so an existing preference keeps working.
        static let taskSortOrderKey = "taskSortOrder"
        static let secondaryTaskSortOrderKey = "secondaryTaskSortOrder"
        /// Whether each pane's sort runs backwards.
        static let taskSortReversedKey = "taskSortReversed"
        static let secondaryTaskSortReversedKey = "secondaryTaskSortReversed"
        static let menuBarCounterModeKey = "menuBarCounterMode"
        static let reduceTransparencyKey = "reduceTransparency"
        /// Sparkle's own key for its daily check, in the direct download.
        static let sparkleAutomaticChecksKey = "SUEnableAutomaticChecks"
        static let sideBySideListsEnabledKey = "sideBySideListsEnabled"
        /// The popover's size as dragged, width and height: with one list, with
        /// two side by side, and with panes.
        static let popoverSizeKey = "popoverSize"
        static let sideBySidePopoverSizeKey = "sideBySidePopoverSize"
        static let popoverPanesSizeKey = "popoverPanesSize"
        /// The popover shows the panes of `windowPaneLayoutKey`.
        static let popoverShowsPanesKey = "popoverShowsPanes"
        /// The popover stays open until it is unpinned.
        static let popoverPinnedKey = "popoverPinned"
        /// What the shortcut opens stays open until it is closed on purpose.
        static let shortcutKeepsPopoverOpenKey = "shortcutKeepsPopoverOpen"
        /// Of the separate window TaskMenu had; see `AppState.windowKeepsOnTop`.
        static let windowKeepsOnTopKey = "windowKeepsOnTop"
        /// Share of a wide popover's width the task editor beside the list takes.
        static let windowEditorFractionKey = "windowEditorFraction"
        /// Text size, a scale of the normal size.
        static let windowTextScaleKey = "windowTextScale"
        /// The popover's panes (`WindowPaneLayout`), JSON.
        static let windowPaneLayoutKey = "windowPaneLayout"
        /// Global shortcut for the popover, JSON; an explicit nil means none.
        static let globalShortcutKey = "globalShortcut"
        /// Task rows show a preview of the notes.
        static let notesPreviewEnabledKey = "notesPreviewEnabled"
        static let markdownNotesEnabledKey = "markdownNotesEnabled"
        /// Last list each pane showed, restored on launch when it still exists.
        static let primarySelectedListIdKey = "primarySelectedListId"
        static let secondarySelectedListIdKey = "secondarySelectedListId"
        /// Saved combined views (settings only), JSON.
        static let savedViewsKey = "savedViews"
        /// The views TaskMenu comes with that were changed in the settings list.
        static let changedFixedViewsKey = "changedFixedViews"
        static let newTaskListIDKey = "newTaskListID"
        /// Each account's color and short name, keyed by account ID.
        static let accountAppearancesKey = "accountAppearances"
        /// The settings sync's account, list and last synced values, JSON;
        /// absent while it is off.
        static let settingsSyncKey = "settingsSync"
        /// Whether settings that are as TaskMenu comes with them were told
        /// from chosen ones, which older versions didn't.
        static let settingsFollowDefaultsKey = "settingsFollowDefaults"
        /// Why the settings sync turned itself off, until it is turned on.
        static let settingsSyncNoteKey = "settingsSyncNote"
        /// False on a new device until its user has the settings sync on or
        /// declined it; true where TaskMenu was used before.
        static let settingsSyncDecidedKey = "settingsSyncDecided"
        /// Whether this device shows the settings list; never synced.
        static let showsSettingsListKey = "showsSettingsList"
        /// The one-time thank-you card (`SupportCard`); never synced.
        static let supportCardFirstUseKey = "supportCardFirstUse"
        static let supportCardCompletionsKey = "supportCardCompletions"
        static let supportCardAnsweredKey = "supportCardAnswered"
    }

    enum Notifications {
        static let dueDateIdentifierPrefix = "dev.crazytan.TaskMenu.dueDate"
    }
}
