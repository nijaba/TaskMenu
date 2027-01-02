# Scripts

- `app_store_connect.py` shows, backs up and fills in the Mac App Store version draft, and attaches its build. It never submits for review (tests: `python3 scripts/test_app_store_connect.py`).
- `AppStoreExportOptions.plist` is the `xcodebuild -exportArchive` configuration that signs and uploads the Mac App Store archive. It fails on a reused build number instead of changing it.
- `export_direct_app.sh` exports the Developer ID app from an archive, which signs Sparkle's nested helpers. Ship this app, not the archived one.
- `extract_changelog.sh` extracts release notes for a version from `CHANGELOG.md`.
- `install_check.py` checks every install of the fork's own app on the Mac, iPhone, iPad and Ubuntu; see below (tests: `python3 scripts/test_install_check.py`).
- `install_developer_id_profiles.py` validates the app and widget profiles against the installed signing identity, team, bundle IDs, expiration, and shared capabilities; installs them and exports their UUIDs for manual signing in GitHub Actions.
- `make_dmg.sh` verifies the signed app and widget, packages the DMG, and notarizes it.
- `stage_appcast.sh` signs a published DMG and adds it to `docs/appcast.xml`; `--check-live` compares the live feed. Uses `generate_appcast.py` (tests: `python3 scripts/test_generate_appcast.py`) and `verify_update_signature.swift` (`--self-test`).
- `stamp_build_metadata.sh` records the checked-out commit in generated build metadata.
- `verify_app.sh` checks a signed app for its channel: everything an update needs in the direct download, none of it in the App Store build.
- `test_in_vm.sh` runs the Mac tests in a temporary virtual machine; see below.

## Checking an install

`scripts/install_check.py` is for the fork's own builds (the Mac app and its iPhone, iPad and Ubuntu versions), not for releases. It compares a build with the last version known to work, and stops on a different Google ID, app ID, shared storage or signing. It adds nothing to the app and prints no ID, team or address. It never asks: get the owner's yes before `install`.

```bash
python3 scripts/install_check.py settings mac ../Config.xcconfig     # once: the one file builds use
python3 scripts/install_check.py record mac                          # once: the installed version works
python3 scripts/install_check.py build mac --commit <commit> --out ~/Library/Caches/TaskMenu-build [--renewal]
python3 scripts/install_check.py check mac <TaskMenu.app> --commit <commit> [--renewal]
python3 scripts/install_check.py install mac <TaskMenu.app> [--restart-widget]
python3 scripts/install_check.py confirm mac --trash-old             # an hour later; exits with 3 when too early
```

- `ios` works the same: `record` needs the path of the installed build, `install` needs `--device`, and `confirm` needs `--seen` once the owner has seen the accounts on the device. Add `--installed <commit>` to `record` when the device has a newer version than the recorded build. One build serves the iPhone and the iPad.
- A settings file without a signing team gets it from the other Apple settings file already kept, if the last good version has the same team. So keep the one that has it first.
- An iPhone or iPad build has to be signed for every device of the last good version, or the missing one refuses it. After a new sign-in to Xcode, the team can have lost the devices: build once for each with `xcodebuild -destination id=<device> -allowProvisioningUpdates -allowProvisioningDeviceRegistration`, then make the build again with `build ios --renewal`.
- The app IDs of a build come from the kept settings file: `TASKMENU_IOS_BUNDLE_ID`, and `TASKMENU_MAC_BUNDLE_ID` if the Mac app needs another than `dev.nijaba.TaskMenu.dev`. `TASKMENU_MAC_APP` there names the installed Mac app, such as `~/Applications/TaskMenu.app`; without it, that is `~/Applications/TaskMenu Dev.app`. Its backups are in a folder beside it. Use one notes folder (`TASKMENU_INSTALLS`) per signing team. `install` refuses to replace an app that has another ID or team. After a move to another signing team, `settings` needs `--allow team`, and `check` an `--allow` for each thing that changed with it.
- `ubuntu` takes the unpacked package with its `Config.xcconfig`, and runs on the Ubuntu computer itself.
- `build --renewal` first moves the app's own signing profiles into the notes folder, because Xcode reuses them until they end. They go back if the build fails. A Mac build is also taken off macOS's list of apps, or its widget would take the installed one's place.
- `check` always stops on the placeholder Google ID. Another difference that the owner agreed to needs `--allow`, and an older version `--going-back`.
- `install` refuses a build without a passed check from the last 24 hours, or one that changed since. The app quits as if by its menu, so it can still ask about unsaved text, and then nothing is replaced. If the new version does not open, the previous one comes back.
- `confirm` counts the accounts Google renewed since the install: from the app's log on the Mac, from the dates of the stored sign-ins on Ubuntu. It then records the version as the last good one.
- Its notes are in `~/Library/Application Support/TaskMenu installs` on the Mac and `~/.local/state/taskmenu-installs` on Ubuntu: Google and signing values as hashes, and the settings files, which only the user can read.

## Mac tests in a virtual machine

`scripts/test_in_vm.sh` keeps the window tests off your screen. With no options it runs the whole Mac suite; any options go to `xcodebuild test-without-building`, such as `-only-testing:TaskMenuTests/AppStateTests`. It exits with 0 only if every test passed, and prints the folder with the logs and result bundles.

- It needs [Tart](https://tart.run) and a local macOS image with Xcode, which logs in by itself and has Tart's guest agent. The default is `hs2-golden`; set `TASKMENU_VM_IMAGE` for another. The image itself is never started or changed: each run uses a clone and deletes it at the end, also after a failure or Ctrl-C. A clone left by a run that was killed outright goes at the next run.
- The build happens on this Mac, unsigned and with the values of `Config.xcconfig.example`, so no real credentials reach the virtual machine. The tests that need a signed build or a real Google account are skipped, as in any unsigned run.
- One virtual machine runs at a time: the script waits up to 20 minutes for another one. It needs 15 GB of free disk space to start, and stops under 10 GB.
- The whole suite runs as two parts at once. A new test class that opens no window can be added to `windowless_classes` in the script to balance them; otherwise it runs with the window tests.
- The iOS tests stay in the simulator.
- Builds and results are in `~/Library/Caches/TaskMenu-vm`, which can be deleted when no run is going on. Results older than a week are deleted by the next run.

Signing certificates and provisioning profiles are supplied through repository secrets; do not commit them. The update signing key is only in the release Mac's login keychain.
