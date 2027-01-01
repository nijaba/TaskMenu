<!-- claude-projects-attribution: {"github_login":"nijaba"} -->
Part of #57 and #58. The four views from #82, Today, Scheduled, All and Completed, on the first screen of the iPhone and iPad app, and a search across all lists. On top of #93.

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/taskmenu/9d10a3c669188893b3d96b3a3408c1651d2b665a/docs/pr-screenshots/ios-four-views/iphone-home-dark.png"><img src="https://raw.githubusercontent.com/nijaba/taskmenu/9d10a3c669188893b3d96b3a3408c1651d2b665a/docs/pr-screenshots/ios-four-views/iphone-home-light.png" width="220" alt="The four tiles above the lists"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/taskmenu/9d10a3c669188893b3d96b3a3408c1651d2b665a/docs/pr-screenshots/ios-four-views/iphone-today-dark.png"><img src="https://raw.githubusercontent.com/nijaba/taskmenu/9d10a3c669188893b3d96b3a3408c1651d2b665a/docs/pr-screenshots/ios-four-views/iphone-today-light.png" width="220" alt="Today, with Overdue and Today"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/taskmenu/9d10a3c669188893b3d96b3a3408c1651d2b665a/docs/pr-screenshots/ios-four-views/iphone-scheduled-dark.png"><img src="https://raw.githubusercontent.com/nijaba/taskmenu/9d10a3c669188893b3d96b3a3408c1651d2b665a/docs/pr-screenshots/ios-four-views/iphone-scheduled-light.png" width="220" alt="Scheduled, by day"></picture>

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/taskmenu/9d10a3c669188893b3d96b3a3408c1651d2b665a/docs/pr-screenshots/ios-four-views/iphone-all-dark.png"><img src="https://raw.githubusercontent.com/nijaba/taskmenu/9d10a3c669188893b3d96b3a3408c1651d2b665a/docs/pr-screenshots/ios-four-views/iphone-all-light.png" width="220" alt="All, by list"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/taskmenu/9d10a3c669188893b3d96b3a3408c1651d2b665a/docs/pr-screenshots/ios-four-views/iphone-completed-dark.png"><img src="https://raw.githubusercontent.com/nijaba/taskmenu/9d10a3c669188893b3d96b3a3408c1651d2b665a/docs/pr-screenshots/ios-four-views/iphone-completed-light.png" width="220" alt="Completed, latest first"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/taskmenu/9d10a3c669188893b3d96b3a3408c1651d2b665a/docs/pr-screenshots/ios-four-views/iphone-search-dark.png"><img src="https://raw.githubusercontent.com/nijaba/taskmenu/9d10a3c669188893b3d96b3a3408c1651d2b665a/docs/pr-screenshots/ios-four-views/iphone-search-light.png" width="220" alt="Search in every list"></picture>

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/taskmenu/9d10a3c669188893b3d96b3a3408c1651d2b665a/docs/pr-screenshots/ios-four-views/ipad-all-dark.png"><img src="https://raw.githubusercontent.com/nijaba/taskmenu/9d10a3c669188893b3d96b3a3408c1651d2b665a/docs/pr-screenshots/ios-four-views/ipad-all-light.png" width="680" alt="All on an iPad on its side"></picture>

## What you see

- **Four tiles** above the lists: Today, Scheduled, All and Completed, with the number of open tasks. Completed has no number.
- **Headings** in a view: Overdue and Today in Today, a heading per day in Scheduled, a heading per list in All. Completed starts with the latest and shows all of them: the list draws only what is on screen, so it needs no "Show Older".
- **The task's list** is named under its title, except in All, where the heading says it. The account is added only when two lists have the same name.
- **Search on the first screen** looks in the titles and notes of every list of every account, open tasks first. A result can be ticked there, or tapped to open its list at that task.

## How it behaves

- **Same rules as on the Mac.** What each view contains, the order and the counts come from `FixedView`, unchanged.
- **Adding a task** in Today or Scheduled gives it today's date. Completed takes no new tasks.
- **Where it goes:** the default account's default list, as on the Mac. On iPhone and iPad you can pick another one in Settings > New Tasks, or while typing.
- **Dragging:** in All, a task can be moved among the tasks of its own list. The other views go by date, so there is none.
- **The day changes:** the views, their counts and the dates in the rows follow at midnight and when the app comes back.
- **The next launch** opens the view you left.

## How it works

- `TaskSections` cuts the rows where the heading changes. A list is one section without a heading.
- `AppState` gets five small additions, and the Mac app looks and works as before:
  - the picked list for new tasks
  - showing a list or view without a refresh
  - ticking a task that is not on screen
  - moving a task within its own list in All
  - coming back to the app in a view skips its lists fetched in the last 5 minutes, as it does for the lists off screen

## Tests

- All 127 tests of the iOS app pass on an iPhone 18 Pro and an 11-inch iPad simulator with iOS 27.2. Nothing builds with warnings.
- Mac app: 1,775 tests, 8 skipped, 1 failed: `testAListNamesTheNewDayAtMidnight` from #90. It asks for a time zone that does not exist when it runs before 06:00 GMT, and passes later in the day. After your two commits that followed #92, only the 203 tests of `AppStateFixedViewsTests`, `AppStateBehaviorTests` and `AppStateTaskCacheTests` ran again; all pass.
- Tried in the simulator with two test accounts: search and its results, adding in Today and All, dragging in All, undoing a tick, the default list, and iPad upright and on its side, in light and dark.
- Not tried: a real device or a real Google account.

To see it without signing in: scheme `TaskMenuiOS`, with `--testing-window --accounts 2 --view today` (or `scheduled`, `all`, `completed`).

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01WBAurywArXL9stAsy7fge5
