<!-- claude-projects-attribution: {"github_login":"nijaba"} -->
Closes #56.

Makes the text of the task lists and the task editor bigger or smaller, in six steps from 80% to 150%. 100% stays the default, so nothing changes until you pick another size.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/87b802c2261fdbe3da219ace5ef335fa9aac892f/docs/issue-mockups/popover-text-size/pr/lists-dark.png">
  <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/87b802c2261fdbe3da219ace5ef335fa9aac892f/docs/issue-mockups/popover-text-size/pr/lists-light.png" width="900" alt="The task list at 80%, 100%, 130% and 150%">
</picture>

## What changes

- **"…" menu > Text Size**: Bigger, Smaller, Default Size and the current percentage. A command is dimmed when it would do nothing.
- **Shortcuts** while the popover is open: ⌘+ (also ⌘=), ⌘− and ⌘0, through a new View menu next to File and Edit. They do nothing on the sign-in screen.
- Titles, notes, dates, completion circles and row heights grow, and so does the editor's text. The header, filter, add-task field, the editor's date and list controls, Settings and the widget keep their size.
- One size for both lists and the editor, saved across launches.
- A change keeps the selected row, the caret and anything half typed.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/87b802c2261fdbe3da219ace5ef335fa9aac892f/docs/issue-mockups/popover-text-size/pr/menu-130-dark.png">
  <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/87b802c2261fdbe3da219ace5ef335fa9aac892f/docs/issue-mockups/popover-text-size/pr/menu-130-light.png" width="640" alt="The Text Size submenu">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/87b802c2261fdbe3da219ace5ef335fa9aac892f/docs/issue-mockups/popover-text-size/pr/editor-dark.png">
  <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/87b802c2261fdbe3da219ace5ef335fa9aac892f/docs/issue-mockups/popover-text-size/pr/editor-light.png" width="800" alt="The editor at 100% and 150%, and rows with dates at 150%">
</picture>

## Worth knowing

- The popover keeps its size, so larger text cuts titles sooner. At 150%, a task with long notes leaves room for about one subtask row, and the rest scroll.
- The columns of checklists and lists in formatted notes now grow with the font. At 100% they are as before.
- The editor's date and list rows can now shrink back to their normal height, so a three-line title still fits at 150% with the banners showing.
- It doesn't depend on #53.
- New launch option for the testing window: `--text-size <percent>`.

## Testing

- Debug, App Store and direct download builds succeed.
- Full suite in a virtual machine: 1,413 tests, 8 skipped, 4 failures. All four are `StoreKitTipSellerTests` failing with "offline", which that machine always does.
- New `TaskTextSizeTests` cover the steps, saving, rows, editor, menu and shortcuts, and that typed text, caret and selection are kept.
- By hand in the testing window: all four shortcuts, with a row selected and while typing in the add-task field, title, notes and both subtask fields.
- Not checked: the shortcuts in the real menu bar popover, VoiceOver, and keyboards other than US.

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01WBAus17HqRzNjxUB8PvQf6
