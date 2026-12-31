<!-- claude-projects-attribution: {"github_login":"nijaba"} -->
Closes #67.

A keyboard shortcut you choose opens the popover from any app, with the cursor in the add field. Pressing it again closes the popover, and the keyboard goes back to the app you were in.

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/83d4833d52adecb0f15da0fa4aa0d3ed94bf7b51/popover-over-app-dark.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/83d4833d52adecb0f15da0fa4aa0d3ed94bf7b51/popover-over-app-light.png" width="800" alt="The popover opened by the shortcut over TextEdit, under its menu bar icon"></picture>

## What changes

- **Settings > General** has a new Keyboard shortcut row. There is no shortcut until you record one.
- A shortcut needs ⌘ or ⌃. One that macOS uses, or that it reports as taken by another app, is refused with a message, and the previous one stays.
- Nothing clicks the icon in code. The shortcut uses the same open and close functions as a click does.
- It uses Apple's `RegisterEventHotKey`: no new package, permission or sandbox change. The direct download and App Store builds both have it.
- The shortcut was the only entry under TODO in the changelog, so I removed that section.

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/83d4833d52adecb0f15da0fa4aa0d3ed94bf7b51/settings-none-dark.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/83d4833d52adecb0f15da0fa4aa0d3ed94bf7b51/settings-none-light.png" width="400" alt="Settings, General, with the Keyboard shortcut row and no shortcut yet"></picture> <picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/83d4833d52adecb0f15da0fa4aa0d3ed94bf7b51/settings-refused-dark.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/83d4833d52adecb0f15da0fa4aa0d3ed94bf7b51/settings-refused-light.png" width="400" alt="The same row keeping its shortcut after refusing one that macOS uses"></picture>

## The cases you wanted to see

Checked in a virtual machine with macOS 27.2.

| Case | Result |
| --- | --- |
| Menu bar always hidden, or an app in full screen | Opens where the icon would be. Full screen isn't left. |
| No room for the icon in the menu bar | Opens at the right end of the menu bar. |
| Two displays | Opens on the display you are working in, also with a hidden or full menu bar. |

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/83d4833d52adecb0f15da0fa4aa0d3ed94bf7b51/popover-over-full-screen-dark.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/83d4833d52adecb0f15da0fa4aa0d3ed94bf7b51/popover-over-full-screen-light.png" width="400" alt="The popover over TextEdit in full screen, with the menu bar hidden"></picture> <picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/83d4833d52adecb0f15da0fa4aa0d3ed94bf7b51/crowded-bar-dark.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/83d4833d52adecb0f15da0fa4aa0d3ed94bf7b51/crowded-bar-light.png" width="400" alt="The popover at the right end of a menu bar that has no room for its icon"></picture>

macOS closed the popover at once in a hidden menu bar, and put it in the bottom left corner when the icon wasn't drawn. So while the icon can't be seen, the popover opens from an empty window in its place (`PopoverPlacement`). This applies to every way of opening the popover, widget links included.

**Not checked:** a Mac with a real notch (I filled the menu bar instead), "Displays have separate Spaces" turned off, and opening from a widget link while the menu bar is hidden.

## Giving the keyboard back

- If you click in another app, or in Settings or Support, the window you clicked keeps the keyboard. This also works with Reduce Motion on.
- After giving the keyboard back, macOS also reports clicks inside the popover as clicks elsewhere, which closed it. Those are now ignored.

## Known limits

- With a hidden menu bar, moving the pointer to the top so that the bar slides down closes the popover. macOS does this.
- After a right-click in another app, the keyboard isn't given back, because that would close the menu you just opened. You have to click once before typing.
- With no room for the icon, going from two lists back to one leaves the popover a little too far left until you open it again.
- An app's own menu shortcuts can't be detected.

## Overlaps

#77, #79 and #82 touch a few of the same places, such as the startup code and the Xcode project. The conflicts are small, and I'll fix them here if those go first.

## Tests

- **Full suite:** 1,567 tests, 0 failed, 8 skipped. The skipped ones need a real Google account or keychain, or only record test data.
- **Builds:** Debug, App Store, direct download and the iOS check build without warnings.
- New tests cover recording, refusing, removing and restoring the shortcut, the Settings row, and where the popover opens.

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01WBAus1ogTsrzzTgXtyykxR
