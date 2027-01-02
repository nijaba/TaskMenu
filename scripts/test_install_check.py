#!/usr/bin/env python3
"""Offline tests: python3 scripts/test_install_check.py

Nothing installed is touched: every folder is temporary, and the system's
tools are stand-ins that answer from the made-up apps.
"""

import contextlib
import datetime as dt
import io
import os
import plistlib
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import install_check as ic

GOOD = "123-good.apps.googleusercontent.com"
OTHER = "456-other.apps.googleusercontent.com"
PLACEHOLDER = "your-client-id.apps.googleusercontent.com"
REAL_RUN = ic.run


def scheme(client):
    return "com.googleusercontent.apps." + client[: -len(ic.GOOGLE_SUFFIX)]


class World(unittest.TestCase):
    """A home folder, a repository of three versions, and the tools."""

    def setUp(self):
        self.root = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.root)
        self.home = self.root / "home"
        (self.home / "Applications").mkdir(parents=True)
        (self.home / ".Trash").mkdir()
        self.repo = self.root / "repo"
        self.make_repository()
        self.running, self.calls, self.log, self.broken_signature = [], [], "", False
        self.quits, self.bad_versions, self.pid, self.device_fails = True, set(), 100, False
        self.app = self.home / "Applications/TaskMenu Dev.app"
        for name, value in {
            "HOME": self.home, "REPO": self.repo, "MAC_APP": self.app,
            "run": self.fake_run,
            "wait_until": lambda condition, seconds: bool(condition()),
        }.items():
            patcher = mock.patch.object(ic, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)
        environment = {
            "TASKMENU_INSTALLS": str(self.root / "state"), "TASKMENU_SETTLE": "0", "PREFIX": str(self.home / ".local"),
            "XDG_CONFIG_HOME": str(self.home / ".config"), "XDG_DATA_HOME": str(self.home / ".local/share"),
        }
        patcher = mock.patch.dict(os.environ, environment)
        patcher.start()
        self.addCleanup(patcher.stop)

    def make_repository(self):
        def git(*arguments):
            settings = ["-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"]
            command = ["git", *settings, "-C", str(self.repo), *arguments]
            return subprocess.run(command, check=True, capture_output=True, text=True).stdout.strip()

        self.repo.mkdir()
        git("init", "-q")
        (self.repo / "TaskMenu.xcodeproj").mkdir()
        (self.repo / "TaskMenu.xcodeproj/project.pbxproj").write_text(
            "A = dev.crazytan.TaskMenu;\nB = dev.crazytan.TaskMenu.Widget;\n"
        )
        git("add", ".")
        self.versions = []
        for number in range(3):
            git("commit", "-q", "--allow-empty", "-m", str(number))
            self.versions.append(git("rev-parse", "HEAD")[:7])
        git("update-ref", "refs/remotes/origin/integration", "HEAD")
        git("commit", "-q", "--allow-empty", "-m", "not merged")
        self.unmerged = git("rev-parse", "HEAD")[:7]

    def make_app(self, path, commit, client=GOOD, widget_client=None, days=5, flat=False, team="TEAM",
                 devices=("phone", "pad"), widget_devices=None, **info):
        path = Path(path)
        bundle_id = "dev.nijaba.TaskMenu.iOS" if flat else ic.MAC_ID
        widget = path / ("PlugIns/TaskMenuiOSWidget.appex" if flat else "Contents/PlugIns/TaskMenuWidget.appex")
        for bundle, name in ((path, bundle_id), (widget, bundle_id + ".Widget")):
            inside = bundle if flat else bundle / "Contents"
            programs = inside if flat else inside / "MacOS"
            programs.mkdir(parents=True)
            values = {
                "CFBundleIdentifier": name, "CFBundleExecutable": "TaskMenu", "GOOGLE_CLIENT_ID": client,
                "KEYCHAIN_ACCESS_GROUP": "TEAM.shared", "APP_GROUP_IDENTIFIER": "group.tasks",
            }
            if bundle == path:
                values.update({"GOOGLE_REDIRECT_SCHEME": scheme(client), "GITCommitHash": commit, **info})
                if not flat:
                    values.setdefault("CFBundleURLTypes", [{"CFBundleURLSchemes": [scheme(client)]}])
            elif widget_client:
                values["GOOGLE_CLIENT_ID"] = widget_client
            (inside / "Info.plist").write_bytes(plistlib.dumps(values))
            (programs / "TaskMenu").write_bytes(b"x" * 100 + ic.SIGN_IN_SERVICE.encode() + b"y")
            ends = dt.datetime.now(dt.timezone.utc).replace(tzinfo=None, microsecond=0) + dt.timedelta(days=days)
            signed_for = devices if bundle == path or widget_devices is None else widget_devices
            profile = {"ExpirationDate": ends, "team": team, "ProvisionedDevices": list(signed_for)}
            (inside / f"embedded.{'mobileprovision' if flat else 'provisionprofile'}").write_bytes(plistlib.dumps(profile))
        return path

    def fake_run(self, *command, check=True, timeout=120, **options):
        command = [str(part) for part in command]
        if command[0] in ("git", "tar", "ditto"):
            return REAL_RUN(*command, check=check, timeout=timeout, **options)
        self.calls.append(command)
        code, out, err = self.answer(command)
        if check and code:
            raise ic.Stop(f"{command[0]} failed")
        return subprocess.CompletedProcess(command, code, out, err)

    def answer(self, command):
        name, last = Path(command[0]).name, command[-1]
        if name == "codesign":
            if command[1] == "--verify":
                return int(self.broken_signature), "", ""
            if command[1] == "-dvv":
                profile = next(Path(last).rglob("embedded.*"))
                return 0, "", f"TeamIdentifier={plistlib.loads(profile.read_bytes())['team']}\n"
            granted = {
                "keychain-access-groups": ["TEAM.shared"], "com.apple.security.application-groups": ["group.tasks"],
            }
            return 0, plistlib.dumps(granted).decode(), ""
        if name == "security":
            return 0, Path(last).read_text(), ""
        if name == "ps":
            lines = [f"{pid} {start:%a %b %d %H:%M:%S %Y} {program}" for pid, start, program in self.running]
            return 0, "\n".join(lines), ""
        if name == "osascript":
            if self.quits:
                self.running = [entry for entry in self.running if "Widget" in entry[2]]
            return 0, "", ""
        if name == "open":
            commit = plistlib.loads((Path(last) / "Contents/Info.plist").read_bytes())["GITCommitHash"]
            if commit not in self.bad_versions:
                self.start(ic.mac_program(last))
            return 0, "", ""
        if name == "kill":
            self.running = [entry for entry in self.running if str(entry[0]) != last]
            return 0, "", ""
        if name == "log":
            return 0, self.log, ""
        if name == "lsregister":
            return 0, "", ""
        if name == "xcrun":
            return int(self.device_fails), "", ""
        raise AssertionError(f"Unexpected command: {command}")

    def start(self, program, minutes_ago=0):
        self.pid += 1
        self.running.append((self.pid, dt.datetime.now() - dt.timedelta(minutes=minutes_ago), str(program)))
        return self.pid

    def command(self, *arguments):
        """The code, and all that was printed."""
        text = io.StringIO()
        with contextlib.redirect_stdout(text), contextlib.redirect_stderr(text):
            code = ic.main([str(argument) for argument in arguments])
        self.printed = text.getvalue()
        return code

    def assertStops(self, reason, *arguments):
        self.assertEqual(self.command(*arguments), 1, self.printed)
        self.assertIn(reason, self.printed)


class MacTests(World):
    def setUp(self):
        super().setUp()
        self.make_app(self.app, self.versions[1])
        self.start(ic.mac_program(self.app), minutes_ago=60)
        self.assertEqual(self.command("record", "mac"), 0, self.printed)

    def new(self, commit=None, **options):
        path = self.root / f"build{len(list(self.root.iterdir()))}/TaskMenu.app"
        return self.make_app(path, commit or self.versions[2], **options)

    def check(self, path, *options, commit=None):
        return ("check", "mac", path, "--commit", commit or self.versions[2], *options)

    def installed(self):
        return ic.apple_facts(self.app, "mac")["commit"]

    def test_a_good_build_passes_and_nothing_private_is_printed_or_kept(self):
        self.assertEqual(self.command(*self.check(self.new())), 0, self.printed)
        kept = "".join(path.read_text() for path in (self.root / "state").iterdir())
        for private in (GOOD, scheme(GOOD), "TEAM", "group.tasks"):
            self.assertNotIn(private, self.printed + kept)

    def test_the_build_that_signed_everyone_out_is_refused(self):
        bad = self.new(client=PLACEHOLDER)
        self.assertStops("placeholder", *self.check(bad))
        self.assertStops("has not passed", "install", "mac", bad)
        self.assertEqual(self.installed(), self.versions[1])

    def test_the_placeholder_is_refused_even_when_allowed(self):
        self.assertStops("placeholder", *self.check(self.new(client=PLACEHOLDER), "--allow", "client", "--allow", "scheme"))

    def test_differences_from_the_last_good_version_stop_it(self):
        self.assertStops("The Google ID differs", *self.check(self.new(client=OTHER)))
        self.assertStops("signing team differs", *self.check(self.new(team="ELSE")))
        allowed = ("--allow", "client", "--allow", "scheme")
        self.assertEqual(self.command(*self.check(self.new(client=OTHER), *allowed)), 0, self.printed)

    def test_it_compares_with_the_last_good_version_not_a_bad_installed_one(self):
        shutil.rmtree(self.app)
        self.make_app(self.app, self.versions[1], client=PLACEHOLDER)
        self.assertEqual(self.command(*self.check(self.new())), 0, self.printed)
        self.assertStops("placeholder", "record", "mac")

    def test_problems_inside_a_build(self):
        self.assertStops("another Google ID", *self.check(self.new(widget_client=OTHER)))
        self.assertStops("return address does not belong", *self.check(self.new(GOOGLE_REDIRECT_SCHEME=scheme(OTHER))))
        self.assertStops("does not open Google", *self.check(self.new(CFBundleURLTypes=[])))
        self.assertStops("not signed for", *self.check(self.new(KEYCHAIN_ACCESS_GROUP="other")))
        self.broken_signature = True
        self.assertStops("signature", *self.check(self.new()))

    def test_versions(self):
        self.assertStops("not " + self.versions[2], *self.check(self.new(self.versions[1])))
        self.assertStops("not merged", *self.check(self.new(self.unmerged), commit=self.unmerged))
        old = self.new(self.versions[0])
        self.assertStops("lacks changes", *self.check(old, commit=self.versions[0]))
        self.assertEqual(self.command(*self.check(old, "--going-back", commit=self.versions[0])), 0, self.printed)

    def test_signing_dates(self):
        self.assertStops("too soon", *self.check(self.new(days=0.5)))
        self.assertStops("gains no time", *self.check(self.new(days=5), "--renewal"))
        self.assertEqual(self.command(*self.check(self.new(days=7), "--renewal")), 0, self.printed)

    def test_a_build_changed_after_its_check_is_not_installed(self):
        build = self.new()
        self.command(*self.check(build))
        (build / "Contents/extra").write_text("x")
        self.assertStops("changed since", "install", "mac", build)

    def test_an_old_check_does_not_count(self):
        build = self.new()
        self.command(*self.check(build))
        later = ic.now() + dt.timedelta(hours=25)
        with mock.patch.object(ic, "now", lambda: later):
            self.assertStops("more than a day", "install", "mac", build)

    def test_install_keeps_the_previous_version(self):
        build = self.new()
        self.command(*self.check(build))
        self.assertEqual(self.command("install", "mac", build), 0, self.printed)
        self.assertEqual(self.installed(), self.versions[2])
        names = [path.name for path in ic.mac_backups().iterdir()]
        self.assertEqual(names, [f"TaskMenu Dev {self.versions[1]}.app"])
        self.assertTrue(ic.processes(ic.mac_program(self.app)))

    def test_the_app_to_replace_comes_from_the_settings(self):
        other = self.make_app(self.home / "Applications/TaskMenu.app", self.versions[1], team="NEW")
        build = self.new(team="NEW")
        self.command("record", "mac", other)
        self.command(*self.check(build))
        self.assertStops("another app than TaskMenu Dev", "install", "mac", build)
        (self.root / "state/mac.xcconfig").write_text("TASKMENU_MAC_APP = ~/Applications/TaskMenu.app\n")
        self.assertEqual(self.command("install", "mac", build), 0, self.printed)
        self.assertEqual(ic.apple_facts(other, "mac")["commit"], self.versions[2])
        self.assertEqual(self.installed(), self.versions[1])
        backups = self.home / "Applications/TaskMenu backups"
        self.assertEqual([path.name for path in backups.iterdir()], [f"TaskMenu {self.versions[1]}.app"])
        self.assertFalse((self.home / "Applications/TaskMenu Dev backups").exists())

    def test_an_app_that_does_not_quit_is_left_alone(self):
        build = self.new()
        self.command(*self.check(build))
        self.quits = False
        self.assertStops("Nothing was replaced", "install", "mac", build)
        self.assertEqual(self.installed(), self.versions[1])
        self.assertEqual(list(ic.mac_backups().iterdir()), [])

    def test_a_version_that_does_not_open_gives_way_to_the_previous_one(self):
        build = self.new()
        self.command(*self.check(build))
        self.bad_versions = {self.versions[2]}
        self.assertStops("is back and open", "install", "mac", build)
        self.assertEqual(self.installed(), self.versions[1])
        self.assertTrue(ic.processes(ic.mac_program(self.app)))

    def test_the_old_widget_is_stopped_only_when_told_to(self):
        widget = self.app / "Contents/PlugIns/TaskMenuWidget.appex/Contents/MacOS/TaskMenuWidget"
        old = self.start(widget, minutes_ago=5)
        for options, left in (((), True), (("--restart-widget",), False)):
            build = self.new()
            self.command(*self.check(build))
            self.assertEqual(self.command("install", "mac", build, *options), 0, self.printed)
            self.assertEqual(old in [entry[0] for entry in self.running], left)

    def test_confirm_needs_every_account_then_records_and_cleans_up(self):
        older = self.make_app(ic.mac_backups() / f"TaskMenu Dev {self.versions[0]}.app", self.versions[0])
        build = self.new()
        self.command(*self.check(build))
        self.command("install", "mac", build)
        line = "12:00 TaskMenu[1] [x:Auth] Google renewed sign-in {}\n"
        self.log = line.format("aaaaaa") + line.format("bbbbbb") + line.format("bbbbbb")
        self.assertEqual(self.command("confirm", "mac"), 3)
        self.assertEqual(ic.load("mac.json")["commit"], self.versions[1])
        self.log += line.format("cccccc")
        self.assertEqual(self.command("confirm", "mac", "--trash-old"), 0, self.printed)
        self.assertEqual(ic.load("mac.json")["commit"], self.versions[2])
        self.assertFalse(older.exists())
        self.assertEqual([path.name for path in ic.mac_backups().iterdir()], [f"TaskMenu Dev {self.versions[1]}.app"])
        self.assertEqual(len(list((self.home / ".Trash").iterdir())), 1)

    def test_confirm_reports_a_refusal(self):
        build = self.new()
        self.command(*self.check(build))
        self.command("install", "mac", build)
        self.log = "x Google refused to renew sign-in aaaaaa: invalid_grant\n"
        self.assertStops("refused to renew 1", "confirm", "mac")
        self.log = "x Google does not recognize this copy of the app; kept sign-in aaaaaa\n"
        self.assertStops("does not recognize", "confirm", "mac")

    def test_only_a_complete_settings_file_is_kept(self):
        source = self.root / "Config.xcconfig"
        for client, team, reason in (
            (PLACEHOLDER, "TEAM", "placeholder"), (OTHER, "TEAM", "Google ID differs"),
            (GOOD, "", "team is missing"), (GOOD, "ELSE", "team differs"),
        ):
            source.write_text(f"GOOGLE_CLIENT_ID = {client}\nGOOGLE_REDIRECT_SCHEME = {scheme(client)}\nDEVELOPMENT_TEAM = {team}\n")
            self.assertStops(reason, "settings", "mac", source)
        source.write_text(f"GOOGLE_CLIENT_ID = {GOOD} // x\nGOOGLE_REDIRECT_SCHEME = {scheme(GOOD)}\nDEVELOPMENT_TEAM = TEAM\n")
        self.assertEqual(self.command("settings", "mac", source), 0, self.printed)
        kept = self.root / "state/mac.xcconfig"
        self.assertEqual(kept.stat().st_mode & 0o777, 0o600)
        self.assertEqual(ic.parse_settings(kept)["DEVELOPMENT_TEAM"], "TEAM")
        before = kept.read_text()
        source.write_text(before.replace(GOOD, PLACEHOLDER))
        self.assertStops("placeholder", "settings", "mac", source)
        self.assertEqual(kept.read_text(), before)

    def test_the_app_ids_come_from_the_settings_and_the_installed_app(self):
        (self.root / "state/mac.xcconfig").write_text("DEVELOPMENT_TEAM = NEW\nTASKMENU_MAC_BUNDLE_ID = com.example.Mine\n")
        projects = []

        def run_build(command, source, log):
            projects.append((source / "TaskMenu.xcodeproj/project.pbxproj").read_text())
            return 1

        with mock.patch.object(ic, "run_build", run_build):
            self.command("build", "mac", "--commit", self.versions[2], "--out", self.root / "out")
        self.assertEqual(projects, ["A = com.example.Mine;\nB = com.example.Mine.Widget;\n"])
        plist = self.app / "Contents/Info.plist"
        plist.write_bytes(plist.read_bytes().replace(ic.MAC_ID.encode(), b"com.example.Installed"))
        ic.quit_mac_app()
        ic.mac_renewals(ic.now())
        for call in self.calls[-3:]:
            if call[0] != "ps":
                self.assertIn('"com.example.Installed"', " ".join(call))

    def test_build(self):
        state, folder = self.root / "state", self.home / "profiles"
        folder.mkdir()
        for name in (ic.MAC_ID, ic.MAC_ID + ".Widget", "com.example.Other"):
            profile = {"Entitlements": {"com.apple.application-identifier": "TEAM." + name}}
            (folder / f"{name}.provisionprofile").write_bytes(plistlib.dumps(profile))
        names = sorted(path.name for path in folder.iterdir())
        (state / "mac.xcconfig").write_text("DEVELOPMENT_TEAM = TEAM\n")
        seen = []

        def built(status):
            def run_build(command, source, log):
                project = (source / "TaskMenu.xcodeproj/project.pbxproj").read_text()
                self.assertEqual(project, f"A = {ic.MAC_ID};\nB = {ic.MAC_ID}.Widget;\n")
                self.assertIn(f"GIT_COMMIT_HASH={self.versions[2]}", command)
                seen.append(len(list(folder.iterdir())))
                self.make_app(source.parent / "dd/Build/Products/Release/TaskMenu.app", self.versions[2])
                return status
            return run_build

        def build(out, status, *options):
            with mock.patch.object(ic, "PROFILES", [folder]), mock.patch.object(ic, "run_build", built(status)):
                return self.command("build", "mac", "--commit", self.versions[2], "--out", self.root / out, *options)

        self.assertEqual(build("plain", 0), 0, self.printed)
        self.assertTrue([call for call in self.calls if "lsregister" in call[0]])
        self.assertEqual(build("failed", 1, "--renewal"), 1)
        for out in ("plain", "failed"):
            self.assertFalse((self.root / out / "source/Config.xcconfig").exists())
        self.assertEqual(sorted(path.name for path in folder.iterdir()), names)
        self.assertEqual(build("renewed", 0, "--renewal"), 0, self.printed)
        self.assertEqual([path.name for path in folder.iterdir()], ["com.example.Other.provisionprofile"])
        self.assertEqual(seen, [3, 1, 1])

    def test_another_team_needs_a_yes(self):
        source = self.root / "Config.xcconfig"
        source.write_text(f"GOOGLE_CLIENT_ID = {GOOD}\nGOOGLE_REDIRECT_SCHEME = {scheme(GOOD)}\nDEVELOPMENT_TEAM = NEW\n")
        self.assertStops("team differs", "settings", "mac", source)
        self.assertEqual(self.command("settings", "mac", source, "--allow", "team"), 0, self.printed)

    def test_a_missing_team_comes_from_the_other_settings_file_if_it_is_the_right_one(self):
        source, other = self.root / "Config.xcconfig", self.root / "state/ios.xcconfig"
        source.write_text(f"GOOGLE_CLIENT_ID = {GOOD}\nGOOGLE_REDIRECT_SCHEME = {scheme(GOOD)}\nDEVELOPMENT_TEAM = YOUR_TEAM\n")
        other.write_text("DEVELOPMENT_TEAM = ELSE\n")
        self.assertStops("team differs", "settings", "mac", source)
        other.write_text("DEVELOPMENT_TEAM = TEAM\n")
        self.assertEqual(self.command("settings", "mac", source), 0, self.printed)
        self.assertEqual(ic.parse_settings(self.root / "state/mac.xcconfig")["DEVELOPMENT_TEAM"], "TEAM")
        self.assertIn("YOUR_TEAM", source.read_text())


class PhoneTests(World):
    def test_a_build_reaches_a_device_only_after_its_check(self):
        old = self.make_app(self.root / "old/TaskMenu.app", self.versions[1], flat=True)
        new = self.make_app(self.root / "new/TaskMenu.app", self.versions[2], flat=True, days=7)
        self.assertEqual(self.command("record", "ios", old), 0, self.printed)
        self.assertStops("has not passed", "install", "ios", new, "--device", "phone")
        self.assertEqual(self.command("check", "ios", new, "--commit", self.versions[2], "--renewal"), 0, self.printed)
        self.device_fails = True
        self.assertStops("unchanged", "install", "ios", new, "--device", "phone")
        self.device_fails = False
        self.assertEqual(self.command("install", "ios", new, "--device", "phone"), 0, self.printed)
        # The iPad gets the same build, which then gains no time over the iPhone's.
        self.assertEqual(self.command("install", "ios", new, "--device", "pad"), 0, self.printed)
        self.assertFalse([call for call in self.calls if "uninstall" in call])
        self.assertStops("have the person open", "confirm", "ios")
        self.assertEqual(self.command("confirm", "ios", "--seen"), 0, self.printed)
        self.assertEqual(ic.load("ios.json")["commit"], self.versions[2])


    def test_a_build_has_to_be_signed_for_every_device(self):
        number = iter(range(100))

        def check(*options, **signing):
            new = self.make_app(self.root / f"{next(number)}/TaskMenu.app", self.versions[2], flat=True, **signing)
            return ("check", "ios", new, "--commit", self.versions[2], *options)

        old = self.make_app(self.root / "old/TaskMenu.app", self.versions[1], flat=True)
        self.command("record", "ios", old)
        self.assertNotIn("phone", (self.root / "state/ios.json").read_text())
        self.assertStops("2 of the 2 devices", *check(devices=("mac",)))
        self.assertStops("1 of the 2 devices", *check(widget_devices=("phone",)))
        self.assertEqual(self.command(*check(devices=("phone", "pad", "mac"))), 0, self.printed)
        self.assertEqual(self.command(*check("--allow", "devices", devices=("phone",))), 0, self.printed)
        # A record from before devices were compared.
        good = ic.load("ios.json")
        del good["devices"]
        ic.save("ios.json", good)
        self.assertStops("run `record ios` again", *check())

    def test_the_build_kept_is_the_one_installed(self):
        old = self.make_app(self.root / "old/TaskMenu.app", self.versions[1], flat=True)
        self.command("record", "ios", old)
        kept = self.root / f"state/ios-builds/{self.versions[2]}.app"
        builds = [self.make_app(self.root / f"{days}/TaskMenu.app", self.versions[2], flat=True, days=days) for days in (5, 6, 7)]
        for number, build in enumerate(builds):
            self.command("check", "ios", build, "--commit", self.versions[2])
            self.device_fails = number == 2
            self.assertEqual(self.command("install", "ios", build, "--device", "phone"), int(self.device_fails), self.printed)
            self.assertEqual(ic.tree_hash(kept), ic.tree_hash(builds[min(number, 1)]))
            self.assertEqual(list(kept.parent.iterdir()), [kept])

    def test_the_version_on_the_device_can_be_newer_than_the_recorded_build(self):
        old = self.make_app(self.root / "old/TaskMenu.app", self.versions[0], flat=True)
        self.command("record", "ios", old)
        self.assertEqual(self.command("record", "ios", old, "--installed", self.versions[2]), 0, self.printed)
        between = self.make_app(self.root / "new/TaskMenu.app", self.versions[1], flat=True)
        self.assertStops("lacks changes", "check", "ios", between, "--commit", self.versions[1])


class UbuntuTests(World):
    def setUp(self):
        super().setUp()
        self.up, self.broken_install, self.no_menu, self.secrets = True, False, False, {}
        self.make_package(self.home / "old", self.versions[1])
        self.put_in_place(self.home / "old")
        self.assertEqual(self.command("record", "ubuntu"), 0, self.printed)

    def make_package(self, path, commit, client=GOOD):
        (path / "panel").mkdir(parents=True)
        (path / "taskmenu").write_bytes(commit.encode() + ic.SIGN_IN_SERVICE.encode())
        (path / "version").write_text(f"VERSION = 1\nCOMMIT = {commit}\n")
        (path / "Config.xcconfig").write_text(f"GOOGLE_CLIENT_ID = {client}\nGOOGLE_REDIRECT_SCHEME = {scheme(client)}\n")
        for name in ("install.sh", "install-panel.sh"):
            (path / name).write_text("")
        for name in ("extension.js", "metadata.json", "stylesheet.css"):
            (path / "panel" / name).write_text(commit)
        return path

    def put_in_place(self, package):
        for name, target in ic.ubuntu_parts().items():
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(package / name, target)
        shutil.copytree(package / "panel", ic.panel_folder(), dirs_exist_ok=True)

    def answer(self, command):
        name = command[0]
        if name == "ldd":
            return 0, "", ""
        if name == "pgrep":
            return 0 if self.up else 1, "", ""
        if name == "bash":
            self.put_in_place(Path(command[1]).parent)
            return int(self.broken_install), "", ""
        if name == "systemd-run":
            self.up = True
            return 0, "", ""
        if name == "gdbus":
            method, *arguments = command[command.index("--method") + 1:]
            # As the real one: a number below zero is an option, unless after "--".
            if arguments[0] != "--" and any(argument.startswith("-") for argument in arguments):
                return 1, "", "Unknown option"
            if self.no_menu:
                return 1, "", "No such object"
            arguments.remove("--")
            if method.endswith("GetLayout"):
                return 0, "(uint32 1, (0, {'children-display': <'submenu'>}, [<(3, {'type': <'separator'>}, @av [])>, " \
                          "<(4, {'label': <'Quit TaskMenu'>}, @av [])>]))", ""
            if method.endswith("dbusmenu.Event"):
                self.assertEqual(arguments[0], "4")
                self.up = not self.quits
                return 0, "()", ""
            if method.endswith("SearchItems"):
                paths = ", ".join(f"'/org/freedesktop/secrets/collection/login/{key}'" for key in self.secrets)
                return 0, f"([objectpath {paths}], @ao [])", ""
            account, modified = self.secrets[Path(command[command.index("--object-path") + 1]).name]
            return 0, f"(<{{'account': '{account}', 'service': 's'}}>,)" if command[-1] == "Attributes" else f"(<uint64 {int(modified)}>,)", ""
        return super().answer(command)

    def check(self, package):
        return self.command("check", "ubuntu", package, "--commit", self.versions[2])

    def test_install_and_confirm(self):
        new = self.make_package(self.home / "new", self.versions[2])
        self.assertEqual(self.check(new), 0, self.printed)
        self.assertEqual(self.command("install", "ubuntu", new), 0, self.printed)
        self.assertIn("log out", self.printed)
        self.assertEqual(ic.facts_of("ubuntu")["commit"], self.versions[2])
        later, before = ic.now().timestamp() + 60, ic.now().timestamp() - 600
        for number, owner in enumerate("abc"):
            self.secrets[f"r{number}"] = (f"refresh_token.{owner}", before)
            self.secrets[f"t{number}"] = (f"access_token.{owner}", later if owner != "c" else before)
        self.assertEqual(self.command("confirm", "ubuntu"), 3, self.printed)
        self.secrets["t2"] = ("access_token.c", later)
        self.assertEqual(self.command("confirm", "ubuntu"), 0, self.printed)
        del self.secrets["r1"]
        self.assertStops("Only 2 of 3", "confirm", "ubuntu")

    def test_the_settings_the_app_reads_are_the_ones_compared(self):
        ic.ubuntu_settings().write_text("GOOGLE_CLIENT_ID = bad\n")
        own = self.home / ".config/taskmenu/Config.xcconfig"
        own.parent.mkdir(parents=True)
        own.write_text(f"GOOGLE_CLIENT_ID = {GOOD}\nGOOGLE_REDIRECT_SCHEME = {scheme(GOOD)}\n")
        self.assertEqual(self.command("record", "ubuntu"), 0, self.printed)
        bad = self.make_package(self.home / "bad", self.versions[2], client=OTHER)
        self.assertEqual(self.check(bad), 1)
        self.assertIn("Google ID differs", self.printed)
        (bad / "Config.xcconfig").unlink()
        self.assertEqual(self.check(bad), 1)
        self.assertIn("Missing: Config.xcconfig", self.printed)

    def test_a_failed_install_brings_the_previous_version_back(self):
        new = self.make_package(self.home / "new", self.versions[2])
        self.check(new)
        self.broken_install = True
        self.assertStops("is back and open", "install", "ubuntu", new)
        self.assertEqual(ic.facts_of("ubuntu")["commit"], self.versions[1])
        self.assertEqual((ic.panel_folder() / "extension.js").read_text(), self.versions[1])

    def test_the_previous_version_comes_back_even_when_the_new_one_cannot_be_quit(self):
        new = self.make_package(self.home / "new", self.versions[2])
        self.check(new)

        def opens_without_a_menu():
            self.up = self.no_menu = True
            raise ic.Stop("It opened wrong.")

        with mock.patch.object(ic, "open_ubuntu_app", opens_without_a_menu):
            self.assertStops("is back, but the new one is still running", "install", "ubuntu", new)
        self.assertEqual(ic.facts_of("ubuntu")["commit"], self.versions[1])

    def test_an_app_without_a_menu_is_left_alone(self):
        new = self.make_package(self.home / "new", self.versions[2])
        self.check(new)
        self.no_menu = True
        self.assertStops("Nothing was replaced", "install", "ubuntu", new)
        self.assertEqual(ic.facts_of("ubuntu")["commit"], self.versions[1])

    def test_an_app_with_a_question_open_is_left_alone(self):
        new = self.make_package(self.home / "new", self.versions[2])
        self.check(new)
        self.quits = False
        self.assertStops("Nothing was replaced", "install", "ubuntu", new)
        self.assertEqual(ic.facts_of("ubuntu")["commit"], self.versions[1])


class HelperTests(unittest.TestCase):
    def test_text_across_two_blocks_is_found(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "program"
            path.write_bytes(b"x" * ((1 << 20) - 5) + b"needle-in-two" + b"x" * 10)
            self.assertTrue(ic.contains(path, "needle-in-two"))
            self.assertFalse(ic.contains(path, "nothing"))

    def test_runs_in_the_same_second_get_a_folder_each(self):
        with tempfile.TemporaryDirectory() as folder:
            look, stale = ic.free_name, []

            def looked_too_early(parent, name):
                # The other run makes the folder right after this one looked.
                path = look(parent, name)
                if not stale:
                    stale.append(path)
                    path.mkdir()
                return path

            with mock.patch.object(ic, "free_name", looked_too_early):
                made = ic.new_folder(Path(folder), "old-profiles")
            self.assertNotEqual(made, stale[0])
            self.assertEqual(len(list(Path(folder).iterdir())), 2)

    def test_the_tree_notices_program_bits_and_links(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "program"
            path.write_text("x")
            seen = {ic.tree_hash(folder)}
            path.chmod(0o755)
            seen.add(ic.tree_hash(folder))
            (Path(folder) / "link").symlink_to("program")
            seen.add(ic.tree_hash(folder))
            self.assertEqual(len(seen), 3)


if __name__ == "__main__":
    unittest.main()
