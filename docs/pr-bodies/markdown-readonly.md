Closes #42.

As suggested on #42, this first PR only changes how TaskMenu shows notes. Editing stays plain text, and notes are still saved to Google exactly as typed. Formatting buttons, shortcuts and ticking checkboxes can come later, perhaps with the standalone window.

## What changes

- **Editor View / Edit switch.** The "Edit Task" title is replaced by a small View / Edit switch. Back keeps the list or parent name as today. Tasks with notes open in View, which shows them formatted with the Markdown symbols hidden. New tasks and empty notes open in Edit, which is the plain-text editor as today. In View, the notes box grows to fit, from 62 to 200 pt.
- **Links in View.** `[text](url)`, `<url>` and bare addresses open with the same rules as #20 and #36: http(s), `www.`, mailto, and the allowed app links, which still ask before opening. An app link with no app to open it shows as plain text.
- **Checklists** show as ☐ / ☑ with done items struck through. They are display-only in this PR.
- **List preview.** Markdown symbols are dropped, bold and italic are kept, blocks are joined with " · ", and checklists are summed up as "✓ 1/3 done" where they start. Plain multi-line notes preview exactly as before.
- **Setting.** "Format notes as Markdown" in Settings, on by default. When it's off, the editor and previews behave exactly as today.
- **Supported syntax:** headings, bold, italic, strikethrough, inline and fenced code, bullet, numbered and checklist items, quotes, rules and links. Tables, images and HTML are shown as typed.

## Implementation

- `MarkdownNotes.swift` (new): a line and inline parser with UTF-16 ranges, and `MarkdownNotesRenderer`, which builds the View text and the one-line preview. No new package dependency.
- `TaskDetailAppKitViewController`: the View / Edit switch and View rendering. Links go through the existing `TaskLinkOpener`.
- `TaskListContentAppKitView`: the preview uses the renderer when the setting is on.
- `AppState.markdownNotesEnabled`, persisted, on by default, with a switch in Settings.
- The testing window's seeded task "Prepare launch review" has Markdown notes.

## Tests

- New `MarkdownNotesTests` (24 tests): line kinds, fences, checkbox ranges, literal code spans, link scheme limits, UTF-16 ranges around emoji; rendering (display-only checkboxes of equal size, bare links, app links only with an app, code background after a light/dark switch); the preview (progress placement, plain notes unchanged); the editor's modes, the switch staying put within 320 pt, the notes height; the setting's default.
- `TaskLinkTests`: the typing test switches to Edit first, since notes with text open in View.
- Full suite: 928 tests, 922 passed, 6 skipped (need live Google credentials or a signed build), 0 failed. Debug and App Store builds pass.

## Screenshots

| | Light | Dark |
|---|---|---|
| List preview | <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/md-readonly-screenshots/docs/pr-screenshots/markdown-readonly/1-list-preview-light.png" width="320"> | <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/md-readonly-screenshots/docs/pr-screenshots/markdown-readonly/1-list-preview-dark.png" width="320"> |
| Editor, View | <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/md-readonly-screenshots/docs/pr-screenshots/markdown-readonly/2-editor-view-light.png" width="320"> | <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/md-readonly-screenshots/docs/pr-screenshots/markdown-readonly/2-editor-view-dark.png" width="320"> |
| Editor, Edit | <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/md-readonly-screenshots/docs/pr-screenshots/markdown-readonly/3-editor-edit-light.png" width="320"> | <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/md-readonly-screenshots/docs/pr-screenshots/markdown-readonly/3-editor-edit-dark.png" width="320"> |


🤖 Generated with [Claude Code](https://claude.com/claude-code)

