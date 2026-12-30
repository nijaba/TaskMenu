**Title:** Let the popover be detached so it can stay open

---

Follow-up to #16 and #53. The popover closes as soon as you click in another app. That's right for a quick look, but not for working through a list while you type somewhere else, or for keeping today's tasks in a corner of the screen.

In #16 I suggested a separate window, and you were hesitant about it. This builds on the resizable popover instead: **still one panel, which you can pull off its icon and put back.** If you never detach it, nothing changes.

## Proposal

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/8b031175658db6b1e44ae94099973f27bd2c9bff/docs/issue-mockups/detach-panel/detach-dark.png">
  <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/8b031175658db6b1e44ae94099973f27bd2c9bff/docs/issue-mockups/detach-panel/detach-light.png" width="960" alt="The popover under its icon, being dragged off by its header, and detached and made small beside a document">
</picture>

- **Detach:** drag the popover by the empty part of its header, or choose "Detach" in the "…" menu.
- **Put it back:** use its close button or "Attach to Menu Bar". The next click on the icon opens the popover as usual.
- **Never two:** clicking the icon while the panel is detached brings that panel forward.

### Small enough to stay in view

The detached panel can go down to 160 × 120 points. Under 480 points wide or 200 tall, it shows a compact list: the list's name, the number of open tasks, and one line per task with a dot for its date. The filter, sorting and add field come back when you make it bigger.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/8b031175658db6b1e44ae94099973f27bd2c9bff/docs/issue-mockups/detach-panel/sizes-dark.png">
  <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/8b031175658db6b1e44ae94099973f27bd2c9bff/docs/issue-mockups/detach-panel/sizes-light.png" width="900" alt="The detached panel small, with one line per task, and 520 points wide, with the same view as the popover">
</picture>

### Above other windows, or like any other window

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/8b031175658db6b1e44ae94099973f27bd2c9bff/docs/issue-mockups/detach-panel/menus-dark.png">
  <img src="https://raw.githubusercontent.com/nijaba/TaskMenu/8b031175658db6b1e44ae94099973f27bd2c9bff/docs/issue-mockups/detach-panel/menus-light.png" width="800" alt="The … menu with Detach, and with Keep on Top and Attach to Menu Bar once detached">
</picture>

- **"Keep on Top" is on at first.** The panel floats above other windows, and TaskMenu stays out of the Dock. It steps behind another app's maximized window while that app is in front.
- **With "Keep on Top" off,** it goes behind other windows like any other, so TaskMenu shows in the Dock and ⌘Tab for as long as the panel is detached and open.
- **Either way,** it follows you from one Space to another, but never covers a full-screen app.

### The keyboard shortcut

The shortcut proposed in #67 would show and hide the panel wherever it is: under its icon, or detached in the place you left it.

## Details to handle

- An open task, a half-typed new task, the filter and the scroll position all survive detaching and attaching.
- The detached panel remembers its own size and position. The popover keeps the size you gave it.
- Moved to another screen, it keeps its size and stays fully visible.
- Widget links open in the panel while it's detached.
- After a relaunch it starts attached.

I tried detaching in a small test app on macOS 27.2: the popover comes off its icon and follows the pointer in a single press, and typed text and scroll position survive. macOS has its own way to detach a popover, but the result can't be resized, so I'd move the view into a panel instead. The compact list, "Keep on Top" and the behavior across Spaces and screens already work in my fork's window, so they'd mostly be a matter of bringing the code over.

## Question

Does this fit TaskMenu for you? If you'd rather keep it strictly a popover, that's fine: I'll drop the window idea here and keep improving the popover.

If it sounds good, I'd send it in small PRs with tests: detaching first, then the compact list.
