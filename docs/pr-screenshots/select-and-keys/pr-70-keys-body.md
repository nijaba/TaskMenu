Closes #70.

With a task selected in the list, Space marks it done and Delete deletes it after asking.

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/18dd8b645a81ab7f33baa6c6b3d1dcf6ae04b538/docs/pr-screenshots/select-and-keys/320-dark-e1-one-before-space.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/18dd8b645a81ab7f33baa6c6b3d1dcf6ae04b538/docs/pr-screenshots/select-and-keys/320-light-e1-one-before-space.png" width="320" alt="A task selected in the list"></picture> <picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/18dd8b645a81ab7f33baa6c6b3d1dcf6ae04b538/docs/pr-screenshots/select-and-keys/320-dark-e2-one-after-space.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/18dd8b645a81ab7f33baa6c6b3d1dcf6ae04b538/docs/pr-screenshots/select-and-keys/320-light-e2-one-after-space.png" width="320" alt="After Space: the task has left the list and the next one is selected"></picture>

## What changes

- **Space** marks the selected task done, or not done if it already was, and selects the next one. Holding it down counts once, so it can't run through the whole list.
- **Delete** (⌫ or ⌦) asks with the same words as the trash button in the editor. The next task is selected afterwards.
- When the last task of the list goes, the one above it is selected. When no task is left, the keyboard goes to the add field.
- The keys work only while the list has the keyboard, and only without ⌘, ⌥, ⌃ or ⇧. If you select another task meanwhile, your selection stays.

## Overlap

- **#71 (show the tick for a moment):** a second Space within the half second should undo the first. Whichever PR goes second needs that small change, and I'll do it.
- The PR for #69 (selecting several tasks) builds on this one.

## Tests

- 76 tests in the three classes this touches: all pass. The full suite ran with the PR for #69 on top: 1,585 tests, 0 failed, 8 skipped.
- New tests cover which keys count, what is selected afterwards, a held Space, and that nothing is deleted without the question.
- The Debug and App Store versions and the iOS check build without warnings.
- I also tried the keys by hand on macOS 27.2.

Not tried: VoiceOver.

To try it without signing in, launch with `--testing-window`, click in the list and use the arrow keys.

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01WBAurzUdhbcJkjLka4Tp3P
