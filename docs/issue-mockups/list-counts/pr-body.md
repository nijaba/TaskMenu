<!-- claude-projects-attribution: {"github_login":"nijaba"} -->
Closes #ISSUE.

The list picker shows how many open tasks each list has, beside its name.

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/5bd5af440018e55e27f6c4c11d014819d73be335/docs/pr-screenshots/list-counts/picker-dark.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/5bd5af440018e55e27f6c4c11d014819d73be335/docs/pr-screenshots/list-counts/picker-light.png" width="495" alt="The open list picker in the testing window, with 6, 13 and 9 open tasks beside three lists and no number beside the empty and the completed one"></picture>

## What changes

- Subtasks count, as in the menu bar count. Completed tasks don't.
- An empty list shows no number, and neither does a list whose tasks aren't known yet.
- The numbers are worked out as the picker opens, from the tasks TaskMenu already has. Offline changes are included.
- Opening the picker also loads the lists that are not on screen, one after the other, and fills in their numbers while it is open. Lists loaded in the last five minutes are left alone. A list that fails to load just has no new number.

## How it works

- The menu bar count already had a quiet way to load lists in the background. I moved it into `fetchQuietly`, which both counts now use. The menu bar count itself works as before.
- The number is a standard menu badge (`NSMenuItemBadge`).

## Overlaps

- **#62 (several accounts):** merges without conflicts.
- **Fixed views (#58):** that code adds the same badges beside the views and splits the same loading function. Whichever goes second needs a small merge, and I'll do it.

## Tests

- **Full suite:** 1,452 tests: 1,440 passed, 8 skipped, 4 failed. The four are the `StoreKitTipSellerTests` for the tips, which fail when the build isn't signed, as here. The skipped ones need a real Google account or a signed app, or only record test data.
- **Builds:** the Debug and App Store versions build without warnings.
- **In the testing window:** the numbers of the lists not on screen appear while the picker is open. Choosing a list and Rename List… still work after that.

New tests cover the counts themselves, which lists are loaded and when, a list that fails to load, a list where only a task you moved there is known, and the badges in the picker.

To see it without signing in, launch with `--testing-window` and open the picker.

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01WBAurxQnEQjtKYPnEtMbQK
