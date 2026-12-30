On #22 you suggested one issue per request, even if it only goes to the backlog. This one replaces copying and importing settings by hand: if you use TaskMenu on more than one device, you choose the text size, the menu bar count and the notes options on each one, and again after each change. Today that means several Macs. If the iPhone and iPad app (#57) happens, it could share the same settings.

## Proposal

**A Sync tab in Settings with one switch, off by default.** With it on, a few settings are the same on every device that has it on and is signed in to the same Google account.

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/nijaba/TaskMenu/1327c9b9e14c688b0627740854c9c285a9371b60/docs/issue-images/settings-sync/settings-dark.png"><img src="https://raw.githubusercontent.com/nijaba/TaskMenu/1327c9b9e14c688b0627740854c9c285a9371b60/docs/issue-images/settings-sync/settings-light.png" width="900" alt="Settings, new Sync tab, with the switch Sync settings between devices off, then on with the time of the last sync and a Delete Synced Settings button"></picture>

| Same on every device | Stays on each device |
| --- | --- |
| Show notes in the task list | Launch at login |
| Format notes as Markdown | Scheduled task notifications |
| Show in menu bar (Macs only) | Popover size, one or two lists |
| Text size (Macs only) | Which list is open, and its sorting |
| Reduce transparency (Macs only) | |
| Automatic update checks (direct download only) | |

**How:** a list named "TaskMenu settings" in the user's own Google Tasks. TaskMenu hides it everywhere it shows lists, widgets included. It needs no server, no new permission and no new package, and it works the same in the direct download, the App Store version and on systems other than Apple's.

The settings are in two tasks, "Settings for all devices" and "Settings for Macs". Their notes have one setting per line, so people can read and correct them:

```
Show notes in the task list: on
Format notes as Markdown: off
```

My fork already works this way, and the format would be the same.

## Details to handle

- **Joining:** the settings already in the list win. After that, each device sends only what was changed on it, so different settings changed on two devices are both kept.
- **A device new to TaskMenu** joins a list that already exists by itself. If there is none, it asks once whether to start one.
- **Lines it can't read,** or that a newer version wrote, stay as they are. Settings names the ones it can't read.
- **No connection:** changes wait until Google can be reached.
- **Turning it off** keeps the settings, here and in the list. Delete Synced Settings removes the list, unless someone added other tasks to it.
- **If the list is deleted in Google Tasks,** the sync turns itself off, and every device keeps its settings.
- The list never holds sign-ins, email addresses or tasks. The privacy policy needs a paragraph about it.

## What it costs

- **Google's own apps show the list,** because the Tasks API can't hide one. The text under the switch says so.
- **It is more code than one switch suggests:** reading and writing the lines, merging, and hiding the list. It stays in its own files, with tests.
- **A few more Google requests:** two per refresh while the sync is on, none while it is off.

## Questions

1. Are you fine with a list that Google's own apps show?
2. Are these the right settings?

I'm preparing a PR with tests, for the Mac app only. It builds on #62 and #58, and I'll hold it until you've answered.
