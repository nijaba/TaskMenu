Part of #32 and #57. The widget can show Today, Scheduled and All, and the lists of every account, on the Mac, iPhone and iPad, in every size. It builds on #94 (the iPhone and iPad widget).

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/taskmenu/0e64a0adec163dfadc1ccd072f5de1f5d6b4897a/docs/pr-screenshots/widget-views/home-small-medium-dark.png"><img src="https://raw.githubusercontent.com/nijaba/taskmenu/0e64a0adec163dfadc1ccd072f5de1f5d6b4897a/docs/pr-screenshots/widget-views/home-small-medium-light.png" width="260" alt="Views in the small and medium widgets"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/taskmenu/0e64a0adec163dfadc1ccd072f5de1f5d6b4897a/docs/pr-screenshots/widget-views/home-large-small-dark.png"><img src="https://raw.githubusercontent.com/nijaba/taskmenu/0e64a0adec163dfadc1ccd072f5de1f5d6b4897a/docs/pr-screenshots/widget-views/home-large-small-light.png" width="260" alt="A view in the large widget"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/taskmenu/0e64a0adec163dfadc1ccd072f5de1f5d6b4897a/docs/pr-screenshots/widget-views/lock-screen-dark.png"><img src="https://raw.githubusercontent.com/nijaba/taskmenu/0e64a0adec163dfadc1ccd072f5de1f5d6b4897a/docs/pr-screenshots/widget-views/lock-screen-light.png" width="260" alt="Views on the Lock Screen"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/taskmenu/0e64a0adec163dfadc1ccd072f5de1f5d6b4897a/docs/pr-screenshots/widget-views/edit-widget-menu-dark.png"><img src="https://raw.githubusercontent.com/nijaba/taskmenu/0e64a0adec163dfadc1ccd072f5de1f5d6b4897a/docs/pr-screenshots/widget-views/edit-widget-menu-light.png" width="260" alt="The Show menu, with the views and the lists of each account"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/taskmenu/0e64a0adec163dfadc1ccd072f5de1f5d6b4897a/docs/pr-screenshots/widget-views/edit-widget-view-dark.png"><img src="https://raw.githubusercontent.com/nijaba/taskmenu/0e64a0adec163dfadc1ccd072f5de1f5d6b4897a/docs/pr-screenshots/widget-views/edit-widget-view-light.png" width="260" alt="Edit Widget for a view, without sort settings"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/taskmenu/0e64a0adec163dfadc1ccd072f5de1f5d6b4897a/docs/pr-screenshots/widget-views/home-text-size-dark.png"><img src="https://raw.githubusercontent.com/nijaba/taskmenu/0e64a0adec163dfadc1ccd072f5de1f5d6b4897a/docs/pr-screenshots/widget-views/home-text-size-light.png" width="260" alt="A larger text size in the large widget"></picture>

## What it does

- **Show,** a new menu in Edit Widget, has Today, Scheduled and All, then the lists of each account under its email. It replaces the List setting.
- **Views** have the tasks of every account, with the same rules and order as in the app. Each circle completes the task in its own list and account. A click anywhere else opens the view.
- **On iPhone and iPad** each task in a view also has its list's name. With two lists of the same name, the account is there too.
- **Existing widgets** keep the list you picked. Show in Edit Widget is then blank until you choose something there. A new widget on the Mac starts on the list selected in TaskMenu, as now. On iPhone and iPad it starts on Today.
- **Sort Order** and Reverse Order are left out for a view, which has an order of its own. On iPhone and iPad, Text Size stays.
- **Completed** isn't in the menu, because the widget only has open tasks.

## What changes with several accounts

- The widget no longer follows the default account. In Settings, the line about it now says where new tasks in the views go.
- When Google refuses one account's sign-in, only that account's tasks leave the widget. The others stay.

## Requests to Google

A view needs every list, and the app reloads the widget each time it saves one. So a view doesn't fetch a list again within five minutes, as in the app, and shows what was saved. A widget with one list fetches it each time, as before.

## How it works

- The shared file now says which account each list belongs to: Google's account ID, never the email. Emails are read from the shared Keychain when Edit Widget opens. Older files still work.
- The widget also reloads at midnight, when Today changes.
- Until the iPhone app has the four views, a tap on a view there only opens the app.

## Tests

- iPhone simulator (iOS 26.2, Xcode 26.6): all 119 tests pass.
- Mac, full suite: 1,805 of 1,813 tests pass and none fail. The other 8 are skipped, because they need a signed app, the real Keychain or a Google account, or only record test data.
- The Mac, App Store and iPhone builds have no warnings.

Tried by hand in the iPhone simulator with the sample tasks of two accounts: views and lists in the Home Screen and Lock Screen sizes, the Show menu, every text size, ticking with and without a connection, and a widget added before this change, which kept its list.

On a Mac desktop, in a virtual machine with signed copies, updating from #94: a widget kept the list I had picked, and one where nothing was picked kept the default list. Picking Today and picking a list both work, and the sort settings show only for a list. After the update, Show is blank in the settings of a widget with a picked list until something is chosen, though the widget still shows that list.

Not tried: an iPad, a real iPhone, and a real Google account.

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01WBAus1PpkpssXQVUorHx1N
