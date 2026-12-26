# TaskMenuUbuntu

The Ubuntu app: a small resizable GTK window over the same models and services
as the Mac, iPhone and iPad apps. It needs Ubuntu 24.04 or later (libadwaita
1.5) and Swift 6.3 to build. The window uses
[swift-adwaita](https://github.com/makoni/swift-adwaita), pinned in the root
`Package.swift`, which also lists the shared files the app compiles.

## Build and install

```bash
sudo apt install libadwaita-1-dev libgtksourceview-5-dev libsecret-1-dev
swift build --product taskmenu
swift test

TaskMenuUbuntu/scripts/install.sh    # builds a release into ~/.local
TaskMenuUbuntu/scripts/package.sh    # build/taskmenu-ubuntu-<arch>.tar.gz for a computer without Swift
```

Google sign-in needs `Config.xcconfig` with `GOOGLE_CLIENT_ID` and
`GOOGLE_REDIRECT_SCHEME` of an iOS-type OAuth client, passed to `install.sh` as
its argument or found in the repository root. The app reads the first of
`$TASKMENU_CONFIG`, `~/.config/taskmenu/Config.xcconfig` and
`<prefix>/share/taskmenu/Config.xcconfig`.

Sign-in opens the default browser. Google answers through the client's own link
scheme, which `dev.nijaba.TaskMenu.desktop` opens with `taskmenu <link>`; that
second process hands the link to the running app. A build run without
`install.sh` can therefore show the sign-in page but never get the answer.

## Without Google

`taskmenu --testing-window` opens the seeded lists in memory, with no network
and no password store. It also takes `--demo`, `--signed-out`, `--offline`,
`--conflict`, `--accounts 2`, `--list <id>`, `--size WxH`, `--two-lists`,
`--view` (opens a saved view), `--settings-sync`, `--view-clash` (with it),
`--sync-question`, `--update` (a newer version to offer) and `--reminders` (real notifications for the seeded tasks).
`--background`, which Start at login uses, starts without a window.

## Files

- `App/` - the window. `TaskMenuApp` starts it and receives links,
  `LaunchOptions` and `AppStateFactory` set it up. `MainWindow` holds the
  columns (one or two lists, the open task), the status line and the keys;
  `ListPaneView` is one list with its header (`ListHeaderButtons`,
  `ListNameField`, `CompletedHeader`), menu, selection, dragging and
  search, over `TaskListView`, `TaskRowWidget` (with `TaskTitleLine`) and `NewTaskField`.
  `ListRow` says which rows there are, with a `CompletedSubtasksRow` over a
  task's completed subtasks and a `SubtaskField` for new ones, `TaskHold` keeps
  them still for half a second after a click on a circle, `SlidingRow` moves
  them, and `TaskRowDrop` says where a dragged task goes.
  `TaskEditorView` edits a task beside the list, or over it in `EditorPages`,
  with `TaskTitleField`, `NotesEditor` (over `NotesFormatBar` and
  `FormattedNotes`), `EditorDetails` (the dates, each a `DateButton`, and the
  list) and `EditorSubtasks`. `TextBox` is a field whose text wraps, and
  `NotesMarkup` turns links and Markdown
  into Pango markup. `ViewEditorDialog`, `SettingsDialog`,
  `SettingsSyncQuestions`, `ShortcutsDialog`, `AccountsDialog`, `AccountBadge`,
  `SignInPage`, `Questions` and `MenuPopover` do what they say.
  `SettingsDialog` gets its last parts from `SettingsTransferSection` (settings
  to and from the clipboard) and `UpdatesSection` (version, updates, links).
  `StatusMarks` has the status line's icon and sync progress.
  `AppLinks` asks the desktop which app opens `claude://` and the like.
  `DesktopPresence` has the top bar icon (`TopBarIcon`, over D-Bus) and Start at
  login, `DesktopReminders` the notifications. `Observing` reruns code when
  `AppState` changes.
- `Core/` - `InstalledConfig` (the values Info.plist holds on the Mac),
  `FileCoordinator` (a lock per file, in the runtime folder), `FoundationGaps`,
  `TaskWidgetChangeSignal`, `ReminderSchedule` (says when a reminder is due,
  which on Apple's systems the system does), `UbuntuSettingsStore` (the settings
  this app shares as text), `InstalledVersion`, `UbuntuUpdateChecker`, `LoginItem` and
  `SavingUserDefaults` (writes the settings, `~/.config/taskmenu.plist`).
- `App/TaskPanel.swift` and `GnomeExtension/` - the two halves of the task
  panel, see below.
- `Resources/` - the top bar's icon.
- `Shims/` - modules named like the Apple frameworks the shared files import,
  over the desktop's own libraries (`CLinuxServices`: GLib, GIO, libsecret).
  `Security` keeps sign-ins in the Secret Service (GNOME Keyring, KWallet) and
  never in a file; when saving fails the window says so. `UserNotifications`
  (see `ReminderSchedule` instead) and `WidgetKit` do nothing.
- `Tests/` - tests of these stand-ins. `swift test` also runs the shared tests
  listed in `Package.swift`. The password store test needs an unlocked store
  and `TASKMENU_TEST_SECRETS=1`.
- `scripts/` - `install.sh`, `install-panel.sh`, `package.sh` and `version.sh`.

## Desktop

The top bar icon needs a place for such icons: Ubuntu's own AppIndicators
extension, or KDE. With the icon shown, closing the window leaves the app
running; without it, closing ends the app. The number beside it counts open
tasks, or those scheduled for today, in every account (Settings); KDE shows the
icon alone. Reminders come only while it runs.

## Updates

`install.sh` and `package.sh` write the version from `project.yml` and the
commit to `share/taskmenu/version`. Once a day, unless turned off in Settings,
the app looks at the releases of github.com/nijaba/TaskMenu and offers the
newest with a `taskmenu-ubuntu-*` file and a tag such as `v1.8.0`. Without one
there is nothing to offer.

## The task panel (experimental)

`scripts/install-panel.sh` installs an add-on for GNOME that opens the tasks
under the icon in the top bar, as on the Mac; it starts at the next login. On
Wayland only the desktop can place a window there. The add-on draws the icon
and places the window, and the panel itself is a second `MainWindow` of the
app. They talk over D-Bus (`dev.nijaba.TaskMenu.Panel`).

- Without the add-on, or when it is off or fails to show its icon, the app
  shows its usual icon with a menu. When only the placing fails, the panel
  opens where GNOME puts it.
- GNOME turns off an add-on whose `metadata.json` does not name its version.
  So each new GNOME, every six months, needs a test and a new number there.
  Tested on 46, 49, 50 and 51.
- A click on an empty desktop without Ubuntu's desktop icons does not close the
  panel. A click on a window, the top bar or the icon does, and so does Escape.

## Not there yet

Splitting panes freely as on the Mac and a .deb package.
