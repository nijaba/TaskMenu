# AGENTS.md

Entry point for coding agents working on TaskMenu. Keep this file short and repo-wide; put folder-specific implementation notes in the nearest `README.md`.

## Project Snapshot

- Native macOS menu bar app for Google Tasks, and an iPhone/iPad app (SwiftUI, iOS 17.4+, with its own widget) that shares its models and services.
- Swift 6, AppKit UI, macOS 14.4+, `@Observable`, strict concurrency.
- XcodeGen build graph targeting Xcode 26.4 project settings: edit `project.yml`, then regenerate `TaskMenu.xcodeproj`.
- Targets: `TaskMenu`, `TaskMenuWidget` and `TaskMenuTests` (Mac); `TaskMenuiOS`, `TaskMenuiOSWidget` and `TaskMenuiOSTests` (iOS). Both widget targets compile the `TaskMenuWidget` folder. The iOS targets list each shared file by path in `project.yml`: a new file the iOS app needs has to be added there too, and a shared file must not import AppKit outside `#if os(macOS)`.
- Ubuntu app: built by the root `Package.swift` (not by Xcode) from the same shared files plus `TaskMenuUbuntu/`. A new shared file has to be added to its file list too, and a shared file must keep building on Linux: guard Apple-only code with `#if canImport(…)` or `#if os(…)`.
- Two XcodeGen specs: `project.yml` makes the checked-in `TaskMenu.xcodeproj` (development and the Mac App Store, no updater), and `project-direct.yml` adds Sparkle and `DIRECT_DOWNLOAD_BUILD` and makes the gitignored `TaskMenuDirect.xcodeproj` (the DMG). App Review guideline 2.4.5(vii) forbids an updater in the App Store build, so update code stays behind `#if DIRECT_DOWNLOAD_BUILD`.
- Configurations: `Debug`, `Release` (direct-download DMG), and `AppStore`. Only `AppStore` defines `APP_STORE_BUILD`, which compiles out the donation link for guideline 3.1.1. Changes near either feature must keep both variants building; see `docs/RELEASING.md`.
- App shape: no Dock icon and no main app window; UI is presented from an AppKit status item popover.
- External surface area: Google OAuth 2.0 with PKCE, Google Tasks REST API, Keychain token storage, UserNotifications for due-date reminders, Sparkle updates in the direct download, MetricKit payload persistence.

## Open The Local Doc First

- `TaskMenu/README.md` - app-target map, lifecycle, and state flow.
- `TaskMenu/Models/README.md` - app state, Google models, ordering, search, and mutation rules.
- `TaskMenu/Services/README.md` - OAuth, Google Tasks API, keychain, notification, MetricKit, update checks, and service-injection guidance.
- `TaskMenu/Views/README.md` - popover UI ownership, task-list interactions, settings, and view-testable helpers.
- `TaskMenu/Utilities/README.md` - constants, OAuth config values, and date formatting expectations.
- `TaskMenu/Resources/README.md` - Info.plist, entitlements, URL schemes, app icons, and generated asset notes.
- `TaskMenuTests/README.md` - unit-test map, test doubles, and focused test selection.
- `TaskMenuUbuntu/README.md` - the Ubuntu app: building, installing, window, stand-ins for Apple frameworks.
- `TaskMenuiOS/README.md` - the iPhone and iPad app: screens, launch, testing switches.
- `TaskMenuiOSTests/README.md` - iOS tests and which Mac tests also run on iOS.
- `AppStorePreviews/README.md` - generated marketing/App Store preview assets.
- `docs/OUR-CHOICES.md` - where this fork differs from crazytan/TaskMenu on purpose; read it before merging anything from there.

## Repo-Wide Rules

### Coding Style

- Use Swift concurrency APIs that compile with `SWIFT_STRICT_CONCURRENCY: complete`.
- Keep `AppState` on the main actor and make view-facing mutations flow through it unless a folder README names a narrower owner.
- Keep network and token operations in services; views should call `AppState` methods, not Google APIs directly.
- Keep models `Codable` and `Sendable`.
- Prefer Apple frameworks and SF Symbols. Do not add package dependencies without a strong reason. Sparkle, in the direct download only, is the one exception.
- Avoid force unwraps on network, OAuth, keychain, notification, or plist-derived data.

### Workflows

- Put temporary agent artifacts such as handoff specs, investigation notes, scratch scripts, and build logs under `scratch/`; it is gitignored and must not contain files intended to ship.
- If you add, remove, rename, or retarget source files, update `project.yml` and run `xcodegen generate`.
- When files are added or deleted, update the corresponding folder-local `README.md` in the same change so its file map and ownership notes stay current.
- Keep `TaskMenu.xcodeproj` generated; do not hand-edit it.
- Do not commit `Config.xcconfig`; it contains local OAuth and signing values. `BuildConfig.xcconfig` is the committed entry point that includes it, plus the generated `BuildMetadata.xcconfig` git-commit stamp.
- Preserve the menu-bar-only behavior for app launches.
- Update `CHANGELOG.md` before committing feature or bug-fix work, under `## Unreleased` when present.

### Version Control Notes

- Default to the current branch. When explicitly asked to commit/push, commit a focused logical change and push directly to `main`.
- Do not create a feature branch or pull request unless the user asks.

## Build And Test

```bash
xcodegen generate

xcodebuild build -project TaskMenu.xcodeproj -scheme TaskMenu \
  -configuration Debug \
  -destination "platform=macOS"

xcodebuild test -project TaskMenu.xcodeproj -scheme TaskMenu \
  -configuration Debug \
  -destination "platform=macOS" \
  -only-testing:TaskMenuTests/AppStateTests

xcodebuild build -project TaskMenu.xcodeproj -scheme "TaskMenu (App Store)" \
  -configuration AppStore \
  -destination "platform=macOS"

xcodebuild test -project TaskMenu.xcodeproj -scheme TaskMenuiOS \
  -destination "platform=iOS Simulator,name=iPhone 17"

# The direct download, with Sparkle. Needed when a change touches updates.
xcodegen generate --spec project-direct.yml
xcodebuild build -project TaskMenuDirect.xcodeproj -scheme TaskMenu \
  -configuration Debug \
  -destination "platform=macOS"
```

- Don't point both projects at one `-derivedDataPath`: a Sparkle.framework left over from the direct build ends up in the other app.
- When verifying a fix or new feature, run only the minimal relevant `-only-testing:` slice.
- `scripts/test_in_vm.sh [-only-testing:…]` runs the Mac tests in a temporary virtual machine, so they do not take over the screen; see `scripts/README.md`.
- OAuth-enabled app launches require a local `Config.xcconfig` copied from `Config.xcconfig.example` with `GOOGLE_CLIENT_ID` and `GOOGLE_REDIRECT_SCHEME`.

## UI Tasks (Agent Self-Verification)

To see and verify UI changes without credentials, launch the app with `--testing-window` argument.
Remember to always run the full UI verification loop first before working on any changes to discover
any issues early (e.g., macOS permission issues).

- The task UI opens in a regular window (signed-in state, seeded fake tasks) instead of the menu bar popover.
- Seeded data covers five lists: "Seeded Tasks" (subtasks, completed section, delete target, a title and notes with clickable links, notes previews on a parent, a subtask and a completed task, and "Prepare launch review" with Markdown notes: heading, bold, checklist, code, link, quote), "Due Dates" (overdue/today/tomorrow/future due dates on parents and subtasks, plus standalone due-today (with a note long enough to truncate) and undated roots so "Sort by" → "Scheduled" visibly reorders it; also rows with a later, tomorrow, today, passed or only a deadline, and one that refuses a deadline the way Google does on repeating tasks), "Long Subtasks" (a parent with 12 subtasks for scroll behavior, and long notes that are cut with Show More), "Empty List" (empty state), and "All Completed" (`seeded-completed`, no open tasks above the Completed section). Switch lists with the picker at the top.
- Adding `--signed-out` starts on the sign-in screen instead of a seeded signed-in state, which is how to reach the "Explore the Demo" button and exercise demo mode.
- Adding `--demo` opens directly in demo mode on the realistic sample lists (Today/Work/Personal). This is the state the App Store preview sources are captured from.
- Adding `--side-by-side` starts with the two-pane layout on; `--secondary-list <id>` picks the right pane's seeded list.
- Adding `--accounts 2` seeds a second fake signed-in account ("work@example.com", lists `work-projects` and `work-team`) so the grouped list picker, Settings › Account and two accounts side by side can be checked; Add Account there adds a third fake account instead of opening Google. `--settings [pane]` opens Settings beside the window, on that pane if one is named (`general`, `tasks`, `sync`, `account` or `about`), and `--open-list-picker` opens the first pane's list picker once the lists load, so those screenshots need no clicking.
- Adding `--view` (implies `--accounts 2`) seeds a saved view, "Due Dates and Work", that merges the first account's `seeded-due-dates` list with the whole second account, sorted "By list", and shows it in the first pane once the lists load, so the merged rows, their list tags with account initials, and the view's sort menu need no clicking.
- Adding `--fixed-view <name>` (`today`, `scheduled`, `all` or `completed`) shows that view in the first pane once the lists load.
- Adding `--select <n>` starts with the first n open tasks selected, for multi-select screenshots.
- Adding `--panes column` sets panes with two lists stacked on the left and the editor pane on the right; `--panes lists` with two lists side by side and no editor pane (a list then opens its editor over itself). Each pane's "…" menu has Split Right/Down, Move Pane, Show as Editor/List and Close Pane; panes reset on relaunch like everything else.
- Adding `--popover-panes` shows the panes in the popover stand-in (its "…" > Show Panes), with the `--panes` layout if one is given.
- Adding `--text-size <percent>` (e.g. `--text-size 150`) starts at that text size (snapped to the 80–200% steps); ⌘+ / ⌘− / ⌘0 change it while it runs.
- Adding `--settings-sync` (implies `--accounts 2`) joins settings shared by "another device": a "TaskMenu settings" list with a view, an account name and one mistyped line. Add `--settings sync` to see Settings Sync. The iOS app has it too. `--settings-list` is `--settings-sync` with the hidden settings list shown, as after five clicks on the version number in Settings. `--sync-question` (implies `--accounts 2`) asks a new device's one question about the settings sync, in both apps. `--view-clash` adds to `--settings-sync` a view here with the synced one's name, so it asks which to keep.
- Adding `--popover-size <width>x<height>` (e.g. `--popover-size 480x640`) opens at that size, as if the popover's edges had been dragged; 320x480 (641x480 with two lists) is the smallest. From 560 wide with one list, an open task shows beside it. The stand-in's edges can be dragged like the popover's.
- Adding `--list <id>` (e.g. `--list seeded-due-dates`) switches to that seeded list after the first load, and `--sort-due-date` (or `--sort-last-modified`) starts with the list sorted by due date (or last modified), and `--sort-reversed` reverses it, so sort screenshots need no clicking. The "Due Dates" list's roots carry varied `updated` times so "Last modified" visibly reorders it, and fake edits stamp `updated` like Google does.
- Adding `--solid` turns on Reduce transparency, so a screenshot isn't tinted by the wallpaper, and `--dark` shows the dark look without changing the Mac's setting. Both work with `--capture`.
- Adding `--announce-window` prints the window's number for `screencapture -l`. `python3 AppStorePreviews/screenshot_tour.py` uses it to photograph every main screen in one go.
- Everything is in memory: no Keychain access, no Google credentials, no network, no notifications, no update checks, no login-item registration (the Settings "Launch at login" switch flips an in-memory fake), no persisted defaults. Task mutations (add, add subtask, edit, complete, delete), creating a list from the picker's "New List…" item, and renaming or deleting the list shown from the same picker work against the fake API and reset on relaunch. The fake refuses to delete the first list ("Seeded Tasks") the way Google refuses the default list, so its Delete item is greyed out.
- Adding `--offline` opens on the seeded lists restored from a saved task cache (saved 25 minutes earlier) with every Google call failing like a lost connection, so the "Offline · showing tasks saved at …" status line strip shows.
- Adding `--other-account-edits` signs in as a second account while a first one left three unsent edits, so the "Delete 3 unsynced changes?" question shows.
- Adding `--offline-queue` loads the seeded lists, cuts the fake network and makes three edits, so the "Offline · 3 changes waiting" status line shows. A Go Online / Go Offline button in the window's title bar flips the fake network (writes take 0.7 s, so the sync progress bar is visible). Adding `--conflict` also changes one edited task "on another device", so going online ends on the conflict Review strip.

To try offline mode on a real Google account without turning off Wi-Fi, use a Debug build: its "…" menu has a Force Offline item (`AppState.forcesOffline`, compiled only under `#if DEBUG`, not saved across launches). While it is checked TaskMenu treats the network path as down, so edits queue and nothing is sent; unchecking it acts like the connection returning, starts the sync and refreshes from Google. While it is checked, nothing is fetched from Google either. To try a launch with no connection, start a Debug build with `--force-offline` (for example `open TaskMenu.app --args --force-offline`): Force Offline is on before the first load, so the app opens on its saved copy. Release and AppStore builds do not contain either.
- Take screenshots with `screencapture` to inspect rendering, then kill the process when done.
- Fakes live in `TaskMenu/Testing/TestingWindowFakes.swift` (`TestingWindowTasksAPI` and friends, shared with the iOS app); the network switch of `--offline-queue` is at the bottom of `TaskMenu/TaskMenuApp.swift`; extend the seeded data there if a UI state you need is missing.

## Security And Privacy Reminders

- OAuth refresh/access tokens belong in Keychain only.
- Keep sandbox and hardened-runtime settings intact.
- Network access should stay limited to explicit product features: Google OAuth, Google Tasks, token revocation, and, in the direct download only, Sparkle's daily update check and downloads. That check sends no account or task data.
- MetricKit payloads are currently persisted locally; do not add upload behavior without explicit opt-in and a reviewed privacy path.
