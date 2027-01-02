Part of #73: the second list. It builds on #101.

Edit Widget has a new setting, Second List (Extra Large). It is None at first, and nothing changes: one list in two columns. Pick another list or view there, and the two stand side by side.

- It offers the same views and lists as Show, from every account.
- Each side has its own title, up to 12 tasks and its own "+N more". A click on empty space opens the list on that side.
- Sort Order and Reverse Order apply to both lists. A view keeps its own order.

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/f843174e66f90aaeed57775cfe691256253480ed/docs/pr-screenshots/second-list-widget/two-lists-dark.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/f843174e66f90aaeed57775cfe691256253480ed/docs/pr-screenshots/second-list-widget/two-lists-light.png" width="760" alt="The Extra Large widget on a Mac desktop, with the lists Work and Home side by side"></picture>

<img src="https://raw.githubusercontent.com/nijaba/TaskMenu/f843174e66f90aaeed57775cfe691256253480ed/docs/pr-screenshots/second-list-widget/edit-widget-light.png" width="760" alt="Edit Widget, with Second List (Extra Large) under Show">

The setting is also there for the Large size, where it does nothing, which is why its name says Extra Large. I kept it that way because on iPadOS 26.4 the rule that picks the settings takes an Extra Large widget for a Large one. The small and medium sizes leave it out.

The iPhone and iPad widget is unchanged, as it has no Extra Large size here.

## Tests

- I tried it with a real widget on a Mac desktop, with sample tasks: picking None, a list and a view, all four sizes, clicks on both sides, and ticking a task in each list. That was just before "Keep asking to sign in on a widget whose account was refused" landed. Both sides load through the code that commit changed. I read through that, but didn't try a refused account with two lists.
- GitHub's checks pass for this commit in my fork, with Xcode 26.6: 1,949 Mac tests (8 skipped) and 203 iPhone tests, 0 failures.
- With Xcode 27.3, the Mac, App Store and iPhone builds succeed without warnings.

A widget that is already on the desktop keeps its list after the update. In Edit Widget, its new setting shows its own name instead of None until something is picked, because macOS doesn't fill in the default for placed widgets.

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01WBAus2SABTNzJQPijjVWhU
