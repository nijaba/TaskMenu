<!-- claude-projects-attribution: {"github_login":"nijaba"} -->
Closes #63.

A wider list shows more of a task's notes under its title: up to two lines from 400 pt, up to three from 560 pt. Below 400 pt, which includes the usual popover, it stays one line.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/abaa9ab9635cbb50e5f6aab0ce89f2d60177dc03/docs/issue-mockups/popover-notes-preview/pr/widths-dark.png">
  <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/abaa9ab9635cbb50e5f6aab0ce89f2d60177dc03/docs/issue-mockups/popover-notes-preview/pr/widths-light.png" width="900" alt="The same list 320, 440 and 580 pt wide, with one, two and three lines of notes">
</picture>

## What changes

- A row takes only the lines its notes need. Short notes keep one line, and notes that don't fit end with "…".
- With two lists side by side, the width of each list counts, not the popover's.
- Rows adjust while you drag the popover's edge. In a scrolled list, the row at the top stays where it is.
- Subtasks, completed tasks, Markdown formatting and the text size work as before.
- No new setting. The description of "Show notes in the task list" now says "A task's notes under its title, with more lines in a wide popover."

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/abaa9ab9635cbb50e5f6aab0ce89f2d60177dc03/docs/issue-mockups/popover-notes-preview/pr/two-lists-900-dark.png">
  <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/abaa9ab9635cbb50e5f6aab0ce89f2d60177dc03/docs/issue-mockups/popover-notes-preview/pr/two-lists-900-light.png" width="800" alt="Two lists in a 900 pt wide popover, with up to two lines of notes">
</picture>

## Worth knowing

- Only rows whose line count changes are rebuilt during a drag, so a half-typed inline subtask keeps its text and caret.
- Formatted notes are kept between drag steps and filter keystrokes, and measured again when the note, the text size or the Markdown setting changes.
- Wide lists read up to 2,000 characters of a note instead of 300, enough for three lines in a very wide popover.
- With 300 tasks that all have long notes, a drag step takes about 20 ms, the same as on `main`. The first time a list gets wider than 400 pt there is one pause of 70 to 100 ms while all notes are measured.
- Not part of this change: on `main` too, dragging the popover wider and back to narrow can shorten dates to "D…". I can send a separate fix.

## Testing

- Debug, App Store and direct download builds succeed.
- Full suite in a virtual machine: 1,453 tests, 8 skipped, 4 failures. All four are `StoreKitTipSellerTests` failing with "offline", which that machine always does.
- New tests in `TaskNotesPreviewTests` cover the widths, rows following a resize, measured lines matching the label at 100% and 150% text, an open subtask field, and the scroll position.
- By hand in the testing window: slow and quick drags across 400 and 560 pt, and fixed widths with 80% and 150% text, Markdown off, two lists, both scroll bar styles and dark mode.
- Not checked: the real menu bar popover and VoiceOver.

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01WBAus17HqRzNjxUB8PvQf6
