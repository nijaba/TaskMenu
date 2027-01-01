Pin the popover that the keyboard shortcut opens

---
<!-- claude-projects-attribution: {"github_login":"nijaba"} -->
Follows #86 and #90.

The keyboard shortcut now pins the popover it opens, so your tasks stay on screen while you go back to work. The next press unpins and closes it.

## What changes

- **Opening with the shortcut** also turns on the pin in the header. Turn it off there, and the next click elsewhere closes the popover as before.
- **Closing with the shortcut** turns the pin off, even if you had set it yourself. A popover you opened with the icon closes with one press too.
- **The icon** works as before and never changes the pin. If you open with the shortcut and close with the icon, the popover is still pinned next time.
- **The keyboard** goes back to the app you used last when the popover closes. Until now a pinned popover gave it back to no app once you had been in another one, and with this change that would happen all the time.
- **From another desktop,** the shortcut brings the popover to the one you are on, pinned. Closing it there gives the keyboard back to the app you were using.
- **Settings** also opens beside the pinned popover when the menu bar has no room for the icon.

## Known limit

With a hidden menu bar, or over an app in full screen, a pinned popover shows on every desktop. The empty window it opens from in those cases is on all of them.

## Tests

- **Full suite:** 1,778 tests: 1,769 passed, 8 skipped, 1 failed. The failure is `testAListNamesTheNewDayAtMidnight`, which also fails without this change before 06:00 GMT. After that run I changed a few lines in `bringPopoverHere`, and ran the 49 closest tests again: all passed.
- **Builds:** Debug, App Store, direct download, and the iPhone and iPad app.
- **By hand**, in a virtual machine, with simulated key presses and clicks: everything under "What changes", the sign-in screen, quick double presses, and a hidden and a full menu bar. I repeated the opening, keyboard and desktop checks after that last change.

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01WBAus1ogTsrzzTgXtyykxR
