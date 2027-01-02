# TaskMenuiOSTests

Runs in the iOS Simulator, inside the app, which starts signed out on fakes while testing.

- `IOSAppTests.swift` - launch switches, the testing states (two accounts, demo, offline, a conflict, Add Account), lists grouped by account, task rows and search, due-date and "Updated" labels.
- `IOSTaskEditingTests.swift` - saving an open task (including refused, offline and after another list opened), adding with notes and a due date, drops (also within a saved view), due-date choices, hiding completed tasks, the circle of an open task (saves first, undone by a second tap).
- `IOSInlineEditTests.swift` - typing in a row: new tasks one after the other, with every detail, as subtasks, offline, in Today, after another list opened; the title of an existing task; the sections of a list and the place of the new row; the keyboard at Return and in the notes.
- `IOSStatusTests.swift` - the line for a lost connection, an error or a conflict, the two cards of a conflict, the search in every list.
- `IOSAccountLookTests.swift` - an account's name, color, icon and place among the accounts.
- `IOSTickPauseTests.swift` - a tap on a circle in the task list: ticked and sent at once, the row stays for a moment, a second tap undoes it, a refused change opens the circle again.
- `IOSSavedViewTests.swift` - a saved view on the task side: its rows and count, switching to and from a list, searching, hidden tasks, new tasks, a view without lists or of an account that has to sign in again, demo mode, deleting it.
- `IOSMarkdownNotesTests.swift` - Markdown notes: the formatted blocks, styles and links, the preview, the format buttons and Return in the notes field, ticking a box; typing during or after a tick is no conflict, notes changed elsewhere are.
- `IOSOfflineReminderTests.swift` - opening on saved tasks, reminders for every list, opening a reminder, the background refresh, a second list without room, and the saved tasks while the Keychain is locked.
- `IOSWidgetTests.swift` - the widget's snapshot, links to a task, list or view, the Lock Screen counts, a task ticked offline, the widget's testing mode.
- `IOSTwoListsTests.swift` - two lists on iPad: list, search, sort, tick and open task of each side.
- `IOSPicksTests.swift` - selecting several tasks, the arrow keys, and which keys work when.
- `IOSLinksTests.swift` - addresses in titles and plain notes, and when a tap on one opens it.
- `IOSLayoutTests.swift` - when the bottom bar shrinks, the layout for each window, dragging the divider, waiting for sheets, and what is typed in the open task while the layout changes.
- `IOSKeychainTests.swift` - a sign-in in the Simulator's real Keychain survives relaunches.

The target also compiles the Mac tests of the shared code, listed one by one in `project.yml` under `TaskMenuiOSTests`. Left out: tests of AppKit views and windows.
