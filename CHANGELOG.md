# Changelog

## TODO

- Multiple Google accounts

## Unreleased

### Added
- **Support TaskMenu window and a one-time thank-you card, on the Mac and Ubuntu.** Leave a Tip… in Settings › About opens a small window with Buy Me a Coffee. Once, after 50 completed tasks and two weeks, a card under the list mentions it; No Thanks or Leave a Tip puts it away for good. The counts stay on your computer, and demo mode never shows it.
- **Discord in Settings on iPhone and iPad**, beside Support and Privacy, as on the Mac.
- **Text size in the widgets.** Edit Widget has Text Size on Mac, iPhone and iPad: Small, Medium, Large or Extra Large, for every size on the desktop and the Home Screen, with two lists too. The widget shows as many tasks as fit. On iPhone and iPad it starts as Same as Device, which follows the text size in the system's settings; on the Mac as Medium, the size it always had.
- **Today, Scheduled, All and Completed on the Mac and Ubuntu too.** The list picker starts with the four views of the iPhone and iPad app, with their counts, in every pane. They show the tasks of every account: Today and Scheduled by day, All by list, Completed the latest first, 200 at a time with Show Older. A task added in Today or Scheduled is for today. Your own views and your lists come below them, and the Mac widget's Show menu offers Today, Scheduled and All. On the Mac the picker now opens below its button, so the views at its top are in sight.
- **The settings list explains itself.** The hidden “TaskMenu settings” list now has “About this list”, which explains its format, and “Defaults”, which shows every setting and view TaskMenu comes with. The list holds only what you changed; everything else follows TaskMenu's defaults, also when an update changes them. Your choices stay. Lines starting with `#` are notes. Today, Scheduled, All and Completed can be changed there by hand, on all devices; do that once every device has this version.
- **See the hidden settings list.** Turn on “Show settings list” under Settings Sync in Settings, on Mac, iPhone, iPad or Ubuntu, and the “TaskMenu settings” list that settings sync uses is in the list picker, with a gear. Its tasks open and can be edited, and an edit there changes the setting. It stays out of views, counts, reminders and widgets, and can't be renamed or deleted from the picker. Each device has its own switch, off by default.
- **Panes in the Mac's menu bar panel.** Pick Show Panes in its “…” menu for panes: as many lists as fit, side by side or stacked, with the task editor beside them. Split, move and close them from the same menu or with ⌘D, ⇧⌘D and ⌥⌘W, go between them with ⌃⌥ and the arrow keys, and drag a pane by its header to another place; the panel grows to fit. Drag it smaller and the panes that no longer fit are hidden, the editor first, until there is room again. Pick Show Panes again for the usual one or two lists.
- **Text size and several tasks at once in the Mac's menu bar panel.** Its “…” menu has Text Size (also ⌘+, ⌘− and ⌘0), from 80% to 200%. ⌘-click, ⇧-click or ⌘A select several tasks to mark done, move or delete, and Space and Delete act on the selected tasks. Notes previews show up to three lines as the panel gets wider, and in a saved view a new task goes to the selected task's list.
- **Pin the Mac's menu bar panel open.** With the pin at the top on, the panel stays under its icon when you click in another app or open Settings, until you turn the pin off. Clicking the icon still closes and opens it, or brings it over from another desktop, and TaskMenu remembers the pin.
- **New iPhone and iPad screens (source builds only so far).** The home screen has four tiles with their counts, Today, Scheduled, All and Completed, above each account's lists, and a search in every list. They cover all accounts and need no setup. Tap New Task or a task's title and type right in the list: Return adds the next one, and buttons above the keyboard set the date, deadline, notes, indent and list. ⓘ or a swipe opens Details; swiping the other way makes a task a subtask or takes it out again. A line under the title appears only when you are offline, when something went wrong, or when a change needs your review, which shows both versions side by side. On iPad the tasks have the room beside the sidebar to themselves, and Details opens at the task. New subtasks go last. The phone and iPad no longer make, edit or delete saved views; those that come with your settings are listed under the four.
- **Today in the iPhone and iPad widget.** A new widget shows Today, and Edit Widget offers Today, Scheduled and All above the lists. Rows show their date and, in a view, their list; the Lock Screen has the count with the name.
- **Drag the Mac's menu bar panel to a bigger size** by its sides, its bottom or a bottom corner. It stays under its icon and remembers its size, with a width of its own for two lists side by side. From 560 points wide, an open task shows beside the list, with a line between them to drag. Reset in Settings › Tasks brings the usual size back.
- **Ubuntu: sign-in with a Google client made for desktop apps.** With such a client in `Config.xcconfig`, the browser brings the answer straight back to TaskMenu. Clients used until now keep working the same way.
- **Ubuntu app, first version (source builds only so far).** A small resizable window for Ubuntu 24.04 and later: sign in with Google through your browser, use several accounts, switch lists, and add, tick, edit, search, sort, move and delete tasks and subtasks, with scheduled dates and deadlines. Changes made offline wait and are sent when Google is back. Sign-ins are kept in the desktop's password store. Accounts have names, colors and icons, notes show formatted with links to click, and saved views and settings sync work as on the other devices. A wide window shows the open task beside the list, and two lists if you like; text goes from 80% to 200%. Drag tasks into order or to the other list, select several, and use the keyboard for nearly everything (Ctrl+? lists the keys). A date and notes can go with a new task. Reminders come at 9 AM on the scheduled day, an icon in the top bar keeps TaskMenu at hand and shows the number of open tasks (or those scheduled today, or none), and it can start at login. It shares its models and services with the Mac app, which works as before.
- **Task panel under the icon on Ubuntu (experimental).** With TaskMenu's add-on for GNOME, a click on the icon in the top bar opens your tasks right under it, as on the Mac, with everything the window can do. Without the add-on the icon keeps its menu.
- **On Ubuntu a task opens over its list**, as on the Mac: in the panel and in a window without a column for it, the editor slides over the list, a subtask's over its parent's, and closing it saves. The panel shows notes and dates at its normal width.
- **The panel under the icon on Ubuntu is easier to resize.** Drag a side, the bottom or one of the grips in its bottom corners. Before, only a thin strip outside the panel worked. It remembers its size.
- **TaskMenu sits in the Ubuntu desktop as on the Mac.** With the add-on for GNOME: a click on the dock, the top bar or the desktop closes the panel and does its own thing; a right click on the icon offers Settings and Quit; Keep on Top in the "…" menu keeps the window over the others, maximized ones too, and on every workspace, but behind an app in full screen; and a shortcut (Alt+Shift+Super+T, or your own in Settings) shows and hides the window from any app. Reminders also come while TaskMenu is closed.
- **The task editor on Ubuntu is now close to the Mac's.** It shows the task's subtasks, to tick, add or open, and moves a task to another list. A long title wraps, up to three lines. A wide editor has buttons for headings, bullet lists, links and code too, and Ctrl+Shift+X strikes text through.
- **Adding a task on Ubuntu works like on the Mac.** The field names the list the task goes to. Start typing and two buttons appear: a calendar and notes, which can now have several lines. Return in the title or Ctrl+Return in the notes adds the task, and Escape in the notes goes back to the title.
- **Task rows on Ubuntu work like the Mac's.** A ticked task stays in place for half a second, and a second click in that time undoes it, with the subtasks it ticked. Finished tasks are crossed out, and a task's finished subtasks fold into a "Completed" line under it. Point at a title or notes that are cut off to read them in full. The circles are easier to see, and smaller for subtasks and in a tiny window. Drop a task on another one, or among its subtasks, to make it a subtask. Add Subtask opens a field right in the list; Return adds a subtask and stays ready for the next one. Rows slide when they come, go or move, and a new task lights up for a moment.
- **More in the Ubuntu app's Settings.** See the version, check for updates (also by itself, once a day) and open the help pages. Accounts has Disconnect, which also takes back TaskMenu's access at Google. App links such as `claude://` in titles and notes open their app.
- **The Ubuntu app's list header works as on the Mac.** Refresh (which turns while tasks load) and Sort have their own buttons, the filter field is always there from the Compact size up, and finished tasks sit under a "Completed" line that opens and closes. New lists and new names are typed right in the header. The status line has an icon for each state and a progress bar while changes sync, the list picker marks lists that Google does not have yet, and the demo says so in a banner with Exit Demo. Ctrl+A in a text field no longer selects the tasks too.
- **Menus, Settings and look of the Ubuntu app now match the Mac's.** The "…" menus have the Mac's items in the same order, with submenus and keys. Settings is a window of its own with the Mac's sections, Accounts among them. The panel has the button for two lists side by side, which makes it twice as wide. With the add-on for GNOME, Settings can make the window and the panel see-through and frosted; this is experimental and off by default.
- **Panes in the Ubuntu window, as on the Mac.** Split the window into task lists and one editor from a pane's "…" menu (Split Right, Split Down, Move Pane, Show as Editor or List, Close Pane), drag the line between two panes, or drag a pane by its name onto an edge of another one. Ctrl+D splits right, Ctrl+Shift+D down, Ctrl+Alt+W closes a pane, F6 and Alt+Shift+arrows go from one to another. The layout is remembered, and a window too small for it shows the list used last.
- **The panel under the icon on Ubuntu now has what the Mac's has.** From 560 pixels wide an open task shows beside the list, and Text Size works there too. Show Panes in its "…" menu gives it the window's panes. Panes without room hide one at a time, the editor first, and come back when there is room, in the window too. One list, two lists and panes each remember their size.
- **Pin the panel under the icon on Ubuntu**, as on the Mac. With the pin at the top on, it stays when you click elsewhere or press Escape, until you click the icon. It lies over other windows, but under an app in full screen and under TaskMenu's own Settings while you use them. The keyboard shortcut opens and closes the panel too. The add-on for GNOME is new: log out and in once.
- **Menus, the open task and Settings on Ubuntu are arranged as on the Mac now.** Rename List and Delete List are at the end of the list picker. An open task has Delete at the top, and the question before deleting says how many subtasks go too. Settings has the tabs General, Tasks, Account, Sync and About, and Tasks can give the panel its usual size back.
- **Pick up where you were on iPhone.** TaskMenu opens on the list or saved view you last had on screen, or on the lists if that is where you left. iPad already did this. A widget or a reminder still opens its own list or task.
- **Extra Large widget.** On iPad and Mac, the wide Extra Large size shows one list or saved view in two columns, or two of them side by side: Edit Widget › Second List (Extra Large), which an iPhone does not have. With iOS 27 and macOS 27, iPhone and Mac also have a tall one with a single long list.
- **A task's details take the place of the list on iPad**, with room to read and write. Back goes to the list and saves. The iPad shows one list at a time.
- **Select several tasks on iPhone and iPad.** “…” › Select Tasks, tap the tasks, then mark them done, move them to another list or delete them. The Move menu says how many subtasks stay with their parent.
- **Keyboard shortcuts on iPad.** With a keyboard, ↑ and ↓ go through the tasks, Return opens one, Space marks it done and ⌫ deletes it after asking. ⌘N, ⌘F, ⌘R, ⌘A and the keys that move a task work as on the Mac; hold ⌘ to see them.
- **Tappable links on iPhone and iPad.** Web and email addresses in a task's title open with a tap in the list, and have a row of their own in the open task. With Markdown off, addresses in the notes open with a tap too.
- **Support and Privacy in Settings on iPhone and iPad**, the same pages as on the Mac.
- **Notes and a scheduled date while adding a task on the Mac.** Start typing in the add field and two buttons appear: a calendar (Today, Tomorrow, Next Week, Pick a Date…) and notes. Return still adds the title alone; in the notes, ⌘Return adds the task. A task Google refuses goes back in the field instead of being lost.
- **Open-task counts in the Mac's list picker**, next to each list and saved view that is loaded.
- **Account names, colors, icons and order on iPhone and iPad.** With two or more accounts, tap one in Settings to give it a short name, a color and an icon, and touch and hold to drag it into another place.
- **Reminders for every list on the Mac.** With scheduled task notifications on, reminders now come from every list of every account, not only the lists on screen. With the menu bar count off, TaskMenu checks the lists every 15 minutes for them. Clicking a reminder opens its task.
- **Deleting a task on the Mac asks first**, from the right-click menu and from the editor.
- **Deadlines** — see and set the day a task has to be done by, next to the day it is scheduled for. Task rows mark a deadline with a flag, and show its day in orange when it is today or tomorrow and in red once it has passed. Set, change or clear it in the task editor. Google doesn't allow deadlines on repeating tasks. Sorting, reminders and the menu bar count still follow the scheduled date. Deadlines set, moved or cleared offline are sent with the rest of the change, and a saved view and Review show them too. The iPhone and iPad app keeps deadlines but does not show them yet.

- **iPhone and iPad app (source builds only so far).** Sign in with Google, add more accounts, browse every account's lists with their open-task counts, and search. Add, tick, edit and delete tasks and subtasks, set scheduled dates and deadlines, fold subtasks, drag tasks into order, move them to another list of the same account, sort a list, and create, rename and delete lists. Searching in a view on the phone or iPad is for now only. Changes made without a connection are kept on the device and sent when Google is back; Review settles one that clashes with an edit made elsewhere. Notes show formatted, with checklist boxes you can tick; Edit shows them as typed, with buttons for bold, lists, links and more above the keyboard, and Return continues a list. Settings can turn the formatting off. It opens on your saved tasks when offline. Tasks with a scheduled date get a reminder at 9:00 that day, from every list; opening one shows its task, and Settings can turn them off. When iOS allows it, the app refreshes in the background, so tasks added elsewhere get their reminder too. It shares its models and services with the Mac app, which works as before. An iPhone on its side shows lists and tasks side by side.
- **iPhone and iPad widget (source builds only so far).** Put a list or a saved view on the Home Screen, small, medium or large, or on the Lock Screen: the next task above the clock, a circle with the number of open tasks, or a rectangle with the next tasks. Touch and hold it, then Edit Widget, to choose what it shows and a list's sort order. Tick a task right in the Home Screen widget; in a saved view it is completed in its own list and account. Tap a task to open it in the app, or the title for the list or view; the small and Lock Screen sizes open the list or view. The widget updates after a change in the app, and otherwise when iOS allows it. Without a connection it shows the last saved tasks, and a task ticked there is sent to Google the next time the app runs.

- **Rename and delete task lists** (from upstream #31). With several accounts each account's default list can't be deleted. Both wait until Google is reachable and no changes are waiting to sync.
- Several Google accounts at once. Settings > Accounts lists them; Add Account opens Google's account chooser, and each account can be removed, reordered by dragging, or made the default. Lists from every account appear together, grouped under each account's email in the list picker, and either pane can show a list from any account.
- The menu bar count adds up every account, and reminders for scheduled tasks come from every account (naming the account when there are several).
- When one account's sign-in expires, only that account asks to sign in again; the others keep working.
- Each desktop widget can show any of your accounts: its settings now ask for an Account, then offer that account's lists. Widgets added earlier keep working and follow their list's account. A widget set to an account you have removed says "Account removed — edit widget".
- **Open with your tasks when offline** — TaskMenu now saves your lists and tasks in its Caches folder and shows them as soon as it launches, before Google answers. With no connection, the saved tasks stay on screen with a note saying when they were saved, and everything refreshes from Google once you are back online. Signing out deletes the saved copy.
- **Edit while offline** — with no connection, completing, editing, deleting, adding, reordering and moving tasks, and creating lists, all work and show at once. The changes wait in a queue that survives quitting, each task shows a "Waiting to sync" marker until Google confirms it, and a strip under the list says how many are waiting. When the Mac is back online they are sent to Google in order, with a progress bar. If a task was changed or deleted on another device in the meantime, your change is not sent over it: the strip offers Review, where you choose Keep Mine or Keep Google's for each. If Google is briefly unavailable, or a reply is lost on the way back, the changes keep waiting and are tried again without being sent twice; TaskMenu says so, and sets a change aside if Google keeps failing on it for over an hour. A list can’t be deleted while changes to it are waiting. Signing out with unsynced changes asks first and offers Sync and Sign Out, which sends them, then signs out (waiting for the connection if needed, and cancellable from the strip). If your session expires or access is revoked, the waiting changes are kept and sent when you sign back in to the same account. If changes made elsewhere conflict with yours, or Google can’t save changes for now, TaskMenu says so and stays signed in. The widget's Complete button queues too: a task completed in the widget with no connection disappears from it at once, and TaskMenu sends the completion, with the task's own account and the same check, once it is back online. The task stays out of the widget until Google has it.
- **One status line for offline and sync** — being offline, changes waiting, sync progress, conflicts to review and a pending Sync and Sign Out now share a single grey line under the list (for example "Offline · 3 changes waiting · saved 07:15"), instead of a red "Offline" error strip stacked over the sync strip. When the last change reaches Google it says "All changes synced" for 3 seconds. The red strip is kept for real errors.
- **Offline with several accounts** — each account's saved tasks and waiting changes are kept separately, so an offline launch shows every account's lists, and each change goes to its own account when you're back online. If one account has to sign in again, its changes wait for it while the others sync. Review says which account a conflict is in, and removing an account warns about that account's unsynced changes only.
- **Saved views** — a view shows tasks from lists you choose, across one account or several, in one list. Make one with New View… in the list picker: pick its lists (ticking a whole account also picks up lists you add there later), a filter, whether completed tasks show, a sort (Scheduled, Title, List, or By list, which keeps each list's own order and lets you drag within a list), and the list new tasks go to; the button by the add field sends one task to another of its lists. Each row is tagged with its list, plus the account's initial when the view spans accounts. Changing the sort or completed switch while in a view saves it to the view; the search field starts with the view's filter, which Edit View… changes. Edit View… and Delete View… are at the end of the list picker. Every change goes to the task's own list and account, offline too. Views keep only settings, and a view whose list or account is gone keeps working with a note saying so. Either pane can show a view.
- **Account colors and short names** — with two or more accounts, each gets a color (new accounts take a distinct one automatically) and can have a short name of up to 12 characters, such as "Work", set in Settings > Accounts. The list picker groups lists under the short name with the account's color (the email shows as a tooltip), the list header shows the account's color dot, and reminders name the account by its short name. With one account nothing changes.
- **Account icons** — each account can also pick one of 12 icons (person, briefcase, house, building, graduation cap, heart, star, cart, airplane, hammer, leaf, sparkles), tinted with its color, from the icon button in Settings > Accounts. With two or more accounts the icon replaces the color dot in the list picker and the list header. In a saved view that mixes accounts, every row shows its account's icon before the checkbox and its tag names the account by short name ("Projects · Work"); a view of one account shows the icon once in its header.
- **A shortcut that opens the menu bar panel from any app**, ⌥⇧⌘T by default. Press it again to close the panel, however it was opened. With “Keep open when opened with the shortcut” on, in Settings › General, what it opens stays open when you click elsewhere, without changing the pin. Change or clear it in Settings › General. A combination macOS uses itself (such as ⌃⌥Space for switching input sources) is refused as "Used by macOS", and one another app holds as "Shortcut unavailable". The default is not the ⌘⇧T from the old TODO entry, because browsers use ⌘⇧T to reopen a closed tab and a global shortcut would take it from them.
- The task editor on the Mac fills its space: fields span the width, subtasks show every row that fits, and notes take the rest of the height. A subtask's editor fills the same way as its parent's.
- **Settings sync** (optional): Settings › Sync keeps your saved views, account names, colors, icons and order, and settings the same on your Macs, iPhone and iPad. Turn it on on each device with the same Google account. A device new to TaskMenu joins by itself when the account already has synced settings, and otherwise asks once; where TaskMenu was already in use it stays off until you turn it on. The settings are kept as text in a list named "TaskMenu settings" in your Google Tasks: TaskMenu hides that list everywhere, Google's own apps show it, and you can change a line there by hand. A line with a mistake is left alone and named in Settings. Changes made without a connection wait. When two devices change different things both are kept; for the same setting the last one saved wins. Editing a view on a device that lacks one of its accounts or lists keeps them in the view. A view deleted on one device goes from the others. When a device brings a view with the name of a synced one, TaskMenu asks which to keep, or both, and changes neither before that. Menu bar count, transparency, Keep on Top, text size, window shortcut and update checks are shared between Macs only. Window layout, sort orders, launch at login and reminders stay with each device, and sign-ins are never shared. Deleting the list turns the sync off and changes no setting.
- App links in tasks (#35): `claude://`, `slack://`, `zoommtg://`, `msteams://`, `notion://`, `obsidian://`, `things://`, `linear://`, `figma://`, `vscode://` and `message://` links in a task's title or notes are clickable like web links, and hovering one names the app that opens it ("Open in Claude"). A link whose app isn't installed stays plain text.
- Clickable links in tasks: web addresses (`https://…`, `www.…`) and email addresses in a task's title or notes show as links. Click one in the task list or in the task editor's notes to open it in your browser or mail app; clicking elsewhere on the row still opens the task, and editing shows the plain text.
- Markdown in task notes: tasks with notes open in a formatted View (bold, italic, headings, lists, checklists, links, quotes, code), with a View / Edit switch in the editor header, right after the Back arrow, that stays in the same place in both modes. Click a checklist box in View to tick it. Edit shows the plain text with Bold, Italic and Checklist buttons, an "Aa" menu for the rest, ⌘B/⌘I/⌘K, and Return continuing a list. In View the notes box grows to fit the formatted notes (up to 200 pt). The notes preview in the list drops the Markdown symbols and shows checklist progress ("✓ 1/3 done") where the checklist starts. Notes are still saved to Google exactly as typed. In the window's editor pane, View / Edit, the formatting buttons and Done sit in the pane's own header row, and a wide pane also shows Heading, Bullet List, Link and Code buttons (the "Aa" menu then keeps Numbered List, Quote and Strikethrough). Turn it off with "Format notes as Markdown" in Settings.
- Sort by last modified, newest change first.
- Reverse order option in the Sort menu, for every sort and per side-by-side pane; the widget's sort settings gain both.
- Saved views can also sort by Last modified and reverse their order; both are saved with the view.
- In a saved view, a new task goes where you are working: with a task selected it joins that task's list and account (the first selected one, at the top level even when a subtask is selected); with nothing selected it goes to the view's "Add new tasks to" list, and a list picked from the add field's list button still wins. The add field says where it will go, with the account when the view spans accounts ("Add a task to My Tasks · Work"). The add field's list menu and the view editor's "Add new tasks to" now group lists under their accounts, so several "My Tasks" can be told apart, and a view of one list no longer offers the choice.
- **Saved views in the desktop widget** — Edit Widget now has one Show menu: your saved views first, then each account's lists, grouped by account in the list picker's order. A view widget shows the view's tasks merged, filtered and sorted exactly as in TaskMenu (Sort Order and Reverse Order hide, since the view keeps its own), with the view's name and task count in its header; when the view spans accounts, each row ends with its account's icon. It fetches each list with that list's own account and falls back to the saved tasks offline. The circle in front of a task completes it in its own list and account, offline too; tapping anywhere else opens TaskMenu on the view. A deleted view says so and asks you to edit the widget; a view missing a list or account shows the rest. Existing widgets keep their list (Edit Widget no longer says "Unable to Load" for them). The widget's shared data holds view names, list names, colors and icons only, never emails or short names.
- With two or more accounts, the desktop widget's header shows the list's account icon in its color.
- Task rows show a one-line preview of the task's notes under the title, with a Settings switch to turn it off.
- Move tasks without dragging: right-click an open task in My order for Move Up, Move Down, Move to Top, Move to Bottom, and Make Subtask (or Move Out of Parent on a subtask), or press ⌥⌘↑/⌥⌘↓, ⇧⌥⌘↑/⇧⌥⌘↓, ⌘] and ⌘[ on the selected row. The row moves at once and stays selected; a burst of presses syncs to Google once, after a short pause.

- The sort button is highlighted and names the current sort in its tooltip whenever a list isn't in plain My order.

### Fixed
- Unticking a checkbox in notes right after ticking it on the Mac is no longer lost, and the format shortcuts also work with Caps Lock on.
- On Ubuntu, an open calendar or menu no longer moves under the pointer when the line at the bottom of the window comes or goes. A click could land on another day, or on none.
- Adding a Google account, loading lists and changing tasks no longer wait for your answer to the system's notification question. Until you answered it, Add Account… stayed on “Waiting for Google…” and no other account could be added.
- Settings sync leaves your own tasks in the “TaskMenu settings” list alone, and deletes the list only when nothing of yours is in it. Changes saved on two devices at the same moment are both kept.
- On iPhone and iPad, a half-typed subtask is no longer added when you open Control Center or the app switcher.
- On iPhone and iPad, format buttons work on notes with Windows line endings, and on whole selected lines.
- On iPhone and iPad, the details screen is readable at the largest text sizes.
- On iPhone and iPad, the saved tasks stay when the system starts TaskMenu before the first unlock after a restart, and opening offline says how old they are.
- On iPhone and iPad, a tapped reminder opens its task also while you type in a list.
- On an iPad held sideways, the keyboard closes when you open a task from the search, instead of covering half of it.
- A widget whose account has to sign in again keeps its list and says so, instead of showing another account's list.
- On the Mac, going back to Settings while the popover is open, for example from Mission Control, no longer puts another app in front of it when the popover closes.
- Signing out while a widget is renewing its access to Google no longer leaves a token in the Keychain.
- "Today" and "Tomorrow" in the task rows change at midnight, also when nothing else does, for example in a popover that stays open overnight.
- Saving an open task whose account was just removed says that it was not saved, instead of sending it to another account.
- Holding Space down ticks the selected tasks once, instead of ticking and unticking them over and over.
- In the calendar, a grey day of the month before or after can be clicked.
- Reminders no longer come from an old saved copy of a list. A list that is not shown gives reminders once it has been fetched.
- In All, on iPhone, iPad and Ubuntu, a task can be dropped next to an open subtask whose parent is completed.
- At the largest text sizes, the four views on the iPhone's home screen are below each other, so their names are not cut off.
- Switching lists right after adding or changing a task no longer leaves the new list empty or out of date until the next refresh.
- **A copy of TaskMenu built with the wrong Google settings no longer signs you out.** Google then refuses the app, not your account: your sign-ins and unsent changes now stay, TaskMenu says to install it again, and a copy with the right settings carries on with them. Before, every account had to sign in again. A sign-in you withdraw at Google still ends at once.
- On iPhone and iPad, a quick second tap unticks a checkbox in the notes, words typed fast in a list in the notes are no longer lost.
- On iPhone and iPad, letters typed right after Return in a new task are no longer lost, and the next empty row no longer stays behind the keyboard.
- On iPhone and iPad, the ⓘ of a new task opens its details, tapping the text being typed keeps the keyboard, and every new task gets the keyboard, not only the first.
- Notes on iPhone and iPad with text that is both bold and italic, `***like this***`, no longer crash the app.
- Changing a task's notes after ticking a checkbox in them no longer looks like a change made on another device. If the notes really were changed elsewhere, ticking a box asks instead of overwriting them.
- Back and the format buttons in the task editor now react to clicks just above or below their icons too.

- On Ubuntu a new task Google refuses waits for the list or view it was typed in, also when you have gone to another one meanwhile.
- **The Extra Large widget no longer shows an empty list.** With some lists of 16 to 22 tasks it had only its title and “+22 more”.
- **A task Google refuses comes back in its own list.** If you had switched lists in the meantime, it appeared in the add field of the other list, and Return added it there. It now waits until you go back.
- **Undo keeps working in the add field** after adding a task with notes.
- **The date chosen while adding a task stays right overnight.** “Tomorrow” becomes “Today” the next day, and closing the menu bar panel also closes the calendar of the add field.
- **The Mac widget no longer freezes after TaskMenu is replaced by another build.** macOS could keep the old widget running and refuse its updates, so a ticked task stayed. The old widget now quits by itself, once any tick is saved. This works from the build after this one on.
- **A wide menu bar panel uses its width for the list** until you open a task, instead of keeping an empty “No task selected” column. Making the panel wider or narrower no longer closes the open task: it moves beside the list or over it, with what you typed and the cursor in place.
- Switching between one and two lists in the menu bar panel keeps the task you have open in the first list, and what you typed in the add-task fields.
- Dates, deadline flags and links are readable on a selected task: they turn white on the blue, instead of staying red, orange or blue.
- Clicking the menu bar icon again right after closing the panel opens it. That click used to be lost while the panel was still fading out.
- Opening the menu bar panel again with a task open puts the cursor back in that task. Typing used to go into the hidden add-task field.
- Google's answers, with your tasks in them, are no longer kept in a system cache that signing out didn't empty. Copies left by earlier versions are deleted when TaskMenu starts.
- Removing one of several accounts while TaskMenu is sending its changes no longer signs you out of the others, or leaves one of its changes for review, and what was not sent yet stays unsent. A list you were naming for that account is no longer created in another one.
- On iPhone and iPad, text you are typing in a task when its account's sign-in expires stays with that account.
- Signing out while TaskMenu is still waiting for Google no longer leaves your account's email or an access token in the Keychain.
- A long title in a narrow list on the Mac no longer squeezes the task's date down to a letter or two; the title is cut off instead.
- The Extra Large widget uses about half the memory with two long lists. On an iPad it could go over what iPadOS allows a widget, and then stay empty or stop updating.
- On iPhone and iPad, "Updated … ago" under a saved view follows the refreshes TaskMenu makes by itself; before, only a pull or reopening the app moved it.
- Searching in a saved view on the Mac no longer changes the view's filter, so the search no longer shows up on your other devices. Edit View… changes the filter.
- The list or view on screen is checked for changes made elsewhere every minute, on the Mac, iPhone and iPad; before, it could take 5 minutes, or on the Mac wait until you opened TaskMenu again.
- Text typed in the editor pane is no longer lost when you pick another list before it is saved.
- With no connection, completing a task in the desktop widget no longer takes about 7 seconds: the widget checks for a network first instead of waiting for an old connection to fail.
- Deleting a list or removing an account also removes its reminders, also when the account's sign-in had expired. A task added offline gets its reminder at once, and only one.
- Saved views: a view's filter works again right after a relaunch; editing a view no longer drops its reverse order, or the lists of an account that isn't loaded at that moment; a view keeps a list created offline once Google gives it its real ID, and a task ticked there at that moment is saved; a view made before Google had identified the account keeps its lists; a view whose account has to sign in again can still be renamed; and refreshing a view updates its "Updated" time and ends the offline note.
- A change made to a task at the very moment an earlier change to it was being sent is no longer lost, and a task deleted while it was being created stays deleted.
- After working offline, an edit is no longer reported as a conflict when the task was only moved, not changed, on another device.
- After an editor closes, focus goes back to the list, so the arrow keys and typing work right away (from upstream).
- A save that lands while the editor is sliding in no longer leaves it stuck open, and pressing Return again during a save no longer saves twice (from upstream).
- The popover editor's subtask list shrinks to two rows when a long title wraps, keeping Delete Task in view (from upstream).
- Settings keeps its scroll position when you change a setting instead of jumping back to the top.
- Links in task titles no longer block dragging a row by its link text, and double-clicking a link no longer opens the task editor.
- Subtasks shown in a task's edit screen can now be edited: clicking one opens its own editor, and Back returns to the parent task (#15).
- When Google rejected an account's sign-in while refreshing the widget, the widget removed the account from TaskMenu altogether. It now only signs that account out, so TaskMenu asks it to sign in again, and the other accounts' lists stay in the widget.
- Opening a task's editor no longer leaves a blank strip on the left of the popover, or pushes two side-by-side lists sideways: the editor fills its list's full width.

### Changed
- **Click notes to edit them on the Mac.** Formatted notes in the task editor turn into plain text when you click them, with the cursor where you clicked, and show formatted again when you move on. This replaces the View / Edit switch. While you type, one row under the notes has every format button, instead of the “Aa” menu. Escape first ends the typing; the next one closes the task and still asks before it drops what you typed.
- **Long notes leave room for the rest of an open task**, on the Mac, iPhone, iPad and Ubuntu. They show about eight lines, then Show More. A click or tap in the notes opens them too, ready to type. On the Mac and Ubuntu this is for tasks with more than five subtasks, and five stay in view beside the opened notes.
- **Every pane has the same “…” menu, on the Mac and Ubuntu.** The editor’s now has Settings, Sign out and Quit too. Edit View and Delete View moved to the end of the list picker, where lists have Rename and Delete. The commands for several selected tasks are in the bar below the list and in the right-click menu only.
- **An account’s icon is beside its name everywhere**, on the Mac, iPhone, iPad and Ubuntu, with two or more accounts: also in New List, Add a task, the view editor, Settings Sync and the iPhone’s menus and search. The name of a list, or of a saved view with lists of one account only, has it too, now also on iPhone and iPad, in their widgets and on Ubuntu.
- **Mark a task done while you edit it, on iPhone and iPad.** Details has the task's circle beside its title: a tap saves what you typed and marks the task done, and a second tap undoes it, with the subtasks it ticked. In the list, the circle of the row you are typing in now also ends the typing. The blue checkmark that saved and closed looked like marking the task done: in Details it is now an ×, in the list a button that puts the keyboard away. Both still save.
- **The same on Ubuntu, and nothing typed is dropped without a question.** An open task has its circle beside the title, and an × in place of Back and Done, which saves. Escape closes it without your changes, and asks first if there are any. It also asks before it drops a new task, a new subtask, a list's name or a saved view being edited, and Quit asks when a new task isn't added yet.
- **The View and Edit switch of a task's notes is smaller on Ubuntu**, as small as the Mac's, and so are the formatting buttons beside it. More of them fit at the panel's normal width.
- **Mark a task done while you edit it, on the Mac.** The open task has its circle beside its title: a click saves what you typed and marks the task done, and a second click undoes it, with the subtasks it ticked. “Done” is gone: an × saves and closes, and Back in a subtask saves too.
- **The Mac asks before it drops what you typed in a task.** Escape closes an unchanged task at once, and otherwise asks “Discard your changes?”. A subtask you were still typing is added when you close the task, and if Google refuses a change, the task stays open with your text. In the editor pane, a slow save no longer closes the task you opened next and drops what you typed there. What you type while a save is still running is saved too.
- **Nothing else you typed is dropped without asking either.** Escape in the Mac's new task, subtask and list name fields, and Cancel in a view's settings or in New List and Rename List on iPhone and iPad, ask first. A list name or subtask you were still typing when the panel closed, or when you sorted or searched, is still there when you come back. On iPhone and iPad a new task with notes but no title is kept, named after the first line of its notes.
- **Every task on iPad has an ⓘ** at the end of its row, which opens its details. Before, it showed only after a tap on the title. iPhone stays as it was.
- **More room for tasks on iPhone and iPad.** New Task is now a + beside search, in one frosted row at the bottom on iPhone (iOS 26 and later) and at the top on iPad. On iPhone the row shrinks to a small pill while you scroll down and is back when you scroll up; the pill still adds and searches. On iPad the top row moves out of the way in the same way and leaves only the list's name, as in Safari. The home screen's New Task and Add List do the same.
- **The separate window is gone.** The Mac's menu bar panel now does its work: pin it to keep it open, drag it bigger, and split it into panes. Open in Window and Keep on Top are no longer in the “…” menu.
- **Brought in crazytan's 1.9.0**, listed below. Where both had the same feature, this version now uses crazytan's.
- **The list of your Google accounts is also saved in the form crazytan's version will use**, so either one can read it. You stay signed in to every account.
- **Settings has tabs**: General, Tasks, Sync, Account and About. Settings sync is under Sync, several accounts under Account, and the shortcut under General. Two lists side by side is turned on and off with the button beside Refresh.
- **Rename List… and Delete List…** are in the list picker instead of the "…" menu.
- **Delete Task** is a trash button beside Done, and every question shows on a card in the panel.
- Opening a task slides its editor in, on the Mac.
- App links in tasks, such as `claude://`, are clickable on the Mac and ask before they open.
- Update checks and installs are only in the direct-download version, and use crazytan's update feed.

- **"Due date" is now called "Scheduled"**, to tell the day you plan to do a task from its deadline: in the task editor, the sort menu, the menu bar count, reminders, Settings, Review, the widget, and the iPhone and iPad app. The settings text and the settings sync keep their old wording, so other versions can still read them.
- Reordering (drag-and-drop and the new Move commands) also works when My order is reversed; up and down always follow the screen.
- **Circles tick at once** — clicking a circle fills it right away, in the desktop widget and in the lists. In the lists the task then stays in place for half a second before it moves, and a second click in that time undoes it, subtasks included. If the change is refused, the circle opens again. The iPhone and iPad lists do the same.
- A long task title wraps onto up to three lines in the task editor instead of scrolling sideways. Return in the title saves and closes the editor, and a pasted line break becomes a space.
- In a wide panel, the editor beside the list lets the title wrap onto up to five lines.
- The sort button is highlighted and names the current sort in its tooltip whenever a list isn't in plain My order.
- Sign-in credentials are now stored per Google account in the Keychain, the groundwork for multiple accounts. Existing sign-ins move over automatically on first launch and nothing changes on screen.
- Going back to a TaskMenu version from before this change asks you to sign in again.

## v1.9.0 (2026-12-28)

### Added
- **Work offline** — add, edit, complete, reorder, move and delete tasks with no connection, and create lists. Changes show at once, are kept if you quit, and are sent to Google when you're back online. Each waiting task is marked, and a strip under the list says how many are waiting. Completing a task in the widget works offline too. Renaming and deleting a list still need a connection.
- **Review conflicting changes** — if a task was also changed or deleted on another device, TaskMenu asks before sending yours. Choose Keep Mine or Keep Google's for each one. Keep Mine sends only what you changed.
- **Deadlines** — set the day a task has to be done by, next to the day it is scheduled for. Task rows show it with a flag, in orange when it is today or tomorrow and in red once it has passed. Sorting, reminders and the menu bar count still follow the scheduled date. Google doesn't allow deadlines on repeating tasks.
- **Markdown in notes** — bold, italic, headings, lists, checklists, links, quotes and code show formatted, with a View / Edit switch in the task editor. The list shows checklist progress. Notes are saved to Google exactly as you type them, and you can turn formatting off in Settings.

### Changed
- **Updates install themselves** in the direct download and Homebrew versions, from this release on. TaskMenu shows what's new, then downloads, installs and relaunches for you, or does it on its own if you choose. If you turned off automatic update checks, they stay off. The App Store still updates its own version.
- **"Due date" is now "Scheduled"**, to tell the day you plan to do a task from its deadline.
- **New Settings window** with General, Tasks, Account and About tabs. Your settings are kept. Two lists side by side is now turned on and off only with the button beside Refresh.
- **Rename List… and Delete List…** moved from the "…" menu to the list picker.
- **Delete Task** is now a trash button beside Done in the task editor, and asks first.
- Signing out with unsynced changes asks first, and offers to sync them before signing out.
- Questions, such as deleting a list or opening an app link, now appear inside the popover instead of in a separate window.

### Fixed
- With two lists side by side, opening or closing a task slides within its own list instead of across the other one.
- Text fields, the date panel and Settings boxes have a light outline again instead of a near-black one.
- A list with no open tasks no longer shows two lines above its completed tasks.

Thanks to @nijaba, who contributed offline editing, deadlines, Markdown notes, and the new list menu and in-popover questions.

## v1.8.0 (2026-12-20)

### Added
- **Open with your tasks when offline** — TaskMenu saves your lists and tasks on your Mac and shows them as soon as it launches, before Google answers. With no connection, the saved tasks stay on screen, read-only, with a note saying when they were saved. Each list can be edited again once its tasks have been refreshed from Google. Signing out deletes the saved copy.
- **Rename and delete task lists** from the "…" menu. Delete first shows how many tasks the list holds, completed ones included, and asks for confirmation. Google doesn't allow deleting the default list, so its Delete item is greyed out.
- **Move tasks without dragging** — in My order, right-click an open task for Move Up, Move Down, Move to Top, Move to Bottom, and Make Subtask (or Move Out of Parent on a subtask). With a row selected, press ⌥⌘↑/⌥⌘↓ to move it up or down, ⇧⌥⌘↑/⇧⌥⌘↓ to move it to the top or bottom, ⌘] to make it a subtask, and ⌘[ to move it out of its parent.
- **Edit subtasks from the parent task** — click a subtask in a task's edit screen to open its own editor; Back returns to the parent task.
- **Clickable links** — web and email addresses in a task's title or notes open in your browser or mail app.
- **App links** — links such as `claude://`, `slack://`, `zoommtg://`, `notion://`, `obsidian://`, `linear://`, `figma://`, and `vscode://` are clickable too when the app is installed. Because task text can come from other people, TaskMenu shows the full link and asks before opening it.
- **Notes preview** — task rows show one line of the task's notes under the title. You can turn it off in Settings.
- **More ways to sort** — sort by last modified, newest change first, and reverse any sort order. Each side-by-side pane sorts on its own, and the widget has both options too.

### Changed
- Long task titles wrap onto up to three lines in the task editor instead of scrolling sideways. Return in the title saves and closes the editor.
- The sort button is highlighted and names the current sort in its tooltip whenever a list isn't in plain My order.
- Requests to Google give up after 15 seconds without an answer instead of a minute.

### Fixed
- Editing or completing a task right after reordering tasks no longer makes it jump to another place in the list until the next refresh.
- Deleting or completing a task while its Add Subtask field is open no longer leaves dragging switched off in that list.
- Closing a task's edit screen returns keyboard focus to the task list, so the arrow keys, ⌘N, and ⌘F work without clicking first.
- Escape closes a task's edit screen even when no field has focus.
- A task saved right as its edit screen opened now closes as it should, and a slow save no longer closes a different task opened in the meantime.
- Pressing Done twice while a task saves no longer sends a second save.
- Settings keeps its scroll position when you change a setting instead of jumping back to the top.
- The widget shows a list's new name after it is renamed on the web, instead of keeping the old one until the list's tasks next refresh.

Thanks to @nijaba, who contributed most of the features in this release.

## v1.7.0 (2026-10-19)

### Added
- Configurable macOS desktop widget for viewing and completing Google Tasks, with live refresh and offline cached content.
- Reduce transparency setting for a solid, easier-to-read task popover.

### Changed
- Smaller task-list headings for a more balanced appearance.
- Two-column toggle beside Refresh, highlighted when enabled.

### Fixed
- Show a clear request to sign in again when Google Tasks permission is missing.

## v1.6.0 (2026-08-17)

### Added
- **Two lists side by side** — turn on "Show two lists side by side" in Settings (or in the popover's "…" menu) and the popover widens into two independent panes, each with its own list picker, filter, quick add, sort order, and task editor. Each pane reopens on the list it last showed. Edits made in one pane show up in the other when both show the same list, and moving a task to the other pane's list puts it there right away.
- **Move a task to another list** — right-click a task and pick a list under "Move to", or change the List row in the task editor. The task takes its subtasks with it and lands at the top of the destination list. Works in demo mode too.
- **Create a task list from the popover** — the list picker now ends with "New List…". Choose it, type a name in the header, and press Enter; the new list is created in Google Tasks and opened right away. Escape or an empty Enter puts the picker back. Works in demo mode too (the list lasts for the demo session).
- **Pending-task count in the menu bar** — Settings → General → "Show in menu bar" can put the number of open tasks, or of tasks due today (overdue included), next to the menu bar icon. It counts every list in your account (or every demo list), drops as soon as you complete a task, and refreshes in the background every five minutes. Off by default.
- **Sort by due date** — a sort button in the list header offers "My order" (Google's order, the default) and "Due date", which lists overdue tasks first, then today, tomorrow, and later, with undated tasks at the end. Subtasks stay under their parent in their usual order. Each pane sorts on its own, and drag-and-drop reordering pauses while sorted by due date, since the list no longer shows Google's positions.
- **Add a subtask straight from the list** — right-click a task and choose "Add Subtask" to get an inline field under it. Enter creates the subtask and keeps the field open for the next one; an empty Enter or Escape closes it. New subtasks appear at the top, matching the Google Tasks website.

### Changed
- **Settings no longer has a Quit button.** Quit is still in the menu bar icon's menu, the popover's "…" menu, and ⌘Q.

### Fixed
- **Deleting a list on the Google Tasks website left the app stuck on it** until you quit and reopened — the popover kept asking for a list that was gone. It now notices, re-reads your lists, and moves to another one.

## v1.5.0 (2026-08-16)

### Changed
- **Discord is now an About link** in Settings, next to GitHub, Support, and Privacy.
- **Mac App Store builds** come from a separate `AppStore` configuration that leaves out the update checker and the tips link, since the App Store delivers its own updates and requires In-App Purchase for donations. Settings there shows a plain version row. Direct-download builds are unchanged.

### Fixed
- **"Explore the Demo" did nothing if you had started a Google sign-in and backed out of it** — the demo now takes over from the abandoned attempt instead of waiting for it.

### Added
- **Demo mode** — an "Explore the Demo" button on the sign-in screen opens the app on sample task lists, so you can try everything without connecting a Google account. Nothing leaves your Mac: no sign-in, no network, no reminders, and the sample edits are discarded when you leave. A banner above the list marks the session and exits back to sign-in, as do "Exit demo" in the "…" menu and Settings.

## v1.4.0 (2026-08-03)

### Added
- **Calendar picker for due dates** — the task editor's due-date row now has a calendar button that opens a month view, so you can pick a date instead of only typing or stepping it. Escape or clicking elsewhere dismisses it without discarding your edit.
- **Keyboard shortcuts** — ⌘N and ⌘F jump to the "Add a task" and "Filter tasks" fields, ⌘, opens Settings, and ⌘Q quits from the popover or Settings.
- **Settings… in the menu bar icon's right-click menu**, above Quit TaskMenu.
- Settings now shows the git commit a build came from next to the version number, e.g. `Version 1.4.0 (a1b2c3d)`.

### Changed
- The task editor's "Add subtask" row now sits above the subtask list, so it stays in place as subtasks are added, and its icon and label line up with the subtasks below.
- The popover's "…" overflow menu no longer draws separators between its items.

### Fixed
- **Copy, Cut, Paste, Select All, and Undo now work in every text field** — filter, quick add, task title, notes, and add subtask. These shortcuts were previously dropped.
- **Opening a task now actually slides in** instead of jumping in a single frame, with the list parallaxing behind it.

## v1.3.0 (2026-07-25)

### Added
- **Drag-and-drop task reordering**, synced to Google Tasks: reorder top-level tasks, reorder subtasks within a parent, drop a task onto another to nest it as a subtask, and drag a subtask back out to the top level. A parent moves together with its subtasks, and a failed sync rolls the order back.
- **Task search** returns to the popover: real-time title and notes filtering, a result count, matching subtasks shown with their parents, and an auto-expanded Completed section while searching.
- **Right-click Delete** on task rows in the popover list.
- **Animated task-list updates** — completing, adding, deleting, and reordering slide and fade into place, including the Completed section and completed-subtask disclosures. The task list and edit screen now transition with a slide (and parallax on return), and the list and empty state crossfade. All animations respect Reduce Motion; list switches and search keystrokes stay instant.
- **Accessibility improvements** — task checkboxes and subtask chevrons include the task title in their VoiceOver labels, refresh and loading spinners are labeled, and the notes field has a placeholder and label.
- **"Skip This Version"** in the update alert, for permanently dismissing a release.
- The cursor now shows a pointing hand over task completion circles.

### Changed
- **Redesigned Settings window** with native macOS grouped sections: rounded setting boxes, a combined Updates row, a compact Account row, side-by-side tips and Discord buttons, link-style About buttons, and a standard Quit button. Destructive actions now use red text instead of filled red buttons, and group backgrounds follow light/dark appearance changes.
- **Completing a parent task now also completes its open subtasks**, matching Google Tasks. Incomplete subtasks under completed parents stay visible in the Completed section.
- **Automatic update checks re-run every 24 hours** while the app is running instead of only at launch; "Later" now re-alerts on the next cycle.
- Diagnostic reports are deduplicated and pruned on launch (30-day retention, 200-file cap) instead of accumulating indefinitely.

### Fixed
- **Due dates were corrupted for non-Gregorian system calendars** (for example Buddhist or Japanese) — dates now always use Gregorian years on the wire, instead of showing other clients' tasks centuries off and sending era years to Google.
- **A temporary Google outage no longer signs you out** — only a definitive credential rejection clears the stored login.
- Signing out while a load, edit, or notification sync was in flight no longer leaks the previous account's tasks into the next session or re-schedules cleared notifications.
- A task quick-added during a refresh no longer vanishes when the stale fetch lands, and tasks added while switching lists now land in the list they were created in.
- Failed completion and reorder requests now roll back only the affected task, preserving edits made while the request was in flight.
- Deleting a parent task removes all nested subtask descendants, not just direct children.
- Concurrent requests with an expired session now share a single token refresh instead of each firing their own.
- Clicking a parent's chevron now actually expands and collapses its subtasks.
- **Notifications** — dismissing the 9 AM "Due today" reminder no longer produces a duplicate later that day or re-fires on every refresh; the overnight sync no longer clears reminders for still-overdue tasks; scheduling stays under the system's 64-request limit by prioritizing the soonest due dates; and rapidly toggling the notifications preference now settles on the last chosen state.
- **Task editor** — an empty title no longer overwrites the existing title, notes save trimmed, a due date typed into the picker saves on Done, the subtask list keeps its scroll position, and a background refresh mid-edit no longer discards uncommitted typing or steals keyboard focus.
- **Keyboard** — arrow keys browse the task list without opening the edit screen (Return opens it), and Escape reaches the quick-add and add-subtask fields to clear text, dismiss the field, or close the popover.
- Control-clicking the menu bar icon now opens the same context menu as right-clicking.
- A failed "Launch at login" toggle now shows an alert with the error and a shortcut to Login Items settings, including when macOS holds registration pending approval.
- Disconnecting now reports when Google-side revocation failed, with a pointer to myaccount.google.com/permissions, instead of silently claiming access was revoked.
- The signed-out popover updates in place — a cancelled or failed sign-in restores the button and shows the error.
- The search result count no longer counts non-matching parent rows shown for context.
- Task lists beyond the API's first page are now fetched.
- An unrecognizable GitHub release tag now surfaces as a failed update check instead of a false "Up to date".
- The Completed section stays reachable when every task is done; "No open tasks" appears only when the list is truly empty.
- **Visual polish** — quick-add and search backgrounds, the edit screen's metadata group, and the footer now refresh correctly on light/dark appearance changes; the "Delete Task" button renders in red; long list names no longer collide with the centered "Edit Task" title; completed-section and subtask rows are aligned with the main list; long subtask lists scroll again and no longer clip; the new-task flash highlight tracks the created task instead of matching by title; and labels consistently use a typographic ellipsis.

### Security
- OAuth tokens now live in the data-protection keychain with a device-only accessibility class, with transparent one-time migration of existing tokens.
- Sign-in aborts if the system random generator fails, instead of proceeding with a predictable PKCE verifier and state value.
- OAuth error redirects surface the real error (for example `access_denied`) instead of a misleading state-mismatch message, and empty access tokens are no longer written to the Keychain.

## v1.2.0 (2026-05-16)

### Added
- Added a Support section in Settings with a Discord invite for bugs and feature requests.
- Added GitHub release update checks, including a Settings toggle, manual check button, and launch alert for new versions.

### Changed
- Reworked Settings into clearer General, Account, Support, and About sections.
- Added signed-in account details and clearer support options in Settings.
- Improved task list, task row, subtask, and task detail controls for better spacing, placement, scrolling, and animation.
- Made destructive Settings actions clearer and added confirmation before disconnecting.

### Fixed
- Added a visible Quit TaskMenu control to the signed-out view.
- Kept the menu bar icon highlighted while the popover is open.

## v1.1.0 (2026-05-08)

### Added
- Task notes previews in the main task list, including subtask notes.
- A per-parent reveal row for completed subtasks under active parents.

### Changed
- Moved settings into a dedicated native macOS Settings window.
- Placed the inline add-subtask field before existing subtasks.
- Kept long subtask lists scrollable inside the task detail view.
- Improved task loading by showing cached lists immediately, refreshing the current list when the popover opens, and showing an initial loading state at launch.
- Matched Google Tasks sibling ordering by task position, while keeping completed subtasks at the end when revealed.
- Updated public website, privacy, terms, and settings wording for DMG distribution.

### Fixed
- Improved Google sign-in reliability and error handling.
- Closed the menu bar popover more reliably when clicking outside it.
- Synced Google Tasks due-date updates and clears more reliably.
- Preserved Google Tasks due dates as local calendar days so web and app dates match across time zones.

### Removed
- The experimental full-window Liquid Glass setting.

## v1.0.1 (2026-05-04)

### Added
- Added a right-click menu on the menu bar icon with a Quit action

### Fixed
- Made the task completion checkbox hover target more reliable and preview the checkmark before clicking
- Removed the unstable global keyboard shortcut implementation that interfered with the menu bar window opening
- Removed the shortcut toggle and private AppKit menu bar click simulation, restoring default `MenuBarExtra` behavior

## v1.0.0 (2026-03-08)

Initial release — menu bar app for Google Tasks.

### Features
- **Menu bar app** — lives in the system tray, no dock icon
- **Google OAuth 2.0** — sign in with PKCE + client secret, loopback redirect
- **Task lists** — switch between Google Tasks lists via dropdown
- **Task management** — view, create, edit, delete, and complete tasks
- **Quick add** — inline text field for fast task creation
- **Due dates** — date picker in task detail view
- **Keychain storage** — OAuth tokens stored securely in macOS Keychain
- **Launch at login** — optional setting
- **23 unit tests** — models, keychain, date formatting

### Technical
- Swift 6, strict concurrency
- SwiftUI MenuBarExtra (.window style)
- macOS 14+ (Sonoma)
- No SPM dependencies — Apple frameworks only
