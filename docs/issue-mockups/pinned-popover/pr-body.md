<!-- claude-projects-attribution: {"github_login":"nijaba"} -->
Closes #72.

A pin in the popover's header keeps it open while you work in other apps, as you suggested in #72. It replaces the panel you could detach.

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/b497fe4c57bfa412744fa6d6f789eb7e258eb481/pinned-popover-dark.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/b497fe4c57bfa412744fa6d6f789eb7e258eb481/pinned-popover-light.png" width="800" alt="The pinned popover open under its menu bar icon while TextEdit is in front"></picture>

## What changes

- **The pin** sits beside "…". It is off at first, and TaskMenu remembers it.
- **While it is on,** the popover stays open when you click in another app, press Escape, right-click the icon, or open Settings or Support. Turn it off, and the next click elsewhere closes the popover as before.
- **The icon** still closes and opens the popover, pinned or not.
- **Settings and Support** open beside a pinned popover, because it stays above other windows and would cover them.
- **The sign-in screen** has no header, so it ignores the pin.

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/b497fe4c57bfa412744fa6d6f789eb7e258eb481/pinned-popover-settings-dark.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/b497fe4c57bfa412744fa6d6f789eb7e258eb481/pinned-popover-settings-light.png" width="600" alt="Settings beside the pinned popover"></picture>

One change applies without the pin too: when the popover is open on another desktop, one click on the icon brings it to this one. Before, the first click only closed it where you couldn't see it. Widget links do the same.

## Known limits

- A pinned popover stays on the desktop where you opened it, until you click the icon on another one.
- It stays under its icon, above other windows. It can't be moved.

**Not checked:** several displays, a hidden menu bar, a notch, and a real Google account.

## Overlaps

- #86 changes the same functions in `StatusBarController`. Whichever goes second needs a small merge.
- #82 adds to the same places in `AppState` and the list header.

I'll fix the conflicts here if those go first.

## Tests

- **Full suite:** 1,551 tests, 0 failed, 8 skipped. The skipped ones need a real Google account or keychain, or only record test data.
- **Builds:** Debug, App Store, direct download and the iOS check build without warnings.
- **By hand**, in a virtual machine: everything under "What changes" except widget links, with one list and with two, and after a relaunch.
- New tests cover what closes a pinned popover, where Settings opens, the sign-in screen, the remembered pin and the header button.

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01WBAus1Z6seXScex15QtWfo
