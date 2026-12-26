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
`--conflict`, `--accounts 2`, `--list <id>` and `--size WxH`.

## Files

- `App/` - the window. `TaskMenuApp` starts it and receives links,
  `LaunchOptions` and `AppStateFactory` set it up, `MainWindow` holds the header,
  list, status line and Add field, `TaskListView` and `TaskRowWidget` draw the
  tasks, `TaskEditorView` and `DateButton` edit one, `SignInPage`,
  `AccountsDialog`, `Questions` and `MenuPopover` do what they say, and
  `Observing` reruns code when `AppState` changes.
- `Core/` - `InstalledConfig` (the values Info.plist holds on the Mac),
  `FileCoordinator` (a lock per file, in the runtime folder), `FoundationGaps`,
  `TaskWidgetChangeSignal`.
- `Shims/` - modules named like the Apple frameworks the shared files import,
  over the desktop's own libraries (`CLinuxServices`: GLib, GIO, libsecret).
  `Security` keeps sign-ins in the Secret Service (GNOME Keyring, KWallet) and
  never in a file; when saving fails the window says so. `UserNotifications`
  and `WidgetKit` do nothing yet.
- `Tests/` - tests of these stand-ins. `swift test` also runs the shared tests
  listed in `Package.swift`. The password store test needs an unlocked store
  and `TASKMENU_TEST_SECRETS=1`.
- `scripts/` - `install.sh` and `package.sh`.

## Not there yet

Top bar icon, reminders, saved views, formatted notes, multi-select, panes,
settings sync and a .deb package.
