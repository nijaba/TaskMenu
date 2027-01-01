<!-- claude-projects-attribution: {"github_login":"nijaba"} -->

Part of #57. The iPad layout for the iOS app: a sidebar with the lists, one or two lists of tasks beside it, selecting several tasks, and keyboard commands. It builds on #95 (task details): until that is merged its two commits show here too, and only the last commit is new. Select Tasks uses the actions on several tasks from #88. Nothing changes in how the Mac app looks or works.

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/taskmenu/92596a7213d16efbfe18165a8abf070177b002c9/ipad-a-two-lists-dark.png"><img src="https://raw.githubusercontent.com/nijaba/taskmenu/92596a7213d16efbfe18165a8abf070177b002c9/ipad-a-two-lists-light.png" width="600" alt="iPad on its side: the sidebar and two lists"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/taskmenu/92596a7213d16efbfe18165a8abf070177b002c9/ipad-b-details-dark.png"><img src="https://raw.githubusercontent.com/nijaba/taskmenu/92596a7213d16efbfe18165a8abf070177b002c9/ipad-b-details-light.png" width="400" alt="One list, with the details of a task beside its row"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/taskmenu/92596a7213d16efbfe18165a8abf070177b002c9/ipad-c-select-dark.png"><img src="https://raw.githubusercontent.com/nijaba/taskmenu/92596a7213d16efbfe18165a8abf070177b002c9/ipad-c-select-light.png" width="400" alt="Three tasks selected, with Mark Done, Move and Delete below"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/taskmenu/92596a7213d16efbfe18165a8abf070177b002c9/ipad-d-upright-two-dark.png"><img src="https://raw.githubusercontent.com/nijaba/taskmenu/92596a7213d16efbfe18165a8abf070177b002c9/ipad-d-upright-two-light.png" width="260" alt="Two lists on an upright iPad, the sidebar behind its button"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/taskmenu/92596a7213d16efbfe18165a8abf070177b002c9/iphone-e-side-dark.png"><img src="https://raw.githubusercontent.com/nijaba/taskmenu/92596a7213d16efbfe18165a8abf070177b002c9/iphone-e-side-light.png" width="500" alt="iPhone on its side, lists and tasks next to each other"></picture>

## What it does

- **Sidebar:** the lists stay beside the tasks. In an upright or narrow window the sidebar hides behind its button, so that the tasks keep their width.
- **Two lists:** Show Two Lists in the "…" menu puts a second list on the right, each with its own search, sorting and open task. The title of each picks its list. Drag the divider to resize them; a double tap makes them equal again. A window that gets too narrow shows only the first until there is room.
- **Details** of a task in the right list open to its left, so that they stay on screen.
- **Select Tasks**, on iPhone too: mark several tasks done, move them or delete them. Delete asks first.
- **iPhone on its side** shows the lists and the tasks next to each other.
- **What you're typing stays** when you turn the device or resize the window: the layout changes once the open sheet or question is closed.

## Keys

| Key | What it does |
|---|---|
| ↑ ↓ | Go through the tasks |
| Return | Open the details |
| Space | Mark done or not done |
| Delete | Delete, after a question |
| Esc | End the selection |
| ⌘A | Select all |
| ⌘F | Search |
| ⌘N, ⌘R, ⌘, | New task, refresh, Settings |
| ⌥⌘↑ ⌥⌘↓ | Move up or down, with ⇧ to the top or bottom |
| ⌘] ⌘[ | Make a subtask, move out of the parent |
| ⌃⌥← ⌃⌥→ | Go to the left or right list |

Holding ⌘ shows the ones in the menus. While you type, only ⌘N, ⌘R and ⌘, work.

## How it works

- The two lists are `AppState.primaryPane` and `secondaryPane`, as in the Mac's popover, with the same switch.
- `MainLayout` picks one of three layouts from the size classes. It and the divider's sizes (`PaneSplit`) are free of views, so they are tested directly.
- Two parts are UIKit, because SwiftUI has no way to do them on iOS 17: the arrow keys, Space, Return and Delete (`KeyCatcherView`), and noticing which list was touched last without taking the touch (`TouchWatcher`).

## To try it

Scheme `TaskMenuiOS` on an iPad with `--testing-window --accounts 2 --side-by-side --secondary-list seeded-due-dates` opens two lists, without signing in.

## Tests

- **iOS app:** all 160 tests pass on an iPhone simulator and on an iPad simulator (iOS 27.2). New ones cover the choice of layout, the divider's sizes, selecting, the keys and the two lists.
- **Mac app:** this pull request changes none of its code, so I didn't run its tests again. The full suite passes on #95.
- **By hand,** in simulators with made-up tasks: one and two lists, the divider, turning and resizing with a title half typed, selecting, typing several tasks in a row in each list, and an iPhone on its side.
- **Keys:** tried with simulated key presses, not on a real keyboard. ⌘R and Esc are not confirmed. Three didn't work that way: ⌘F didn't open the search, ⌘, opened the iPad's own Settings app, and ⌘N did nothing while a title was being typed. I don't have a keyboard for my iPad, so it would help if someone who has one tried the keys.
- Not tried on a real device or with a Google account.

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01WBAus1cwnx9e5w3pQQEEuy
