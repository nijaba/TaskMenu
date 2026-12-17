<!-- claude-projects-attribution: {"github_login":"nijaba"} -->

Fixes #33.

The task editor's title was a one-line `NSTextField`, so a long title scrolled sideways and only part of it was ever visible. It now wraps.

## What changes

- New `TaskTitleField` (a wrapping `NSTextField`): one line for a short title, growing a line at a time as the text wraps (while typing too), up to 3 lines. Past that it scrolls inside itself and keeps the caret in view; when not editing, the last visible line ends in an ellipsis.
- Its height is measured on a copy of its cell at its current width, so it follows the field's real bezel and font.
- Titles stay one paragraph, as in Google Tasks: a pasted line break becomes a space, Return in the title saves and closes the editor (like Done), and ⌥Return / ⌃Return do nothing.
- In the popover the rows below the title move down; the notes keep their height.

## Tests

`TaskTitleFieldTests` (11): one line when short or empty, wrapping onto more lines, narrower wraps sooner, the 3-line cap and a raised cap, line breaks flattened, and Return saving and closing while other line-break commands are ignored. Written first and failing against a stub. `TaskDetailViewTests` still pass. App Store configuration builds.

