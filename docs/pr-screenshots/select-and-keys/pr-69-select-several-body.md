Closes #69. It builds on #KEYS_PR, so please look at that one first. Until it is merged, its commit shows here too.

Select several tasks with ⌘-click, ⇧-click, ⇧ and the arrow keys, or ⌘A, then act on all of them at once.

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/18dd8b645a81ab7f33baa6c6b3d1dcf6ae04b538/docs/pr-screenshots/select-and-keys/320-dark-a-three-selected.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/18dd8b645a81ab7f33baa6c6b3d1dcf6ae04b538/docs/pr-screenshots/select-and-keys/320-light-a-three-selected.png" width="320" alt="Three tasks selected, with a bar at the bottom: 3 selected, and buttons for done, move and delete"></picture> <picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/18dd8b645a81ab7f33baa6c6b3d1dcf6ae04b538/docs/pr-screenshots/select-and-keys/320-dark-d-delete-question.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/18dd8b645a81ab7f33baa6c6b3d1dcf6ae04b538/docs/pr-screenshots/select-and-keys/320-light-d-delete-question.png" width="320" alt="The question before deleting three tasks"></picture>

## What changes

- **A bar** takes the add field's place from two selected tasks: mark done (or not done, when all of them are), move to another list of the same account, delete, and ✕ to clear the selection. Text typed in the add field comes back with it.
- **Right-click** on a selected task offers the same.
- **Space and Delete** act on all the selected tasks. Delete asks once, with the number of tasks and subtasks.
- **Escape** clears a selection of several. Otherwise it closes the popover, as now.
- A plain click still opens a task. With several selected, it only selects that one.
- Return, dragging and the ⌥⌘ arrows do nothing while several are selected.
- The selection stays through a refresh, and when the popover closes and opens again. Filtering or switching lists clears it.
- **Right-click > Delete on a single task now asks first**, as you suggested:

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/c113fa6a7b3dd7cbcb247003ed791981060783e9/docs/pr-screenshots/select-and-keys/320-dark-g-right-click-delete.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/c113fa6a7b3dd7cbcb247003ed791981060783e9/docs/pr-screenshots/select-and-keys/320-light-g-right-click-delete.png" width="320" alt="Right-click > Delete on a task that isn't selected: the question names that task"></picture>

## How it works

- A change to several tasks shows at once and goes through the edit queue, online too. Google gets the tasks one after the other, and switching lists or quitting midway loses nothing. A change Google refuses ends up in Review.
- On a slow connection, "Syncing 1 of 3 changes…" can therefore show for a moment.
- In `AppState`, the part of `moveTask(_:toList:)` that moves a task on screen is now its own function, used for one task and for several. Moving one task works as before.

## Overlap

- **#71 (show the tick for a moment):** changes the same rows. Whichever goes second needs a small merge, and I'll do it.

## Tests

- Full suite: 1,585 tests, 0 failed, 8 skipped.
- New tests cover the bar, the keys, clicks, the right-click menu, what keeps or clears the selection, and the changes sent to Google: their order, subtasks, switching lists midway, offline, and never to another account.
- The Debug, App Store and direct download versions and the iOS check build without warnings.
- I also tried all of it by hand on macOS 27.2. The menu bar popover itself I tried on an earlier version of this branch, before #62 and #75; the rest on this one.

Not tried: a real Google account and VoiceOver.

To try it without signing in, launch with `--testing-window`.

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01WBAurzUdhbcJkjLka4Tp3P
