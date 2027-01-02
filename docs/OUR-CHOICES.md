# What this version does its own way

This fork follows crazytan/TaskMenu and keeps its own behaviour where the two
differ. At each catch-up, go through this list: nothing on it changes without
its owner's yes. A new difference is added here once it is decided.

Rules for a catch-up:

- This version's behaviour wins. Anything a user would notice, new features
  too, is a numbered question whose default is "keep".
- Plain bug fixes come in, and are listed.
- No test of this version is changed or removed just to pass.

## Everywhere

- Anything that would drop typed text asks first. × saves, Escape drops after a confirmation.
- Where an account's name shows, its icon shows too, when several accounts are signed in.
- The account is named beside a list only when two lists share a name. The list's name is beside the task's title, not under it.
- Settings are shared between devices through a hidden Google Tasks list, never through iCloud or another Apple-only service.
- Saved views can come from that list. The four fixed views are Today, Scheduled, All and Completed. In Completed, 200 tasks show at a time, with Show Older.
- No date under a heading that is a single day.
- No import or export of settings.
- When Google refuses the app itself (`invalid_client`), sign-ins and unsent changes stay. crazytan's version signs out. Only a sign-in withdrawn at Google ends at once.
- The Support window and the thank-you card have no App Store tips. The card shows only in a pane with room for it, and only where tips may be asked for: not in App Store builds, nor on iPhone and iPad.

## Mac

- There is no separate window. A pinned popover takes its place, and the keyboard shortcut opens and closes it. A setting, off at first, keeps what the shortcut opens open until it is closed on purpose, without touching the pin. (Since 2 January 2027 as in crazytan's version; before, the shortcut pinned it.)
- The shortcut is ⌥⇧⌘T at first. Shortcuts already stored stay valid.
- The popover can show several panes. When it gets small, the editor hides first, then the lists, never the one used last. The smallest size is 320 × 480.
- The "…" menu is the same in every pane. Editing or deleting a view is in the list picker. Commands for several selected tasks are only in the bar and the right-click menu.
- Deleting always asks, also from the right-click menu.
- Space ticks the selected tasks. Held down, it counts once.
- Text size goes from 80 to 200 %.
- The lists on screen are checked every minute while the popover is open.
- Back from two lists to one, an open editor is saved and closed.

## iPhone and iPad

- Return in an existing row saves and closes; in a new row it starts another task.
- New tasks and subtasks go last.
- One list at a time, also on iPad. There a task's details take the place of the list, and Back saves. (Since 2 January 2027 as in crazytan's version; before, they were a popover beside the row, and two lists could be shown.)
- Views cannot be made, edited or deleted here; those from the shared settings are listed below the four.
- Coming back to the app fetches every list.

## Widgets

- Text size is Small, Medium, Large or Extra Large; on iPhone and iPad it follows the device unless it is set.
- There is an Extra Large size, which can show two lists, and the Show menu has Today, Scheduled, All and the lists.

## Ubuntu

- There is a GNOME version, built from the same shared code. A shared file must keep building there.
- The app keeps its own IDs, its own Google sign-in and its own privacy page.

## Kept at the catch-up of January 2027

crazytan's version, up to f07203d, does these differently. All ten were asked
about on 2 January 2027, and this version stays as it is:

1. Mac: a "…" menu with only Settings, Support and Quit.
2. Mac: a view's lists, and a pinned popover not in use, checked every 5 minutes instead of every minute, and nothing while the screen is off.
3. iPhone and iPad: coming back fetches only the list on screen and lists older than 5 minutes.
4. Mac: opening the list picker fetches counts older than 5 minutes again, not only missing ones.
5. Mac: the hidden list's editor stays open when going from two lists to one.
6. A message names an account that can't be reached.
7. Signing in again preselects that account on Google's page.
8. A widget never set up keeps the last list while a view is open, instead of showing the first list.
9. Mac: no shortcut at first, and a shortcut needs ⌘ or ⌃.
10. A view is redrawn once per refresh, not as each list arrives.
