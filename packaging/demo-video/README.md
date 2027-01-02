# Recording TaskMenu in a hidden desktop

Runs GNOME without a screen, apart from your own desktop, and records only that one.

1. `setsid bash desk.sh <folder> <taskmenu .deb> &` starts it, 1600x900 (`MON=` changes the size).
2. In another shell, `. env.sh <folder>` and start programs; they open there.
   `../try-package.sh` runs the app, and `BROWSER_COMMAND` names the browser for Google's page.
3. `python3` with `ctl.py`: `start()` first, then `move`, `click`, `typ`, `key`, `cap` (caption),
   `wins`, `place`, `front`, `shot`, `rec` and `stop`.

A click on a window in the background may only bring it to the front.
