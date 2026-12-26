# Scripts

- `extract_changelog.sh` extracts release notes for a version from `CHANGELOG.md`.
- `install_developer_id_profiles.py` validates the app and widget profiles against the installed signing identity, team, bundle IDs, expiration, and shared capabilities; installs them and exports their UUIDs for manual signing in GitHub Actions.
- `make_dmg.sh` verifies the signed app and widget, packages the DMG, and notarizes it.
- `stamp_build_metadata.sh` records the checked-out commit in generated build metadata.
- `test_in_vm.sh` runs the Mac tests in a temporary virtual machine; see below.
- `package_preview.sh` builds the demo-only preview apps (Mac, and iPhone for the Simulator) into `scratch/preview/`, signed ad hoc and without Google values; needs `Config.xcconfig` to be a copy of the example.

## Mac tests in a virtual machine

`scripts/test_in_vm.sh` keeps the window tests off your screen. With no options it runs the whole Mac suite; any options go to `xcodebuild test-without-building`, such as `-only-testing:TaskMenuTests/AppStateTests`. It exits with 0 only if every test passed, and prints the folder with the logs and result bundles.

- It needs [Tart](https://tart.run) and a local macOS image with Xcode, which logs in by itself and has Tart's guest agent. The default is `hs2-golden`; set `TASKMENU_VM_IMAGE` for another. The image itself is never started or changed: each run uses a clone and deletes it at the end, also after a failure or Ctrl-C. A clone left by a run that was killed outright goes at the next run.
- The build happens on this Mac, unsigned and with the values of `Config.xcconfig.example`, so no real credentials reach the virtual machine. The tests that need a signed build or a real Google account are skipped, as in any unsigned run.
- One virtual machine runs at a time: the script waits up to 20 minutes for another one. It needs 15 GB of free disk space to start, and stops under 10 GB.
- The whole suite runs as two parts at once. A new test class that opens no window can be added to `windowless_classes` in the script to balance them; otherwise it runs with the window tests.
- The iOS tests stay in the simulator.
- Builds and results are in `~/Library/Caches/TaskMenu-vm`, which can be deleted when no run is going on. Results older than a week are deleted by the next run.

Signing certificates and provisioning profiles are supplied through repository secrets; do not commit them.
