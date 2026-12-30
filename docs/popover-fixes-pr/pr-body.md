<!-- claude-projects-attribution: {"github_login":"nijaba"} -->
Five small fixes for bugs I ran into while using the resizable popover. All five are on `main` today. Each is its own commit, so any one can be left out. The third is the separate fix for shortened dates you asked for in #65.

1. **Typed text is kept when you switch between one and two lists.** It was lost from the "Add a task" fields, and so were unsaved edits in an open task. Both lists now stay as they were, the second one also while it is hidden.
2. **Dates and links are readable on a selected row.** They stayed red, orange or blue on the blue.
3. **Dates stay whole after dragging the popover wide and back to narrow.** They could shorten to "Yeste…" or "D…". Now the title is cut off instead.
4. **A second click on the icon right after closing opens the popover again.** That click was lost while the popover was still fading out.
5. **Reopening the popover with a task open puts the keyboard back where you were typing**, with the caret in place. Typing used to go into the hidden "Add a task" field. If no field had the keyboard, the editor itself gets it, so Escape goes back.

| | Before | After |
| --- | --- | --- |
| Selected row | <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/df38558d0367d35230579d2c779bab6d1c2d2e24/selected-before.png" width="300" alt="Selected row with a dark link and a red date on blue"> | <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/df38558d0367d35230579d2c779bab6d1c2d2e24/selected-after.png" width="300" alt="The same row with a white link and date"> |
| Dragged wide, then narrow | <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/df38558d0367d35230579d2c779bab6d1c2d2e24/narrowed-before.png" width="300" alt="First row's date shortened to Yeste…"> | <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/df38558d0367d35230579d2c779bab6d1c2d2e24/narrowed-after.png" width="300" alt="First row's date in full, its title cut off"> |

## Worth knowing

- The icon click is the largest change. `NSPopover` counts as shown until its closing animation ends, so the app now has to tell a new click from the one that closed the popover. A click that follows a closing with the pointer in the menu bar within 0.3 seconds counts as the same click.
- If you were typing in the second list when you press the layout button, the first list's unfinished text is kept but comes back selected, so the next key replaces it.
- This touches the same row code as #65. Whichever is merged second needs a small rebase, which I'll do.

## Testing

- Debug, App Store and direct download builds succeed.
- Full suite in a virtual machine: 1,454 tests, 8 skipped, 4 failures. All four are `StoreKitTipSellerTests` failing with "offline", which that machine always does.
- New tests cover all five. Those for 1, 2, 3 and 5 fail without their fix. The one for 4 covers the decision, not a real click.
- By hand in the real menu bar popover with sample tasks, before and after: each of the five, plus a single click, a press held for a second, the right-click menu, and Escape followed by a click.
- Not checked: dark mode, several displays, VoiceOver, older macOS versions, and a real Google account.

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01WBAus1cbDQncrN3oSETHWS
