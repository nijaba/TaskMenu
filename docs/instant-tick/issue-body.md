Clicking a circle completes the task right away, but you hardly see it: the row leaves the list on the same click. If you hit the wrong circle, you have to open Completed, find the task and reopen it. For a task with subtasks, you also have to reopen each subtask, because reopening the parent doesn't.

In the desktop widget it is the other way round. The circle stays empty until Google has answered, so a click looks as if it did nothing.

## Proposal

**In the task lists, the circle ticks at once and the row keeps its place for half a second before it moves.** A second click in that time undoes it, including the subtasks the first click completed.

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/8a48e3061b64be46e83e09d5944cce1455a4f267/docs/pr-screenshots/instant-tick/tick-dark.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/8a48e3061b64be46e83e09d5944cce1455a4f267/docs/pr-screenshots/instant-tick/tick-light.png" width="900" alt="A click ticks a task and its two subtasks at once; half a second later they move to Completed, or a second click opens all three again"></picture>

**In the widget, the circle ticks on the click.** If completing fails, it opens again. There is no undo there: the task leaves the widget once Google has it, as today.

## Details

- Nothing is sent later than today. The half second is only about when the row moves, so closing the popover or quitting loses nothing.
- Ticking several tasks in a row restarts the half second, so rows don't move under the pointer.
- A search, another sort or another list shows at once.
- If Google refuses the change, the circle opens again.
- A second click after the half second is too late: it lands on whichever task has moved up, as it would today.
- Reopening a completed task works the same way.

## Not included

- An Undo button or ⌘Z.
- The subtask circles inside the task editor, where the rows don't leave.

I'd send this as two small PRs, one for the lists and one for the widget, since they share no code. Both are ready on my fork.
