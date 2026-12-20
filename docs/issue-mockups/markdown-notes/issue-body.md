People (and tools such as AI assistants) often write task notes in Markdown: `**bold**`, `# headings`, `- [ ] checklists`, `[text](url)`. TaskMenu shows these as raw characters today, both in the editor and in the grey notes preview under each task.

## Proposal

Display only: **notes are still saved to Google exactly as typed**, so Google's own apps, search, and the offline cache are unaffected.

- **View / Edit in the editor.** Tasks with notes open in a clean View that hides the markers. Edit shows the raw text in the same box. The switch takes the place of the "Edit Task" title in the header, so it costs no height. New tasks and empty notes open in Edit.
- **Checkboxes and links work in View.** Clicking a `[ ]` box flips it to `[x]` in the text and saves like any other edit. Links open with the same rules as today's clickable links (#19, #20).
- **Formatting buttons in Edit.** Between the switch and Done: Bold (⌘B), Italic (⌘I) and Checklist, with the rest (Heading, lists, Link ⌘K, Code, Strikethrough, Quote) in an "Aa" menu. Return continues a list or checklist; Return on an empty item ends it.
- **Cleaner list preview.** The one-line notes preview drops the markers, keeps bold/italic, and shows checklist progress (☑ 1/3 done).
- **Supported:** bold, italic, strikethrough, inline code and code blocks, headings, bullet and numbered lists, checklists, links, quotes, horizontal rules. Not supported (shown as typed): tables, images, HTML.
- **Setting:** "Format notes as Markdown" in Settings, on by default, next to "Show notes in the task list".
- **No new dependency:** a small line-by-line styler in Swift, with unit tests for each syntax, broken and nested cases, UTF-16 ranges (emoji, accents), the preview stripper, and checkbox toggling.

## Mockups

**Editor**

<img src="https://raw.githubusercontent.com/nijaba/TaskMenu/claude/project-thread-f25t5v/docs/issue-mockups/markdown-notes/editor-light.png#gh-light-mode-only" width="900">
<img src="https://raw.githubusercontent.com/nijaba/TaskMenu/claude/project-thread-f25t5v/docs/issue-mockups/markdown-notes/editor-dark.png#gh-dark-mode-only" width="900">

Left: View, the default when a task has notes. Middle: Edit in the 320 pt popover, with the "Aa" menu open. Right: Edit with more room, all buttons shown.

**Notes preview in the list**

<img src="https://raw.githubusercontent.com/nijaba/TaskMenu/claude/project-thread-f25t5v/docs/issue-mockups/markdown-notes/rows-light.png#gh-light-mode-only" width="620">
<img src="https://raw.githubusercontent.com/nijaba/TaskMenu/claude/project-thread-f25t5v/docs/issue-mockups/markdown-notes/rows-dark.png#gh-dark-mode-only" width="620">

Happy to send a PR with tests if this sounds good.
