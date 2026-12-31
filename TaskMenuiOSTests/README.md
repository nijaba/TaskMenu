# TaskMenuiOSTests

Tests of the iOS app target, run in a Simulator. Shared behavior is tested in `TaskMenuTests`; put here only what the iOS screens add.

- `IOSAppTests.swift` - launch switches, the testing states (accounts, demo, offline), lists by account, when the iPad's sidebar shows, the rows of a list (folding, search, empty states) and their date label.
- `IOSTickPauseTests.swift` - ticking: at once, the pause, undoing with subtasks, a refused change, leaving the list.
- `IOSWidgetTests.swift` - what the app does for its widget: opening a tapped list, the shared counts, taking over tasks ticked offline, and the sample tasks of testing mode.
- `IOSKeychainTests.swift` - a sign-in survives relaunches in the Simulator's real Keychain. Needs a signed test host, which the Simulator's default signing gives.

The target also compiles `AppStateTaskCacheTests.swift`, `TaskWidgetIntentMetadataTests.swift` and the test doubles of `TaskMenuTests` listed in `project.yml`.
