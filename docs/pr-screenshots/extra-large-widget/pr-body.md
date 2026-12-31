Part of #73: the first part, one list in two columns.

The widget now also comes in macOS's Extra Large size. It shows the chosen list in one column, and in two once the tasks don't fit. There is no new setting.

- A task and its subtasks stay in the same column when they fit there.
- "+N more" stands under the second column.
- It shows up to 24 tasks and subtasks, fewer when many have a date. The other sizes look the same as before.

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/a1289ef49bf76315c0a49317ea4bfc0d0c7d5652/docs/pr-screenshots/extra-large-widget/dark.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/a1289ef49bf76315c0a49317ea4bfc0d0c7d5652/docs/pr-screenshots/extra-large-widget/light.png" width="752" alt="The Extra Large widget on a Mac desktop, showing a sample list in two columns"></picture>

The real widget on a desktop, with sample tasks.

SwiftUI builds every layout it has to choose from. One per possible number of tasks would mean about 300 rows at this size, so the height is estimated first, and only the few layouts near it are measured. The row heights in `TaskWidgetColumns` have to follow the widget's fonts if those change.

The second list side by side is left out, as you suggested, until the widget part of #32 is in.

## Tests

- The widget's test classes pass (64 tests), including new ones for where the columns break and which layouts are measured.
- The Mac, App Store and iOS check builds succeed without warnings. The whole suite ran just before a last correction to the row height estimates: 1,554 tests, and the only 4 failures are in `StoreKitTipSellerTests`, which fail in my unsigned test builds.
- I also drew 1,173 lists of 14 to 30 tasks at the widget's real size, online and offline, and compared each with the best possible layout. None showed fewer tasks than could fit.

The widget part of #71 changes the same view file in other places, so whichever merges second may need a small rebase.

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01WBAus2SABTNzJQPijjVWhU
