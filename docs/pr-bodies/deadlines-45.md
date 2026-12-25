<!-- claude-projects-attribution: {"github_login":"nijaba"} -->

Closes #45.

Tasks can have a deadline as well as the date you plan them for. TaskMenu now shows it and lets you set, change and clear it.

## What changes

- **Task rows** show at most one date. A later deadline is a grey flag beside the scheduled date, with both dates in the tooltip. A deadline today or tomorrow (orange) or passed (red) takes the scheduled date's place. Without a scheduled date, the flag shows the deadline's date. VoiceOver reads both dates in full.
- **Editor**: a Deadline row under Scheduled, with the same Set, typed date, calendar and Clear. Set starts from the scheduled date, or from today if that is past or missing.
- **"Due date" is now "Scheduled"**, as suggested in #45, wherever the app shows it: the editor, sort menu, menu bar count ("Scheduled today"), reminders, Settings and widget. Saved settings and code names (`dueDate`, like Google's `due`) stay as they were.
- **Refused deadlines**: Google doesn't allow them on repeating tasks, and the API doesn't say which tasks repeat. If Google refuses one, the editor stays open with your edits and the error strip says why. Any "bad request" answer to a save that sets a deadline is read this way.

Sorting, reminders, the menu bar count and the widget still follow the scheduled date.

## How it works

- `TaskItem.deadline` is optional, so tasks saved for offline use by earlier versions still load.
- The deadline is sent only when the user changed it (`updateTask(…, changesDeadline:)`), so other edits can't erase one set elsewhere. Clearing sends `null`: Google also accepts an empty object, but then keeps the deadline.
- The editor's Scheduled, Deadline and List rows are 28 pt tall instead of 34, so Delete Task stays in view with a three-line title.
- The two date rows share one new class, `TaskDetailDateField`, instead of a second copy of the due-date code.

## Screenshots

| | Light | Dark |
|---|---|---|
| Task rows | <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/deadlines45-screenshots/docs/pr-screenshots/deadlines/list-light.jpg" width="320"> | <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/deadlines45-screenshots/docs/pr-screenshots/deadlines/list-dark.jpg" width="320"> |
| Deadline row | <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/deadlines45-screenshots/docs/pr-screenshots/deadlines/editor-light.jpg" width="320"> | <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/deadlines45-screenshots/docs/pr-screenshots/deadlines/editor-dark.jpg" width="320"> |
| Calendar | <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/deadlines45-screenshots/docs/pr-screenshots/deadlines/calendar-light.jpg" width="320"> | <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/deadlines45-screenshots/docs/pr-screenshots/deadlines/calendar-dark.jpg" width="320"> |
| Refused deadline | <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/deadlines45-screenshots/docs/pr-screenshots/deadlines/refused-light.jpg" width="320"> | <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/deadlines45-screenshots/docs/pr-screenshots/deadlines/refused-dark.jpg" width="320"> |

## Testing

- New `TaskDeadlineTests`: decoding and incomplete deadlines, the day staying the same across time zones, every row case, and the editor (untouched, set, cleared, refused, refused while moving to another list). `GoogleTasksAPIBehaviorTests` checks the request body.
- Full suite: 985 tests, 979 passed, 6 skipped (need live Google credentials or a signed build), 0 failed. Debug and App Store builds pass.
- Against the real Google Tasks API, on a test list: set, change, a title-only edit (the deadline stays) and clear, each confirmed by a separate read. That was done in my fork's build, which sends the same request.
- Checked in the testing window in light and dark, including a three-line title with five subtasks and the error strip showing. The "Due Dates" list has new sample rows, one of which refuses a deadline.

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01WBAuryq7UcZf5aukcSms5L
