"Global keyboard shortcut (Cmd+Shift+T)" is on the TODO list in the changelog. 1.0.1 removed a first version because it interfered with the menu bar window opening. The popover is now a plain AppKit one, so I'd like to propose a new version that opens it directly.

## Proposal

**One shortcut that opens the popover from any app, and closes it when you press it again.** The cursor is already in the add field when the popover opens, so you can press the shortcut, type a task and press Return without touching the mouse.

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/11dde01fee9a2ee32548e85eb527a06ac21e4e21/docs/issue-mockups/global-shortcut/use-dark.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/11dde01fee9a2ee32548e85eb527a06ac21e4e21/docs/issue-mockups/global-shortcut/use-light.png" width="900" alt="Another app in front; the shortcut opens TaskMenu under its menu bar icon with the cursor in the add field, and closes it again"></picture>

**Where to set it:** one new row in Settings > General. Click the button and press the keys you want.

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/11dde01fee9a2ee32548e85eb527a06ac21e4e21/docs/issue-mockups/global-shortcut/settings-dark.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/11dde01fee9a2ee32548e85eb527a06ac21e4e21/docs/issue-mockups/global-shortcut/settings-light.png" width="900" alt="Settings, General tab, with the new Keyboard shortcut row, and the row with no shortcut, while recording, when set, and when the shortcut is refused"></picture>

**No shortcut is set at first.** ⌘⇧T reopens a closed tab in Safari and Chrome, and a global shortcut would take it away from them. Whatever we pick could clash with something, so I'd let people choose their own.

## Details to handle

- It never clicks the menu bar icon in code. It calls the same open and close functions as a click on the icon does.
- It uses Apple's `RegisterEventHotKey`, so there is no new package, no permission prompt and no change to the sandbox. Both the direct download and the App Store build get it.
- When the popover closes, the keyboard goes back to the app you were in.
- A shortcut needs ⌘ or ⌃. With ⌥ or ⇧ alone it would take normal typing, and macOS 15.0 and 15.1 block those for sandboxed apps.
- Shortcuts that macOS uses are refused, and so is one that macOS reports as taken by another app. The previous shortcut stays. An app's own menu shortcuts can't be detected.
- If the menu bar is hidden (full screen) or the icon doesn't fit beside the notch, the popover has no visible icon to open under. I'd test both cases, and several displays, and show the results in the PR.

## Not included

- A separate quick-add window, or more than one global shortcut.
- The standalone window from #16. This is only about the popover.

## Questions

1. Is it right to start with no shortcut, or would you rather have one set from the start? If so, I'd suggest ⌥⇧⌘T instead of ⌘⇧T.
2. Is Settings > General the right place?

My fork already has the recording button, the checks and the registration, but there the shortcut opens a window, so opening the popover is the new part. If this sounds good, I'm happy to send a PR with tests. It touches the same code as #66, so I'd start after that one. No hurry, you already have several PRs from me to look at.
