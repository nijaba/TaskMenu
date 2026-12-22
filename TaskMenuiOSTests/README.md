# TaskMenuiOSTests

Runs in the iOS Simulator, inside the app, which starts signed out on fakes while testing.

- `IOSAppTests.swift` - launch switches, the testing states (two accounts, demo, offline, Add Account), lists grouped by account, task rows and search, due-date and "Updated" labels.
- `IOSTaskEditingTests.swift` - saving an open task (including refused, offline and after another list opened), adding with notes and a due date, drops, due-date choices, hiding completed tasks.
- `IOSKeychainTests.swift` - a sign-in in the Simulator's real Keychain survives relaunches.

The target also compiles the Mac tests of the shared code, listed one by one in `project.yml` under `TaskMenuiOSTests`. Left out: tests of AppKit views and windows, `GitHubUpdateCheckerTests` (not compiled on iOS) and `TaskWidgetIntentMetadataTests` (iOS has no widget yet).
