The popover can now be made as big as the screen (#53) and stay open while you work in another app (#90). But it still shows two lists at most, always side by side, and opening a task covers its list.

I'd like to propose optional **panes**: as many lists or views as fit, side by side or stacked, with the task editor open next to them. If you never turn them on, nothing changes.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/8d766d60d72312da3242f4a0b1471d3f3b2e7fda/docs/issue-mockups/popover-panes/editor-dark.png">
  <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/8d766d60d72312da3242f4a0b1471d3f3b2e7fda/docs/issue-mockups/popover-panes/editor-light.png" width="900" alt="The popover with two lists side by side and the task editor open beside them">
</picture>

What it helps with:

- Going through a list task by task, with the list still in view while you edit.
- Keeping Today in view while you plan from two other lists.
- Stacking two short lists instead of leaving half of each column empty.

## Proposal

**Turning it on:** the "…" menu gets one new item, "Show Panes". It starts with your list and the editor beside it. Choosing it again brings back the usual one or two lists. While panes are on, the two-lists button is hidden, since panes do its job.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/8d766d60d72312da3242f4a0b1471d3f3b2e7fda/docs/issue-mockups/popover-panes/menus-dark.png">
  <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/8d766d60d72312da3242f4a0b1471d3f3b2e7fda/docs/issue-mockups/popover-panes/menus-light.png" width="900" alt="The … menu with Show Panes, and with the pane commands once panes are on">
</picture>

**Arranging them:** each pane's "…" menu has these commands, and a pane can become a list or the editor:

| Command | Shortcut |
|---|---|
| Split Right | ⌘D |
| Split Down | ⇧⌘D |
| Move Pane left, right, up or down | |
| Show as Editor / Show as List | |
| Close Pane | ⌥⌘W |
| Go to the pane in that direction | ⌃⌥ and an arrow key |

You can also drag the line between two panes to resize them, or drag a pane by its header to an edge of another one:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/8d766d60d72312da3242f4a0b1471d3f3b2e7fda/docs/issue-mockups/popover-panes/drag-dark.png">
  <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/8d766d60d72312da3242f4a0b1471d3f3b2e7fda/docs/issue-mockups/popover-panes/drag-light.png" width="560" alt="A pane dragged by its header to the bottom half of another pane">
</picture>

**The editor:** there is one editor pane at most. It shows the task selected in the list you used last, which has a thin line on top. With several tasks selected (#88), it only says how many. If you close it, a task opens over its own list, as it does today.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/8d766d60d72312da3242f4a0b1471d3f3b2e7fda/docs/issue-mockups/popover-panes/layouts-dark.png">
  <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/8d766d60d72312da3242f4a0b1471d3f3b2e7fda/docs/issue-mockups/popover-panes/layouts-light.png" width="900" alt="Two lists stacked with the editor beside them, and Today beside two lists">
</picture>

**Making it smaller:** panes don't limit how small the popover gets: 320 × 480, as today. Those that no longer fit are hidden while you drag, the editor first, then the lists from the last one back. The list you used last always stays. They come back when there's room.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/8d766d60d72312da3242f4a0b1471d3f3b2e7fda/docs/issue-mockups/popover-panes/smaller-dark.png">
  <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/8d766d60d72312da3242f4a0b1471d3f3b2e7fda/docs/issue-mockups/popover-panes/smaller-light.png" width="800" alt="The same popover dragged narrower, with two lists and no editor, and at its smallest size, with one list">
</picture>

## Details to handle

- **Size:** a list pane is at least 240 × 160 points and the editor 280 × 220. Splitting a pane makes the popover grow if it needs to, and is greyed out only when the screen has no room.
- **Unsaved text:** picking another task, or closing or hiding the editor pane, saves the open task first.
- **Remembered:** the layout, the list in each pane and the popover's size.

I've used panes in my fork since December 20, first in a separate window and now in the popover. Most of the code is there, with tests, so this would mainly be bringing it over to `main`.

## Questions

1. Does this fit TaskMenu for you, as something that's off by default?
2. You recently shortened the "…" menu. Is it still the right place for the pane commands while panes are on, or would you put them somewhere else?

If it sounds good, I'd send it in small PRs with tests: the panes and their commands first, then dragging them by the header.
