Cleaning up a list means one action per task today: tick, tick, tick, or right-click > Move to, again and again. I'd like to propose selecting several tasks in the popover and acting on them once.

## Proposal

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/ba620564b39e525a309f45fff5df9fd6a18f40b4/docs/issue-mockups/select-and-keys/several-dark.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/ba620564b39e525a309f45fff5df9fd6a18f40b4/docs/issue-mockups/select-and-keys/several-light.png" width="1000" alt="Three tasks selected with a bar at the bottom showing 3 selected and buttons for done, move and delete; the same actions in a right-click menu; one question before deleting 3 tasks"></picture>

- **Selecting:** ⌘-click adds or removes a task, ⇧-click selects a range, and ⌘A selects all the tasks shown. A plain click still opens the task, except while several are selected: then it only selects that one.
- **A small bar** takes the place of the add field from two selected tasks: mark done, move to another list, delete, and ✕ to clear the selection. The list doesn't change height, and text already typed in the add field comes back with it.
- **Right-clicking** a selected task offers the same actions.
- **Mark done** becomes "mark not done" when all the selected tasks are already completed.
- **Delete asks once**, on the popover's question card, with the number of tasks and of subtasks that go with them.

With one task selected or none, nothing changes.

## Details to handle

- The change shows at once, then goes to Google through the edit queue, one task after the other. Switching lists or quitting midway loses nothing, and it works offline.
- Completing a parent completes its open subtasks, and reminders follow, as for one task.
- A subtask can't leave its parent, so Move to skips subtasks selected without their parent. If only such subtasks are selected, it is dimmed.
- If Google refuses a change, or a task was changed elsewhere, it ends up in Review like any queued edit.
- Moved tasks keep their order in the other list.
- The selection stays through a refresh, and when the popover closes and opens again. Switching lists or filtering clears it. With two lists side by side, each has its own.
- With several selected, Escape clears the selection. Otherwise it works as today.
- Return, dragging and the ⌥⌘ arrow shortcuts need exactly one task, so they do nothing while several are selected.

## Not included

- Changing the date of several tasks at once.
- Dragging several tasks.

## Question

Right-click > Delete on a single task deletes it at once today, while the trash button in the editor asks first. I'd leave that as it is here. Would you like it to ask too?

My fork already does this in its separate window, so the new part is fitting it to the popover. If this sounds good, I'm happy to send a PR with tests. It touches the same rows as #65 and #66, so I'm preparing it on top of those and the PR would come after them. No hurry, you already have several PRs from me to look at.
