TaskMenu's app icon and the current Google Tasks icon are hard to tell apart. Both are a white tile with a blue circle and a white check:

<img src="https://raw.githubusercontent.com/nijaba/TaskMenu/claude/project-thread-48qcyp/docs/issue-mockups/app-icon/today-light.png#gh-light-mode-only" width="700">
<img src="https://raw.githubusercontent.com/nijaba/TaskMenu/claude/project-thread-48qcyp/docs/issue-mockups/app-icon/today-dark.png#gh-dark-mode-only" width="700">

I think a more distinct icon would help:

- People who use both apps could tell them apart in Spotlight, Finder and notifications.
- It lowers a review risk: [App Review Guideline 4.1(c)](https://developer.apple.com/help/app-review/guideline-reference/4-1-prevent-copycat-rejection) says an app can't use another developer's icon without approval. I don't know of any complaint about the current icon.

## Proposals

Each one changes both the shape and the color, and comes with a matching menu bar icon, since that is also a circle with a check today. The small versions are 64, 32 and 16 px.

<img src="https://raw.githubusercontent.com/nijaba/TaskMenu/claude/project-thread-48qcyp/docs/issue-mockups/app-icon/proposals-light.png#gh-light-mode-only" width="900">
<img src="https://raw.githubusercontent.com/nijaba/TaskMenu/claude/project-thread-48qcyp/docs/issue-mockups/app-icon/proposals-dark.png#gh-dark-mode-only" width="900">

- **A. Popover:** the task window opening from the menu bar. It shows what sets TaskMenu apart, and the check stays clear at small sizes. It can look a bit like a calendar page.
- **B. Menu lines:** the three-line menu symbol, ending in a check. It is simple, but the idea is common among to-do apps.
- **C. Hanging T:** a T for TaskMenu, with the menu bar on top and a check as the stem. It is the boldest at 16 px, but some people may miss the T.
- **D. Open menu:** an open menu with a checked task. It is the most literal, but it blurs at 16 px.

These are drafts, and the colors can be swapped between them. The SVG sources are [here](https://github.com/nijaba/TaskMenu/tree/claude/project-thread-48qcyp/docs/issue-mockups/app-icon).

## Question

Would you like to change the icon, and if so, which direction do you prefer? You may also have your own idea for it. Once you pick one, I'm happy to refine it and send a PR with the app icon, the menu bar icon and the README image.
