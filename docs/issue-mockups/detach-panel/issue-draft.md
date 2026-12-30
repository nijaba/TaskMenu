**Title:** Let the popover be detached so it can stay open

---

Follow-up to #16 and #53. The popover closes as soon as you click in another app. That's right for a quick look, but not for working through a list while you type somewhere else.

In #16 I suggested a separate window, and you were hesitant about it. This is a smaller idea that builds on the resizable popover instead: **still one panel, which you can pull off its icon and put back.**

## Proposal

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/25c112773b74ec4832ee087632ac63f065f2d49a/docs/issue-mockups/detach-panel/detach-dark.png">
  <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/25c112773b74ec4832ee087632ac63f065f2d49a/docs/issue-mockups/detach-panel/detach-light.png" width="960" alt="The popover under its icon, being dragged off by its header, and detached over another app">
</picture>

- **Detach:** drag the popover by the empty part of its header, or choose "Detach" in the "…" menu.
- **While detached:** it stays open when you click elsewhere and floats above other windows. You can move it and resize it from any edge. "Keep on Top" in the "…" menu turns the floating off.
- **Put it back:** use its close button or "Attach to Menu Bar". The next click on the icon opens the popover as usual.
- **Never two:** clicking the icon while the panel is detached brings that panel forward.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/25c112773b74ec4832ee087632ac63f065f2d49a/docs/issue-mockups/detach-panel/menus-dark.png">
  <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/25c112773b74ec4832ee087632ac63f065f2d49a/docs/issue-mockups/detach-panel/menus-light.png" width="800" alt="The … menu with Detach, and with Keep on Top and Attach to Menu Bar once detached">
</picture>

If you never detach it, nothing changes. There is no new screen to maintain: it's the same view with the same lists, editor and settings, moved between the popover and a panel.

I tried the idea in a small test app on macOS 27.2. The popover comes off its icon and follows the pointer in a single press, and typed text and scroll position survive. macOS has its own way to detach a popover, but the result can't be resized, so I'd move the view into a panel instead.

## Details to handle

- An open task, a half-typed new task, the filter and the scroll position all survive detaching and attaching.
- The detached panel remembers its own size and position. The popover keeps the size you gave it.
- If the screen it was on is gone, it comes back fully visible on another one.
- Widget links and the icon go to the panel while it's detached.
- TaskMenu stays a menu bar app, with no Dock icon.
- After a relaunch it starts attached.

## Question

Does this fit TaskMenu for you? If you'd rather keep it strictly a popover, that's fine: I'll drop the separate window idea here and keep improving the popover.

If it sounds good, I can send a PR with tests.
