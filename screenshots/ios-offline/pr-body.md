Part of #57. Offline, conflicts, reminders and background refresh for TaskMenu on iPhone and iPad. It builds on #95, which adds task details and whose two commits show here too until it is merged; the last commit is this one's.

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/taskmenu/a7fabed330ed25fc6ce086ca747f1a74f8061c10/screenshots/ios-offline/offline-dark.png"><img src="https://raw.githubusercontent.com/nijaba/taskmenu/a7fabed330ed25fc6ce086ca747f1a74f8061c10/screenshots/ios-offline/offline-light.png" width="220" alt="The offline line under the list's title"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/taskmenu/a7fabed330ed25fc6ce086ca747f1a74f8061c10/screenshots/ios-offline/review-dark.png"><img src="https://raw.githubusercontent.com/nijaba/taskmenu/a7fabed330ed25fc6ce086ca747f1a74f8061c10/screenshots/ios-offline/review-light.png" width="220" alt="Choosing between two versions of a task"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/taskmenu/a7fabed330ed25fc6ce086ca747f1a74f8061c10/screenshots/ios-offline/settings-dark.png"><img src="https://raw.githubusercontent.com/nijaba/taskmenu/a7fabed330ed25fc6ce086ca747f1a74f8061c10/screenshots/ios-offline/settings-light.png" width="220" alt="The Sync section in Settings"></picture>

## What it does

- **Offline:** a line under the title says so, with how old the tasks are or how many changes wait. It is orange, not a red error. The app opens on the tasks of every list it saved last.
- **Review:** when a change clashes with one made elsewhere, a sheet shows both versions and you keep one. Nothing is sent before that.
- **Reminders:** at 9:00 on the day a task is scheduled, from every list. A tap opens the task; another one that is open is saved and closed first. If notifications are off for the app, Settings links to where iOS turns them on.
- **Every minute** the list on screen is fetched again, as in the Mac's popover (#77).
- **Background refresh:** when iOS allows it, the app sends what waits and fetches every list, so a task added on another device gets its reminder too. iOS picks the moment. There is a switch in Settings, which also shows the last refresh.

## What changes on the Mac

With several accounts, a reminder names its account, on both apps.

One fix: a task created offline got a new ID once Google had it, and could remind you twice; now its reminder moves to the new ID. A later day's reminder that has gone missing is also scheduled again.

## How it works

- The queue, the conflicts and the reminders are the Mac's. New in `AppState`: `refreshInBackground()`, `finishLostSignIn()` and `isConnectionError`.
- A background refresh never signs out by itself. If Google refused the sign-in meanwhile, the app says so when it is next opened.
- iOS asks to allow notifications once a task with a date is loaded, and only while the app is on screen.
- `Info.plist` gets the `fetch` background mode and the refresh's identifier.

## To try it

In a Simulator, scheme `TaskMenuiOS`: `--testing-window --offline`, `--testing-window --conflict`, or `--testing-window --reminders`.

## Tests

- iPhone (Simulator, iOS 27.2): 157 tests pass.
- Mac: 1,790 tests ran: 1,781 passed and 8 skipped themselves, because they need a real account or a signed app or only record test data. One failed, `testAListNamesTheNewDayAtMidnight`, which you have fixed in main since.
- Tried in the Simulator: the offline line, Review, Settings, and tapping a reminder with the app open and closed.

Known, and small: on iPad, when a reminder is tapped over another open task, "This Task Is Gone" shows for a moment while that one closes.

Not tried: a refresh that iOS starts by itself, and a real iPhone.

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01WBAus1GE746ds9Yaj5efwy
