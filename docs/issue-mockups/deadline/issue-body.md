Google Tasks has two dates on a task, and TaskMenu shows only one of them. The [Tasks API reference](https://developers.google.com/workspace/tasks/reference/rest/v1/tasks) now lists both:

- `due`: the day you plan to do the task. TaskMenu shows this as "Due date".
- `deadline`: the day it has to be done by. TaskMenu doesn't read it, so a deadline set in Google's own app is invisible here.

## Proposal

**In the task list**, a small flag marks a deadline. A row never shows two dates, so titles keep their room in the 320 pt popover:

- Deadline further away: a grey flag beside the due date. Hovering shows the deadline.
- Deadline today or tomorrow: the flag and its day in orange, in place of the due date.
- Deadline passed: the same in red.
- Deadline but no due date: the flag and the deadline's date.

VoiceOver reads the deadline in full in every case.

<img src="https://raw.githubusercontent.com/nijaba/TaskMenu/claude/project-thread-y5ukld/docs/issue-mockups/deadline/rows-light.png#gh-light-mode-only" width="700">
<img src="https://raw.githubusercontent.com/nijaba/TaskMenu/claude/project-thread-y5ukld/docs/issue-mockups/deadline/rows-dark.png#gh-dark-mode-only" width="700">

**In the editor**, a Deadline row sits under Due date and works the same way: Set, type or pick a day, Clear. (The blue outline only marks what is new.)

<img src="https://raw.githubusercontent.com/nijaba/TaskMenu/claude/project-thread-y5ukld/docs/issue-mockups/deadline/editor-light.png#gh-light-mode-only" width="900">
<img src="https://raw.githubusercontent.com/nijaba/TaskMenu/claude/project-thread-y5ukld/docs/issue-mockups/deadline/editor-dark.png#gh-dark-mode-only" width="900">

## Unchanged in this first step

Sorting, reminders, the "Due today" count and the widget keep using the due date. Sorting by deadline or a deadline reminder could follow separately.

## Details to handle

- Google doesn't allow deadlines on repeating tasks, and the API doesn't say which tasks repeat. If Google refuses one, the editor keeps your edits and says why.
- The deadline is sent only when you change it, so other edits can't erase it.
- Clearing: the reference describes sending an empty `deadline` for `tasks.update` (PUT). TaskMenu saves with PATCH, so I'll check that this clears it there too.
- Both dates are day only, with no time.

## Question

With both rows visible, "Due date" and "Deadline" sound alike. I'd keep "Due date" to match the sort menu and settings, but the row could be called "Scheduled" instead. Which do you prefer?

Happy to send a PR with tests if this sounds good.
