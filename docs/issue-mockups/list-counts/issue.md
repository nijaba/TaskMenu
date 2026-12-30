The list picker shows only names. To see whether another list has anything left in it, you have to open it.

## Proposal

**Show how many open tasks each list has, beside its name in the picker.**

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/5bd5af440018e55e27f6c4c11d014819d73be335/docs/issue-mockups/list-counts/picker-dark.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/5bd5af440018e55e27f6c4c11d014819d73be335/docs/issue-mockups/list-counts/picker-light.png" width="716" alt="The list picker now, with names only, and as proposed, with the number of open tasks beside each list and nothing beside an empty one"></picture>

It is the same count, in the same style, as the one planned beside the fixed views (#58), so the whole picker would read the same way.

## Details to handle

- Subtasks count too, as in the menu bar count. Completed tasks don't.
- An empty list shows no number, and neither does a list whose tasks aren't known yet.
- TaskMenu only loads the lists on screen, unless the menu bar count is on. So opening the picker would load the others in the background, and the numbers appear while it is open. Lists loaded in the last five minutes are not asked for again, which keeps the number of requests to Google low.
- Offline, the numbers come from the saved tasks and include your unsent changes.
- No new setting.

A small PR with tests follows.
