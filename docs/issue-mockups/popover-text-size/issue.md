The popover's text has one fixed size: 13 pt titles and 11.5 pt notes. That is small on a big or high-resolution display, or if you need larger text, and TaskMenu has no way to change it.

## Proposal

**A text size for your tasks**, in fixed steps like a browser's zoom: 80, 90, 100, 115, 130 and 150%. 100% stays the default, so nothing changes until you pick another size.

<img src="https://raw.githubusercontent.com/nijaba/TaskMenu/b74dbe0b935792e978f644e7ec562259a7afe73c/docs/issue-mockups/popover-text-size/text-size-list-light.png#gh-light-mode-only" width="900" alt="The popover at 100%, 130% and 150% text size">
<img src="https://raw.githubusercontent.com/nijaba/TaskMenu/b74dbe0b935792e978f644e7ec562259a7afe73c/docs/issue-mockups/popover-text-size/text-size-list-dark.png#gh-dark-mode-only" width="900" alt="The popover at 100%, 130% and 150% text size">

**What grows:** task titles, notes, dates, the completion circles and the row heights, plus the task editor's text. The header, the filter field, the add-task field and Settings keep their size.

**Where to change it:** a "Text Size" submenu in the "…" menu, and the usual shortcuts while the popover is open: ⌘+ (also ⌘=), ⌘− and ⌘0. The popover stays open when you use a shortcut, so you see the result right away.

<img src="https://raw.githubusercontent.com/nijaba/TaskMenu/b74dbe0b935792e978f644e7ec562259a7afe73c/docs/issue-mockups/popover-text-size/text-size-menu-light.png#gh-light-mode-only" width="800" alt="The Text Size submenu, and the task editor at 130%">
<img src="https://raw.githubusercontent.com/nijaba/TaskMenu/b74dbe0b935792e978f644e7ec562259a7afe73c/docs/issue-mockups/popover-text-size/text-size-menu-dark.png#gh-dark-mode-only" width="800" alt="The Text Size submenu, and the task editor at 130%">

## Details to handle

- One size for both lists and the editor, kept after a relaunch.
- The popover itself keeps its size. Larger text therefore cuts titles sooner at 320 pt, which is why I'd stop at 150%. Hovering still shows the full title.
- It doesn't depend on the resizable popover (#53), but the two go well together: a wider popover makes room for larger text.
- The widget is not affected.

## Question

Is the "…" menu the right place, or would you rather have it in Settings > Tasks > Appearance? I'd pick the menu because the popover closes when Settings opens, so you couldn't see the size change. The shortcuts would work either way.

Happy to send a PR with tests if this sounds good.
