# TaskMenu for Linux

Google Tasks in a small window, for GNOME and other Linux desktops. It uses the
same models and services as [TaskMenu for Mac, iPhone and iPad](https://github.com/crazytan/TaskMenu).
It needs libadwaita 1.5 (Ubuntu 24.04 or later) to run and Swift 6.3 to build.
The window uses [swift-adwaita](https://github.com/makoni/swift-adwaita).

Much of the code is written with AI and checked by people.

## Build and install

```bash
git submodule update --init          # Apple/, the shared files at a fixed commit
sudo apt install libadwaita-1-dev libgtksourceview-5-dev libsecret-1-dev
swift build --product taskmenu
TASKMENU_CONFIG=test-config.txt swift test

scripts/install.sh                   # builds a release into ~/.local
scripts/package.sh                   # build/taskmenu-ubuntu-<arch>.tar.gz for a computer without Swift
packaging/build-deb.sh build         # .deb files, from a complete source archive
```

`Package.swift` lists the shared files one by one. `scripts/move-apple.sh <commit>`
moves `Apple/` to a newer commit; a file the app newly needs has to be added to
the list. The version is in `VERSION`.

Google sign-in needs `Config.xcconfig`, passed to `install.sh` as its argument
or found in the repository root. The app reads the first of `$TASKMENU_CONFIG`,
`~/.config/taskmenu/Config.xcconfig` and `<prefix>/share/taskmenu/Config.xcconfig`.
It holds the values of one of two kinds of OAuth client:

- **Desktop app** (recommended, and the one for packages): `GOOGLE_CLIENT_ID` and
  `GOOGLE_CLIENT_SECRET`. The browser brings Google's answer to the running app on
  `http://127.0.0.1:<port>`, a port open only while a sign-in waits
  (`LoopbackWebAuthenticator`). Google gives these clients a secret that it does
  not count as one; still, never commit either value.
- **iOS**: `GOOGLE_CLIENT_ID` and `GOOGLE_REDIRECT_SCHEME`, without a secret. Google
  answers through the client's own link scheme, which `dev.nijaba.TaskMenu.desktop`
  opens with `taskmenu <link>`; that second process hands the link to the running
  app. A build run without `install.sh` can never get that answer.

Going from one client to another signs every account out.

## Without Google

`taskmenu --testing-window` opens the seeded lists in memory, with no network
and no password store. It also takes `--demo`, `--signed-out`, `--offline`,
`--conflict`, `--accounts 2`, `--list <id>`, `--size WxH`, `--two-lists`,
`--panes column|lists` (other ways to split the window),
`--view` (opens a saved view), `--fixed-view today` (or scheduled, all, completed), `--settings-sync`, `--settings-list`, `--view-clash` (with it),
`--sync-question`, `--panel` (the panel under the icon, also without the add-on),
`--popover-panes` (the same with its panes on), `--settings [tab]` (opens Settings), `--update` (a newer version to offer) and `--reminders` (real notifications for the seeded tasks).
`--support-card` shows the thank-you card and `--support` the window it opens.
`--background`, which Start at login uses, starts without a window.

## Files

- `App/PanelGrips.swift` - where the panel is dragged to another size: its sides
  and bottom from the inside, and a visible grip in both bottom corners.
- `App/` - the window. `TaskMenuApp` starts it and receives links,
  `LaunchOptions` and `AppStateFactory` set it up. `MainWindow` holds the
  panes, the status line and the keys. `TaskPanes` shows the layout of the
  shared `WindowPaneLayout`, lists and the open task, in `PaneSplit` (panes with
  lines to drag) and `PaneFrame` (one pane, which docks beside another);
  `PaneRoom` says what a list has room for in its pane. Panes without room hide
  one at a time (`panesToHide`), and a tiny window shows only the list used
  last. The panel shows the same panes with Show Panes on, else one list or two;
  with one list and from 560 wide, an open task shows beside it.
  `ListPaneView` is one list with its header (`ListHeaderButtons`,
  `ListNameField`, `CompletedHeader`), menu, selection, dragging and
  search, over `TaskListView`, `TaskRowWidget` (with `TaskTitleLine`), `HeadingRow` and `NewTaskField`.
  `ListRow` says which rows there are, with a `CompletedSubtasksRow` over a
  task's completed subtasks and a `SubtaskField` for new ones, `TaskHold` keeps
  them still for half a second after a click on a circle, `SlidingRow` moves
  them, and `TaskRowDrop` says where a dragged task goes.
  `TaskEditorView` edits a task beside the list or over it, both in `EditorPages`,
  with `TaskTitleField`, `NotesEditor` (over `NotesFormatBar` and
  `FormattedNotes`), `EditorDetails` (the dates, each a `DateButton`, and the
  list) and `EditorSubtasks`. Its circle is the iPhone's `TaskDraft.toggleDone`.
  With more than five subtasks, `NotesEditor` cuts long notes with Show More.
  Every way out of it saves but Escape, which puts back `OpenedFields` after a
  question. Nothing typed is dropped without asking (`Questions.discard`); keep
  that for new fields too. `TextBox` is a field whose text wraps, and
  `NotesMarkup` turns links and Markdown
  into Pango markup. `ViewEditorDialog`, `SettingsSyncQuestions`,
  `ShortcutsDialog`, `AccountBadge`, `SignInPage`, `Questions`,
  `SignOutQuestion` and `MenuPopover` (with submenus) do what they say.
  `OpenPopovers` keeps the window's bottom line still while a menu or calendar is open.
  `SettingsWindow` has the tabs, names and order of the Mac's Settings, with
  `AccountsSection` and `UpdatesSection` (version, updates, links).
  `SupportWindow` opens from there and from
  `SupportCardView`, the one-time card over the field for new tasks. The "…" menus have
  the Mac's items in the Mac's order; keep them so.
  `StatusMarks` has the status line's icon and sync progress.
  `AppLinks` asks the desktop which app opens `claude://` and the like.
  `GnomeAddOn` talks to the add-on below for `TaskPanel`, `WindowOnTop` (Keep on
  Top), `WindowFrost` (the see-through background) and `DesktopShortcut`.
  `DesktopPresence` has the top bar icon (`TopBarIcon`, over D-Bus) and Start at
  login, `DesktopReminders` the notifications. `Observing` reruns code when
  `AppState` changes.
- `Core/` - `PanelSizes` (the panel's size with one list, two and panes, in the
  shared `popoverSize` settings), `TaskLayoutTier` (what fits in a window),
  `AppUpdates` (the check for a newer version), `InstalledConfig` (the values Info.plist holds on the Mac),
  `LoopbackWebAuthenticator` (sign-in with a desktop client),
  `FileCoordinator` (a lock per file, in the runtime folder), `FoundationGaps`,
  `TaskWidgetChangeSignal`, `ReminderSchedule` (says when a reminder is due,
  which on Apple's systems the system does), `InstalledVersion`, `UbuntuUpdateChecker`, `LoginItem` and
  `SavingUserDefaults` (writes the settings, `~/.config/taskmenu.plist`).
- `GnomeExtension/` - the add-on for GNOME, see below.
- `Resources/` - the top bar's icon.
- `Shims/` - modules named like the Apple frameworks the shared files import,
  over the desktop's own libraries (`CLinuxServices`: GLib, GIO, libsecret).
  `Security` keeps sign-ins in the Secret Service (GNOME Keyring, KWallet) and
  never in a file; when saving fails the window says so. `UserNotifications`
  (see `ReminderSchedule` instead) and `WidgetKit` do nothing.
- `Tests/` - tests of these stand-ins. `swift test` also runs the shared tests
  listed in `Package.swift`. The password store test needs an unlocked store
  and `TASKMENU_TEST_SECRETS=1`.
- `scripts/` - `install.sh`, `install-panel.sh`, `package.sh`, `version.sh` and `move-apple.sh`.
- `packaging/` - `source-archive.sh` (all sources in one file, for builders without
  a network), `install-files.sh` (puts files in place for any package),
  `build-deb.sh` and `debian/`, `try-package.sh` (runs a .deb apart from the
  installed app, with a real Google client), the app's store entry and its man page.

## Desktop

The top bar icon needs a place for such icons: Ubuntu's own AppIndicators
extension, or KDE. With the icon shown, closing the window leaves the app
running; without it, closing ends the app. The number beside it counts open
tasks, or those scheduled for today, in every account (Settings); KDE shows the
icon alone.

While the app runs it shows the reminders itself. For when it does not,
`ReminderTimer` keeps a systemd timer of the user's own
(`dev.nijaba.TaskMenu.reminders`) with the times to come. It starts
`taskmenu --remind`, which shows what is due, unless the app runs, and ends. A
click on one starts the app through the D-Bus service that `install.sh` adds.
A task scheduled on another device while TaskMenu is closed has no reminder
until TaskMenu runs again.

## Updates

`install.sh` and `package.sh` write the version from `VERSION` and the
commit to `share/taskmenu/version`. Once a day, unless turned off in Settings,
the app looks at the releases of github.com/nijaba/TaskMenu and offers the
newest with a `taskmenu-ubuntu-*` file and a tag such as `v1.8.0`. Without one
there is nothing to offer.

## The add-on for GNOME (experimental)

`scripts/install-panel.sh` installs an add-on for GNOME, which starts at the
next login. It does what an app may not do itself on Wayland:

- the task panel: it draws the icon in the top bar and places the panel, a
  second `MainWindow` of the app, under it. A right click gives Settings and
  Quit. A click on the dock, the top bar or the empty desktop closes the panel.
  Pinned (`isPopoverPinned`) it stays, over other windows, but under an app in
  full screen and under TaskMenu's own windows while they are in use; a click on
  the icon brings it over from another workspace. The add-on also resizes the
  open panel, as GNOME keeps the size a window was dragged to.
- Keep on Top: the window stays over the others and on every workspace, but
  behind another app in full screen. The Mac's also gives way to a maximized
  window; here most windows are maximized, and it would hardly ever be on top.
- the frosted background: the app draws its window see-through and the add-on
  blurs what is behind. Off by default and marked experimental in Settings, as
  it glitches on some screens; Ubuntu keeps this switch to itself, apart from
  the Mac's Reduce transparency, which is synced.
- the shortcut, from any app: it opens or closes the panel, which stays open
  as if pinned when Settings says so. With the icon turned off it shows and
  hides the window. It is the Mac's setting (Command is Super, Option is Alt),
  stored by the key's place on the keyboard.

They talk over D-Bus (`dev.nijaba.TaskMenu.Panel`, described in
`extension.js`). An add-on of an earlier version does what it can.

- Without the add-on, or when it is off or fails to show its icon, the app
  shows its usual icon with a menu. When only the placing fails, the panel
  opens where GNOME puts it. While an earlier add-on runs, until the next login,
  the panel closes and opens again for a new size.
- GNOME turns off an add-on whose `metadata.json` does not name its version.
  So each new GNOME, every six months, needs a test and a new number there.
  Tested on 46, 49, 50 and 51.

## Not there yet

A .deb package.
