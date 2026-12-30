In the list, the arrow keys already select a task and Return opens it. Completing or deleting that task still needs the mouse. I'd like to propose two more keys.

## Proposal

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/ba620564b39e525a309f45fff5df9fd6a18f40b4/docs/issue-mockups/select-and-keys/keys-dark.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/ba620564b39e525a309f45fff5df9fd6a18f40b4/docs/issue-mockups/select-and-keys/keys-light.png" width="1000" alt="A task selected with the arrow keys; Space marks it done and selects the next task; Delete asks before deleting it"></picture>

- **Space** marks the selected task done and selects the next one, so you can go down a list without the mouse. On a completed task, it marks it not done.
- **Delete** (⌫ or ⌦) asks on the popover's question card, with the same words as the trash button in the editor. Return and Escape cancel, as on the other cards. After deleting, the next task is selected.

## Details to handle

- The keys work only while the list has the keyboard. In the add field, the filter, the editor or the inline subtask field, they type and erase as usual.
- With ⌘, ⌥ or ⌃ held they do nothing new.
- With nothing selected, they do nothing.
- Space on a parent completes its open subtasks too, as clicking its circle does.
- When the last task goes, the one above it is selected.
- VoiceOver keeps its own keys.

## Not included

- An undo for deleting. That is why the key asks first.

This is independent of selecting several tasks (ISSUE_1). If both are in, the keys act on all the selected tasks. If this sounds good, I'm happy to send a small PR with tests, after #66.
