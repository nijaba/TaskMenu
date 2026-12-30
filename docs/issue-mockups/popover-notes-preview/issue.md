Follow-up to #23 and #53. A task's row shows one line of its notes. Now that the popover is resizable, a wider list has room for more, but the rest of the note stays cut off after that one line.

## Proposal

**The wider the list, the more lines of notes a row may show**, up to three:

| List width | Notes under a title |
|---|---|
| Under 400 pt (includes the usual 320 pt) | one line, as today |
| 400 to 559 pt | up to two lines |
| 560 pt and wider | up to three lines |

A row only takes the lines its note needs. Short notes keep one line, and tasks without notes keep their height.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/2332f190e33ee5b13634b4ff95cb27b11b48952c/docs/issue-mockups/popover-notes-preview/notes-one-list-dark.png">
  <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/2332f190e33ee5b13634b4ff95cb27b11b48952c/docs/issue-mockups/popover-notes-preview/notes-one-list-light.png" width="900" alt="The popover at three widths, with one, two and three lines of notes">
</picture>

With two lists side by side, each list goes by its own width:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/2332f190e33ee5b13634b4ff95cb27b11b48952c/docs/issue-mockups/popover-notes-preview/notes-two-lists-dark.png">
  <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/2332f190e33ee5b13634b4ff95cb27b11b48952c/docs/issue-mockups/popover-notes-preview/notes-two-lists-light.png" width="800" alt="Two lists in a 900 pt wide popover, with up to two lines of notes">
</picture>

## Details to handle

- Subtasks and completed tasks follow the same rule, and Markdown formatting still applies.
- Line breaks in a note still collapse into spaces, so a short first line doesn't waste the room.
- Row heights are measured again while you drag the popover's edge.
- The preview keeps at most 300 characters today. Three lines in a very wide popover can show more than that, so the limit goes up.
- No new setting: "Show notes in the task list" still turns previews on and off. Its description changes from "One line of a task's notes under its title." to "A task's notes under its title, with more lines in a wide popover."

Happy to send a PR with tests if this sounds good.
