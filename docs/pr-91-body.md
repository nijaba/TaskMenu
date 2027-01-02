<!-- Title: Add Markdown editing to task notes -->
<!-- claude-projects-attribution: {"github_login":"nijaba"} -->

Follows #43, which showed Markdown in notes. This adds the editing half, now the way you asked: like the details screen on iPhone (#95), without the View / Edit switch.

Notes are still saved to Google as plain text, exactly as typed.

## What changes

- **Click the notes to edit them.** They turn into plain text with the cursor where you clicked, and show formatted again when you move on. Dragging selects text to copy. Checkboxes and links do their own job without starting to edit.
- **Without the mouse.** Tab goes into the notes and starts editing. Return or Space in formatted notes does too, and so does pressing them with VoiceOver, which also lists an "Edit Notes" action.
- **Checkboxes tick.** Clicking one changes `[ ]` to `[x]` and saves right away, like completing a task. Other edits still wait for Done.
- **Format buttons only while typing.** One row of ten under the notes: bold, italic, strikethrough, heading, bullet, numbered and checklist, quote, link and code. It fits in 320 pt, so there is no menu.
- **Shortcuts and lists.** ⌘B, ⌘I, ⌘K and ⇧⌘X work while the cursor is in the notes. Return continues a list, and Return on an empty item ends it.
- **Escape** first ends the typing and keeps the text. The next one closes the editor, as today.
- **The header** is back to the list name by the arrow and "Edit Task" in the middle.

With "Format notes as Markdown" off, the editor is the same as today.

## Notes for review

- The notes change height when they go back to formatted. That waits until the mouse button is up, so a click on a subtask or a date just below lands where it was aimed.
- Buttons such as a subtask's circle don't take the cursor themselves, so an event monitor, there only while typing, ends the typing for clicks below the header.
- Unticking a box right after ticking it was lost in two ways. The list still had the notes from before the tick, so the untick looked like no change: `updateTask` now compares with the notes being sent. And AppKit takes the fast second click for a double-click, which selected the box.
- The shortcuts ignore Caps Lock.
- A ticked box goes through `updateTask(_:openedAs:)`, so notes changed on another device go to the queue, which asks.
- `MarkdownEditing` from #95 is used as it is, with your two fixes.

## Tests

- Full Mac suite in a virtual machine: 1,958 passed, 0 failed, 8 skipped (they need a real Google account, a real Keychain or similar).
- Debug, App Store, direct download and iPhone/iPad builds pass.
- New tests cover starting and ending the typing, clicks that must not start it, Tab, Return, Escape, where the cursor lands, the format buttons at 320 pt, Caps Lock, and quick unticking.
- Tried with a real mouse and keyboard in the testing window at 320 × 480: all of the above except Space and VoiceOver, plus single clicks on a subtask, its circle, a date and the title while typing.
- Not checked: a real Google account, VoiceOver itself, and the popover under the menu bar icon.

## Screenshots

| Formatted | Typing |
|---|---|
| <picture><source media="(prefers-color-scheme: dark)" srcset="IMAGE_BASE/formatted-dark.png"><img src="IMAGE_BASE/formatted-light.png" width="300" alt="Formatted notes with checkboxes"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="IMAGE_BASE/typing-320-dark.png"><img src="IMAGE_BASE/typing-320-light.png" width="300" alt="Typing in the notes, with the format buttons under them"></picture> |

A wider popover:

<picture><source media="(prefers-color-scheme: dark)" srcset="IMAGE_BASE/typing-wide-dark.png"><img src="IMAGE_BASE/typing-wide-light.png" width="480" alt="Typing in the notes in a wide popover"></picture>

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01WBAus1mPZ1r1unrYzFDXAi
