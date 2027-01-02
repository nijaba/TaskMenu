# AGENTS.md

TaskMenu for Linux: Swift 6.3, GTK 4 and libadwaita. Read `README.md` first; it has the file map.

- `Apple/` is another repository at a fixed commit. Don't edit it here: shared code changes go there, then `scripts/move-apple.sh` moves the commit.
- Shared code calls Apple frameworks; `Shims/` has stand-ins for what it uses.
- Keep the app's behavior, menus and words the same as on the Mac.
- Nothing a person typed is dropped without asking.
- Where an account's name shows, its icon shows too.
- Never commit `Config.xcconfig` or any Google client value.
- Sign-ins live in the desktop's password store only, never in a file.
- Network access: Google sign-in, Google Tasks and the check for a newer version. Nothing else without an explicit choice of the user.
- The app must build without a network from `packaging/source-archive.sh`.
- Run `TASKMENU_CONFIG=test-config.txt swift test` before committing, and update `CHANGELOG.md` and `README.md`.
