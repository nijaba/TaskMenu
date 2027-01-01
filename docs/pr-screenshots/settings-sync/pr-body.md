Closes #68. A new Sync tab in Settings has one switch, off by default. With it on, a few settings are the same on every device signed in to the same Google account. They are kept in a "TaskMenu settings" list in the user's Google Tasks, as described in the issue. This is the Mac part. The iPhone and iPad app only hides the list for now.

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/72bd7c1e1904bbe5004b268516af98bca0a43982/docs/pr-screenshots/settings-sync/sync-on-dark.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/72bd7c1e1904bbe5004b268516af98bca0a43982/docs/pr-screenshots/settings-sync/sync-on-light.png" alt="The Sync tab with the sync on, the time of the last sync, a line it can't read, and the Delete Synced Settings button" width="500"></picture>

A new device is asked once:

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/72bd7c1e1904bbe5004b268516af98bca0a43982/docs/pr-screenshots/settings-sync/question-new-device-dark.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/72bd7c1e1904bbe5004b268516af98bca0a43982/docs/pr-screenshots/settings-sync/question-new-device-light.png" alt="Card in the popover: Keep your settings the same on all your devices?" width="300"></picture>

The accounts and tasks in the pictures are made up. Signed out, the switch is greyed out and a line says to sign in first.

It builds on the fixed views (#82) and is based on main at 4248aaf. As you said on #68, there is no hurry: the other PRs can go first.

## How it behaves

- **Turning it on:** the settings already in the list win, and those only changed on this device are added.
- **Only what someone changed is in the list.** A setting nobody touched follows the defaults of the installed version, so an update can change a default without overwriting anyone's choice.
- **After that,** each device sends only what was changed on it, a few seconds after the change. It reads the list with every refresh.
- **A device new to TaskMenu** joins by itself if the account already has the list. If not, the popover asks once whether to start one. Existing installations are never asked.
- **Lines it can't read** stay as they are, and Settings names them. Settings written by other versions are left alone.
- **Hiding the list:** the picker, the widget, the counts and the reminders don't see it. Lists can't be given its name in the app.
- **Turning it off** keeps the settings, here and in the list. Delete Synced Settings… removes the list, unless someone added other tasks to it.
- **If the list is deleted in Google Tasks,** the sync turns itself off and every device keeps its settings.

## How it works

- `SettingsText` reads and writes the lines, `SettingsSyncModel` merges them, and `SettingsSync` talks to Google. `AppState` only provides the settings and applies them.
- It uses the existing Tasks API client: no new permission, package or entitlement.
- While it is on, each refresh makes two more Google requests. While it is off, none, except the check on a new device.
- **Views:** I have decided to keep the views logic that I previously implemented behind the scenes, because it allows us to create additional default views in the future at very little cost. It's how we store the definition of views, but apart from the configuration files, it's invisible to the user unless they add a view there.
- **Defaults:** the four built-in views are now defined in a text file in the app, `DefaultViews.txt`, in the same format as the list. A "Defaults" task in the list shows the default settings and views as commented-out lines. The app writes it and never reads it.
- The README and privacy policy describe the list.
- **To make the list clearer,** as you asked on #68, a new one starts with a task named "About this list". Its note says what the list is for, and what happens if someone deletes it.

## Tests

- **Mac:** 1,872 tests, 0 failures, 8 skipped (they need a real Google account or special signing, or only record test data)
- **iPhone:** 106 tests, 0 failures, on iOS 26.2
- **Builds:** the development, App Store and direct-download versions, and the iPhone app, build without warnings (Xcode 27.3)
- **By hand, with made-up accounts:** turning the sync on and off, and the questions in the popover
- **On several devices:** tested with the version in my fork, which this one is ported from. The list format has changed since (only changed settings, and the defaults). This branch itself has only run on one Mac, with made-up accounts.

New tests cover the text format, merging changes from two devices, joining, lost connections, deleted lists, the new device question, defaults that change in an update, views, and the Sync tab.

To see it without signing in, launch with `--testing-window --settings-sync --settings sync`. Use `--sync-question` instead for the question on a new device.

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01WBAurxQGU47wAEDJ5BavfE
