#!/usr/bin/env python3
"""Checks around every install of the fork's own app: Mac, iPhone/iPad, Ubuntu.

  settings <mac|ios> FILE     keep FILE as the one settings file builds use
  build    <mac|ios>          build a commit of origin/integration, signed
  record   <platform>         remember a version known to work
  check    <platform>         compare a build with the last good version
  install  <platform>         back up, quit, replace, open; go back if it fails
  confirm  <platform>         has Google renewed every sign-in since?

`check` and `confirm` change no app. `install` refuses a build that has no
passed check, and never asks on its own: get the person's yes first. Prints no
Google ID, team or address, and reads no sign-in. See scripts/README.md.
"""

import argparse
import datetime as dt
import hashlib
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HOME = Path.home()
IS_MAC = sys.platform == "darwin"
REPO = Path(__file__).resolve().parent.parent
# Unless the kept settings file has a TASKMENU_MAC_APP.
MAC_APP = HOME / "Applications/TaskMenu Dev.app"
# Of Mac builds, unless the settings file has a TASKMENU_MAC_BUNDLE_ID.
MAC_ID = "dev.nijaba.TaskMenu.dev"
UBUNTU_ID = "dev.nijaba.TaskMenu"
PANEL_ID = "taskmenu-panel@nijaba.dev"
SIGN_IN_SERVICE = "dev.crazytan.TaskMenu.oauth"
GOOGLE_SUFFIX = ".apps.googleusercontent.com"
# Shorter than this, a build is not worth installing.
MINIMUM_SIGNING = dt.timedelta(days=1)
# Of Xcode 16 and later, then of earlier ones.
PROFILES = [
    HOME / "Library/Developer/Xcode/UserData/Provisioning Profiles",
    HOME / "Library/MobileDevice/Provisioning Profiles",
]
LAUNCH_SERVICES = (
    "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
)
CHECK_LASTS = dt.timedelta(hours=24)
WORDS = {
    "client": "Google ID", "scheme": "Google return address", "app_id": "app ID", "widget_id": "widget ID",
    "keychain": "shared sign-in storage", "group": "shared task storage", "team": "signing team",
    "storage": "sign-in name",
}


class Stop(Exception):
    """A reason not to go on, in words for the person."""


def state_folder():
    default = HOME / ("Library/Application Support/TaskMenu installs" if IS_MAC else ".local/state/taskmenu-installs")
    folder = Path(os.environ.get("TASKMENU_INSTALLS", default))
    folder.mkdir(parents=True, exist_ok=True)
    return folder


def run(*command, check=True, timeout=120, **options):
    try:
        result = subprocess.run(
            [str(part) for part in command], capture_output=True, text=True, timeout=timeout,
            env={**os.environ, "LC_ALL": "C"}, **options
        )
    except subprocess.TimeoutExpired:
        raise Stop(f"{Path(str(command[0])).name} did not answer.")
    if check and result.returncode != 0:
        # The command's own words can hold addresses: name only the tool.
        raise Stop(f"{Path(str(command[0])).name} failed with code {result.returncode}.")
    return result


def load(name):
    try:
        return json.loads((state_folder() / name).read_text())
    except FileNotFoundError:
        return None


def save(name, value):
    path = state_folder() / name
    temporary = path.with_suffix(".new")
    temporary.write_text(json.dumps(value, indent=2, sort_keys=True) + "\n")
    temporary.replace(path)


def secretless(value):
    """Enough to compare a value, not to read it back from a file or a log."""
    return hashlib.sha256(value.encode()).hexdigest()[:16] if value else ""


def tree_hash(root):
    """Changes with any file, link or program bit under `root`."""
    digest = hashlib.sha256()
    root = Path(root)
    for path in sorted(root.rglob("*")):
        name = str(path.relative_to(root)).encode()
        if path.is_symlink():
            digest.update(b"L" + name + b"\0" + os.readlink(path).encode() + b"\0")
        elif path.is_file():
            program = b"X" if path.stat().st_mode & 0o111 else b"F"
            content = hashlib.sha256()
            with open(path, "rb") as file:
                for block in iter(lambda: file.read(1 << 20), b""):
                    content.update(block)
            digest.update(program + name + b"\0" + content.digest())
    return digest.hexdigest()


def now():
    return dt.datetime.now(dt.timezone.utc)


def local(moment):
    return moment.astimezone().strftime("%a %d %b %Y %H:%M")


# Settings files


def parse_settings(path):
    values = {}
    for line in Path(path).read_text().splitlines():
        code = line.split("//")[0]
        if "=" in code:
            key, value = code.split("=", 1)
            values[key.strip()] = value.strip()
    return values


def mac_app():
    """The app that installs replace."""
    kept = state_folder() / "mac.xcconfig"
    place = parse_settings(kept).get("TASKMENU_MAC_APP") if kept.exists() else None
    return Path(place.replace("~", str(HOME), 1)) if place else MAC_APP


def mac_backups():
    return mac_app().parent / f"{mac_app().stem} backups"


def google_problems(client, scheme):
    """What is wrong with a Google ID and return address by themselves."""
    problems = []
    if not client or "your-client-id" in client or "$(" in client or not client.endswith(GOOGLE_SUFFIX):
        problems.append("The Google ID is missing or the placeholder from the example file.")
    elif scheme is not None and scheme != "com.googleusercontent.apps." + client[: -len(GOOGLE_SUFFIX)]:
        problems.append("The Google return address does not belong to the Google ID.")
    return problems


def keep_settings(platform, source, allow=()):
    values = parse_settings(source)
    problems = google_problems(values.get("GOOGLE_CLIENT_ID"), values.get("GOOGLE_REDIRECT_SCHEME", ""))
    good = load(f"{platform}.json")
    team, borrowed = values.get("DEVELOPMENT_TEAM", ""), False
    other = state_folder() / ("ios.xcconfig" if platform == "mac" else "mac.xcconfig")
    if (not team or "YOUR_" in team) and other.exists():
        team, borrowed = parse_settings(other).get("DEVELOPMENT_TEAM", ""), True
    if not team or "YOUR_" in team:
        problems.append("The signing team is missing.")
    elif good and "team" not in allow and good["facts"]["team"] != secretless(team):
        problems.append("The signing team differs from the last good version's.")
    if good and "client" not in allow and good["facts"]["client"] != secretless(values.get("GOOGLE_CLIENT_ID")):
        problems.append("The Google ID differs from the last good version's.")
    if problems:
        raise Stop(" ".join(problems))
    target = state_folder() / f"{platform}.xcconfig"
    text = Path(source).read_text()
    if borrowed:
        # The last line for a key wins.
        text += f"\nDEVELOPMENT_TEAM = {team}\n"
        print("The file has no signing team: took the one of the other Apple settings file.")
    target.touch(mode=0o600)
    target.chmod(0o600)
    target.write_text(text)
    print(f"Kept as the settings file of every {platform} build.")


# What a build is


def contains(path, text):
    """Whether a program holds `text`; read in blocks that overlap."""
    wanted, rest = text.encode(), b""
    with open(path, "rb") as file:
        for block in iter(lambda: file.read(1 << 20), b""):
            if wanted in rest + block:
                return True
            rest = block[-len(wanted):]
    return False


def apple_bundle(bundle, flat):
    """One app or widget: its Info.plist, signature and profile."""
    inside = bundle if flat else bundle / "Contents"
    try:
        info = plistlib.loads((inside / "Info.plist").read_bytes())
    except (FileNotFoundError, plistlib.InvalidFileException):
        raise Stop(f"{bundle.name} is missing or has no readable Info.plist.")
    profile = inside / ("embedded.mobileprovision" if flat else "embedded.provisionprofile")
    if not profile.exists():
        raise Stop(f"{bundle.name} has no signing profile.")
    if run("codesign", "--verify", "--deep", "--strict", bundle, check=False).returncode != 0:
        raise Stop(f"The signature of {bundle.name} is not valid.")
    granted = plistlib.loads(run("codesign", "-d", "--entitlements", "-", "--xml", bundle).stdout.encode())
    team = re.search(r"^TeamIdentifier=(.+)$", run("codesign", "-dvv", bundle).stderr, re.M)
    signing = plistlib.loads(run("security", "cms", "-D", "-i", profile).stdout.encode())
    return {
        "info": info, "devices": {secretless(device) for device in signing.get("ProvisionedDevices", [])},
        "ends": signing["ExpirationDate"].replace(tzinfo=dt.timezone.utc), "team": team.group(1) if team else "",
        "keychain": sorted(granted.get("keychain-access-groups", [])),
        "groups": sorted(granted.get("com.apple.security.application-groups", [])),
    }


def apple_facts(app, platform):
    """Facts to compare, problems of the build by itself, and its date."""
    app, flat = Path(app), platform == "ios"
    widget = app / ("PlugIns/TaskMenuiOSWidget.appex" if flat else "Contents/PlugIns/TaskMenuWidget.appex")
    main, side = apple_bundle(app, flat), apple_bundle(widget, flat)
    info, widget_info = main["info"], side["info"]
    client, scheme = info.get("GOOGLE_CLIENT_ID", ""), info.get("GOOGLE_REDIRECT_SCHEME", "")
    program = (app if flat else app / "Contents/MacOS") / info["CFBundleExecutable"]

    problems = google_problems(client, scheme)
    if widget_info.get("GOOGLE_CLIENT_ID") != client:
        problems.append("The widget has another Google ID than its app.")
    if not flat:
        opened = [name for kind in info.get("CFBundleURLTypes", []) for name in kind.get("CFBundleURLSchemes", [])]
        if scheme not in opened:
            problems.append("The app does not open Google's return address.")
    if widget_info.get("CFBundleIdentifier") != info["CFBundleIdentifier"] + ".Widget":
        problems.append("The widget's ID does not belong to the app's.")
    for key, name in (("keychain", "sign-in storage"), ("groups", "task storage"), ("team", "signing team")):
        if not main[key]:
            problems.append(f"The app has no {name}.")
        elif main[key] != side[key]:
            problems.append(f"The app and its widget have another {name}.")
    for key, granted in (("KEYCHAIN_ACCESS_GROUP", "keychain"), ("APP_GROUP_IDENTIFIER", "groups")):
        if info.get(key) not in main[granted]:
            problems.append(f"The app asks for a storage it is not signed for ({key}).")
    ends = min(main["ends"], side["ends"])
    facts = {
        "client": secretless(client), "scheme": secretless(scheme), "app_id": info["CFBundleIdentifier"],
        "widget_id": widget_info.get("CFBundleIdentifier", ""), "keychain": secretless("|".join(main["keychain"])),
        "group": secretless("|".join(main["groups"])), "team": secretless(main["team"]),
        "storage": contains(program, SIGN_IN_SERVICE),
    }
    return {
        "facts": facts, "problems": problems, "ends": ends.isoformat(), "commit": info.get("GITCommitHash", ""),
        # It opens only on those that both are signed for.
        "devices": sorted(main["devices"] & side["devices"]),
    }


def ubuntu_prefix():
    return Path(os.environ.get("PREFIX", HOME / ".local"))


def ubuntu_settings():
    """The settings file the installed app reads, as in InstalledConfig.swift."""
    config = Path(os.environ.get("XDG_CONFIG_HOME", HOME / ".config")) / "taskmenu/Config.xcconfig"
    return config if config.exists() else ubuntu_prefix() / "share/taskmenu/Config.xcconfig"


def panel_folder(package=None):
    data = Path(os.environ.get("XDG_DATA_HOME", HOME / ".local/share"))
    return Path(package) / "panel" if package else data / "gnome-shell/extensions" / PANEL_ID


def ubuntu_facts(package=None):
    """Of an unpacked package, or of what is installed."""
    if package:
        package = Path(package)
        program, version, settings = package / "taskmenu", package / "version", package / "Config.xcconfig"
        needed = ["install.sh", "install-panel.sh", "panel/extension.js", "panel/metadata.json", "panel/stylesheet.css"]
        missing = [name for name in needed if not (package / name).exists()]
    else:
        program, version = ubuntu_prefix() / "bin/taskmenu", ubuntu_prefix() / "share/taskmenu/version"
        settings, missing = ubuntu_settings(), []
    missing += [path.name for path in (program, version, settings) if not path.exists()]
    if missing:
        raise Stop("Missing: " + ", ".join(missing) + ".")
    values = parse_settings(settings)
    client, scheme = values.get("GOOGLE_CLIENT_ID", ""), values.get("GOOGLE_REDIRECT_SCHEME", "")
    problems = google_problems(client, scheme)
    libraries = run("ldd", program, check=False).stdout
    if "not found" in libraries:
        problems.append("Some libraries this build needs are not installed.")
    facts = {
        "client": secretless(client), "scheme": secretless(scheme), "storage": contains(program, SIGN_IN_SERVICE),
    }
    return {"facts": facts, "problems": problems, "ends": None, "commit": parse_settings(version).get("COMMIT", "")}


def facts_of(platform, path=None):
    if platform == "ubuntu":
        return ubuntu_facts(path)
    return apple_facts(path or mac_app(), platform)


# Check


def git(*arguments, check=True):
    return run("git", "-C", REPO, *arguments, check=check)


def full_commit(name):
    found = git("rev-parse", "--verify", "--quiet", f"{name}^{{commit}}", check=False).stdout.strip()
    if not found:
        raise Stop(f"Version {name} is not in this copy of the code; fetch integration first.")
    return found


def is_inside(older, newer):
    return git("merge-base", "--is-ancestor", older, newer, check=False).returncode == 0


def version_problems(new, commit, current, going_back):
    wanted = full_commit(commit)
    if not new["commit"] or not wanted.startswith(new["commit"]):
        return [f"The build is version {new['commit'] or 'unknown'}, not {commit}."]
    if not is_inside(wanted, "origin/integration"):
        return [f"Version {commit} is not merged into integration."]
    if going_back or not current or not current["commit"]:
        return []
    installed = git("rev-parse", "--verify", "--quiet", current["commit"] + "^{commit}", check=False).stdout.strip()
    if installed and not is_inside(installed, wanted):
        return [f"Version {commit} lacks changes of the installed {current['commit']}."]
    return []


def current_version(platform):
    """What is installed here, or None. An iPhone can't be read: its last install counts."""
    if platform == "ios":
        return load("ios-installed.json")
    installed = mac_app().exists() if platform == "mac" else (ubuntu_prefix() / "bin/taskmenu").exists()
    return facts_of(platform) if installed else None


def check(platform, path, commit, renewal=False, going_back=False, allow=(), quiet=False):
    good, new = load(f"{platform}.json"), facts_of(platform, path)
    if not good:
        raise Stop("There is no last good version to compare with: run `record` on it first.")
    current = current_version(platform)
    problems = list(new["problems"]) + version_problems(new, commit, current, going_back)
    lines = []
    for key, word in WORDS.items():
        if key not in new["facts"] and key not in good["facts"]:
            continue
        same = new["facts"].get(key) == good["facts"].get(key)
        allowed = not same and key in allow
        lines.append(f"{'same' if same else 'CHANGED, allowed' if allowed else 'DIFFERENT':18}{word}")
        if not same and not allowed:
            problems.append(f"The {word} differs from the last good version {good['commit']}.")
    if "devices" in new and "devices" in allow:
        lines.append("not compared      devices it is signed for")
    elif "devices" in new and "devices" in good:
        # More devices than before are fine.
        left_out = set(good["devices"]) - set(new["devices"])
        lines.append(f"{'DIFFERENT' if left_out else 'same':18}devices it is signed for")
        if left_out:
            problems.append(f"{len(left_out)} of the {len(good['devices'])} devices of the last good version "
                            "are missing from the signing and would refuse the app.")
    elif platform == "ios":
        problems.append("The record does not say which devices the last good version is signed for: "
                        "run `record ios` again on that build.")
    if new["ends"]:
        ends = dt.datetime.fromisoformat(new["ends"])
        lines.append(f"signed until       {local(ends)}")
        if ends - now() < MINIMUM_SIGNING:
            problems.append(f"The signing ends too soon, on {local(ends)}.")
        if renewal and not current:
            problems.append("The signing date of the installed version is unknown.")
        elif renewal and ends <= dt.datetime.fromisoformat(current["ends"]) + dt.timedelta(hours=1):
            problems.append("This renewal gains no time: it still has the old signing.")
    if not quiet:
        print("\n".join(lines))
        for problem in problems:
            print("STOP  " + problem)
    save(f"{platform}-check.json", {
        "passed": not problems, "tree": tree_hash(path), "commit": new["commit"], "at": now().isoformat(),
        "changed": [key for key in WORDS if new["facts"].get(key) != good["facts"].get(key)],
    })
    if problems:
        raise Stop("Nothing was installed.")
    print(f"PASSED  {new['commit']} can replace {current['commit'] if current else 'the installed version'}.")


def passed_check(platform, path):
    receipt = load(f"{platform}-check.json")
    if not receipt or not receipt["passed"] or receipt["tree"] != tree_hash(path):
        raise Stop("This build has not passed the check, or changed since.")
    if now() - dt.datetime.fromisoformat(receipt["at"]) > CHECK_LASTS:
        raise Stop("The check is more than a day old: run it again.")
    return receipt


def record(platform, path=None):
    found = facts_of(platform, path)
    if found["problems"]:
        raise Stop(" ".join(found["problems"]))
    save(f"{platform}.json", {**found, "at": now().isoformat()})
    print(f"Last good version for {platform}: {found['commit']}.")
    return found


# Build


def set_profiles_aside(app_id, platform):
    """Xcode reuses a profile as long as it finds it: without, it gets a new one."""
    found = []
    for folder in PROFILES:
        for path in sorted(folder.glob("*.provisionprofile" if platform == "mac" else "*.mobileprovision")):
            granted = plistlib.loads(run("security", "cms", "-D", "-i", path).stdout.encode())["Entitlements"]
            name = granted.get("com.apple.application-identifier") or granted.get("application-identifier", "")
            # After the team, which comes first.
            if name.partition(".")[2] in (app_id, app_id + ".Widget"):
                found.append(path)
    # Only once all could be read: a failure above leaves each in its place.
    aside = new_folder(state_folder(), f"old-profiles {platform} {now():%Y-%m-%d %H%M%S}")
    for path in found:
        path.rename(aside / path.name)
    return [(aside / path.name, path) for path in found]


def build(platform, commit, out, renewal=False):
    settings = state_folder() / f"{platform}.xcconfig"
    if not settings.exists():
        raise Stop(f"No settings file kept for {platform}: run `settings {platform} FILE` first.")
    wanted, out = full_commit(commit), Path(out).resolve()
    if not is_inside(wanted, "origin/integration"):
        raise Stop(f"Version {commit} is not merged into integration.")
    if out.exists() and any(out.iterdir()):
        raise Stop("The output folder is not empty.")
    if str(HOME / "Documents") in str(out):
        raise Stop("Build outside Documents: iCloud slows builds there.")
    source = out / "source"
    source.mkdir(parents=True)
    archive = out / "source.tar"
    git("archive", "--output", archive, wanted)
    run("tar", "-xf", archive, "-C", source)
    archive.unlink()
    shutil.copyfile(settings, source / "Config.xcconfig")
    values, short = parse_settings(settings), wanted[:7]
    team = values["DEVELOPMENT_TEAM"]
    app_id = values.get("TASKMENU_MAC_BUNDLE_ID", MAC_ID) if platform == "mac" else values["TASKMENU_IOS_BUNDLE_ID"]
    common = [
        "xcodebuild", "build", "-project", "TaskMenu.xcodeproj", "-configuration", "Release",
        "-derivedDataPath", out / "dd", f"DEVELOPMENT_TEAM={team}", f"GIT_COMMIT_HASH={short}",
        "-allowProvisioningUpdates",
    ]
    if platform == "mac":
        replace_in(source / "TaskMenu.xcodeproj/project.pbxproj", [
            ("= dev.crazytan.TaskMenu;", f"= {app_id};"), ("= dev.crazytan.TaskMenu.Widget;", f"= {app_id}.Widget;"),
        ])
        command = common + [
            "-scheme", "TaskMenu", "-destination", "generic/platform=macOS", "CODE_SIGN_STYLE=Automatic",
            "CODE_SIGN_IDENTITY=Apple Development", "PROVISIONING_PROFILE_SPECIFIER=",
        ]
        product = out / "dd/Build/Products/Release/TaskMenu.app"
    else:
        group = "group." + app_id
        for target in ("TaskMenuiOS", "TaskMenuiOSWidget"):
            replace_in(source / target / f"{target}.entitlements", [("$(APP_GROUP_IDENTIFIER)", group)])
        command = common + [
            "-scheme", "TaskMenuiOS", "-destination", "generic/platform=iOS", "-xcconfig", "Config.xcconfig",
            "REGISTER_APP_GROUPS=YES",
        ]
        product = None
    aside = set_profiles_aside(app_id, platform) if renewal else []
    status = 1
    try:
        status = run_build(command, source, out / "build.log")
    finally:
        (source / "Config.xcconfig").unlink()
        if status != 0:
            for now_at, before in aside:
                now_at.rename(before)
    if platform == "mac" and product.exists():
        # macOS lists a built app, and would show its widget instead of the installed one.
        run(LAUNCH_SERVICES, "-u", product, check=False)
    if status != 0:
        raise Stop(f"The build failed; see {out / 'build.log'}.")
    if product is None:
        found = list((out / "dd/Build/Products/Release-iphoneos").glob("*.app"))
        if len(found) != 1:
            raise Stop("The build made no app, or several.")
        product = found[0]
    print(product)


def run_build(command, folder, log):
    with open(log, "w") as file:
        return subprocess.run([str(part) for part in command], cwd=folder, stdout=file, stderr=file).returncode


def replace_in(path, changes):
    text = path.read_text()
    for old, new in changes:
        if old not in text:
            raise Stop(f"{path.name} no longer holds what the build has to change; update this script.")
        text = text.replace(old, new)
    path.write_text(text)


# Install on the Mac


def processes(program):
    """Number and start of every process that runs `program` (a path)."""
    found = []
    for line in run("ps", "-axo", "pid=,lstart=,comm=").stdout.splitlines():
        match = re.match(r"\s*(\d+)\s+(\w{3}\s+\w{3}\s+\d+\s+[\d:]+\s+\d{4})\s+(.*)$", line)
        if match and match.group(3).strip() == str(program):
            started = dt.datetime.strptime(" ".join(match.group(2).split()), "%a %b %d %H:%M:%S %Y")
            found.append((int(match.group(1)), started.astimezone()))
    return found


def wait_until(condition, seconds):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if condition():
            return True
        time.sleep(0.5)
    return bool(condition())


def copy_app(source, target):
    if shutil.which("ditto"):
        run("ditto", source, target)
    else:
        shutil.copytree(source, target, symlinks=True)
    if tree_hash(source) != tree_hash(target):
        raise Stop("The copy is not the same as the build.")


def free_name(folder, name, ending=""):
    path, number = folder / (name + ending), 2
    while path.exists():
        path, number = folder / f"{name} ({number}){ending}", number + 1
    return path


def new_folder(parent, name):
    """Makes the folder in one step: another run can want the same name just now."""
    while True:
        path = free_name(parent, name)
        try:
            path.mkdir()
            return path
        except FileExistsError:
            continue


def went_back(old, ended, opened):
    return f"The previous version {old['commit']} is back" + (
        " and open." if opened else ", but did not open either." if ended
        else ", but the new one is still running: quit it, then open TaskMenu again."
    )


def mac_program(app):
    return Path(app) / "Contents/MacOS/TaskMenu"


def installed_mac_id():
    """Of the app in place, which can differ from the one of the next build."""
    return plistlib.loads((mac_app() / "Contents/Info.plist").read_bytes())["CFBundleIdentifier"]


def quit_mac_app():
    # A normal quit, without asking for the right to control the app.
    try:
        run("osascript", "-l", "JavaScript", "-e",
            'ObjC.import("AppKit"); var a=$.NSRunningApplication.runningApplicationsWithBundleIdentifier'
            f'("{installed_mac_id()}"); for (var i=0;i<a.count;i++) a.objectAtIndex(i).terminate')
    except (Stop, OSError, KeyError, plistlib.InvalidFileException):
        return False
    return wait_until(lambda: not processes(mac_program(mac_app())), 30)


def opens(app):
    """Opens the app and sees that it is still there after a few seconds."""
    run("open", "-g", app, check=False)
    if not wait_until(lambda: processes(mac_program(app)), 15):
        return False
    time.sleep(float(os.environ.get("TASKMENU_SETTLE", "5")))
    return bool(processes(mac_program(app)))


def install_mac(path, restart_widget):
    receipt = passed_check("mac", path)
    if not mac_app().exists():
        raise Stop(f"{mac_app().name} is not installed where it should be.")
    old, new = facts_of("mac"), apple_facts(path, "mac")
    if any(old["facts"][key] != new["facts"][key] for key in ("app_id", "team")):
        # It could not read the sign-ins and tasks of the one it replaces.
        raise Stop(f"This build is another app than {mac_app().name}. Name the one to replace in TASKMENU_MAC_APP.")
    mac_backups().mkdir(parents=True, exist_ok=True)
    waiting = free_name(mac_backups(), f"new {receipt['commit']}", ".app")
    copy_app(path, waiting)
    if not quit_mac_app():
        shutil.rmtree(waiting)
        raise Stop("TaskMenu did not quit, perhaps because it is asking something. Nothing was replaced.")
    backup = free_name(mac_backups(), f"{mac_app().stem} {old['commit']}", ".app")
    replaced = now()
    mac_app().rename(backup)
    try:
        waiting.rename(mac_app())
        if not opens(mac_app()):
            raise Stop("The new version did not open.")
    except BaseException as problem:
        # Whatever went wrong, the version that worked comes back.
        ended = True
        if mac_app().exists():
            ended = quit_mac_app()
            mac_app().rename(free_name(mac_backups(), f"failed {receipt['commit']}", ".app"))
        backup.rename(mac_app())
        raise Stop(f"{problem} {went_back(old, ended, ended and opens(mac_app()))}")
    save("mac-installed.json", {"at": replaced.isoformat(), "commit": receipt["commit"], "backup": str(backup)})
    print(f"Installed {receipt['commit']}; the previous version is kept as {backup.name}.")
    check_widget(replaced, restart_widget)


def check_widget(replaced, restart):
    program = mac_app() / "Contents/PlugIns/TaskMenuWidget.appex/Contents/MacOS/TaskMenuWidget"
    old = [pid for pid, started in processes(program) if started < replaced]
    if not old:
        print("No old widget process is running.")
    elif not restart:
        print(f"An old widget process still runs ({', '.join(map(str, old))}). Stopping it needs the person's yes.")
    else:
        for pid in old:
            run("kill", pid)
        gone = wait_until(lambda: not [pid for pid, _ in processes(program) if pid in old], 10)
        print("Stopped the old widget process; macOS starts the new one." if gone else "The old widget process did not stop.")


# Install on an iPhone or iPad


def install_ios(path, device):
    receipt = passed_check("ios", path)
    kept = state_folder() / "ios-builds" / f"{receipt['commit']}.app"
    kept.parent.mkdir(exist_ok=True)
    waiting = None
    if not kept.exists() or tree_hash(kept) != tree_hash(path):
        waiting = free_name(kept.parent, f"new {receipt['commit']}", ".app")
        copy_app(path, waiting)
    if run("xcrun", "devicectl", "device", "install", "app", "--device", device, path, check=False, timeout=600).returncode:
        if waiting:
            shutil.rmtree(waiting)
        raise Stop("The device could not be reached or refused the app. Its current version is unchanged.")
    if waiting:
        # An earlier build of this version is not the one on the device any more.
        if kept.exists():
            shutil.rmtree(kept)
        waiting.rename(kept)
    save("ios-installed.json", {**apple_facts(path, "ios"), "at": now().isoformat()})
    print(f"Installed {receipt['commit']} over the existing app. Open it an hour from now to see that the accounts are there.")


# Install on Ubuntu


def bus(destination, path, method, *arguments):
    return run("gdbus", "call", "--session", "--dest", destination, "--object-path", path, "--method", method,
               # Else it takes -1 for an option.
               "--", *arguments).stdout


def ubuntu_runs():
    return run("pgrep", "-xu", os.getuid(), "taskmenu", check=False).returncode == 0


def quit_ubuntu_app():
    if not ubuntu_runs():
        return True
    try:
        menu = bus(UBUNTU_ID, "/StatusNotifierItem/Menu", "com.canonical.dbusmenu.GetLayout", "0", "-1", "[]")
        item = re.search(r"\((\d+), \{'label': <'Quit TaskMenu'>", menu)
        if not item:
            return False
        bus(UBUNTU_ID, "/StatusNotifierItem/Menu", "com.canonical.dbusmenu.Event", item.group(1), "clicked", "<''>", "0")
    except Stop:
        return False
    return wait_until(lambda: not ubuntu_runs(), 30)


def open_ubuntu_app():
    # In the desktop's own session, so its messages reach the journal.
    run("systemd-run", "--user", "--collect", ubuntu_prefix() / "bin/taskmenu", "--background", check=False)
    if not wait_until(ubuntu_runs, 15):
        return False
    time.sleep(float(os.environ.get("TASKMENU_SETTLE", "5")))
    return ubuntu_runs()


def ubuntu_parts():
    return {
        "taskmenu": ubuntu_prefix() / "bin/taskmenu", "version": ubuntu_prefix() / "share/taskmenu/version",
        "Config.xcconfig": ubuntu_prefix() / "share/taskmenu/Config.xcconfig",
    }


def install_ubuntu(package):
    receipt, package = passed_check("ubuntu", package), Path(package)
    old = facts_of("ubuntu")
    backup = free_name(state_folder(), f"backup {old['commit']}")
    backup.mkdir()
    for name, source in ubuntu_parts().items():
        if source.exists():
            shutil.copy2(source, backup / name)
    panel, had_panel = panel_folder(), panel_folder().exists()
    if had_panel:
        shutil.copytree(panel, backup / "panel")
    new_panel = had_panel and any(
        (panel / name).read_bytes() != (package / "panel" / name).read_bytes()
        for name in ("extension.js", "metadata.json", "stylesheet.css")
    )
    if not quit_ubuntu_app():
        shutil.rmtree(backup)
        raise Stop("TaskMenu did not quit. Nothing was replaced.")
    replaced = now()
    try:
        run("bash", package / "install.sh", package / "Config.xcconfig")
        if had_panel:
            run("bash", package / "install-panel.sh")
        if not open_ubuntu_app():
            raise Stop("The new version did not open.")
    except BaseException as problem:
        ended = quit_ubuntu_app()
        for name, target in ubuntu_parts().items():
            if (backup / name).exists():
                # Beside it first: a running program can't be written over.
                shutil.copy2(backup / name, target.with_suffix(".back"))
                target.with_suffix(".back").replace(target)
        if had_panel:
            shutil.rmtree(panel, ignore_errors=True)
            shutil.copytree(backup / "panel", panel)
        raise Stop(f"{problem} {went_back(old, ended, ended and open_ubuntu_app())}")
    save("ubuntu-installed.json", {"at": replaced.isoformat(), "commit": receipt["commit"], "backup": str(backup)})
    print(f"Installed {receipt['commit']}; the previous version is kept as {backup.name}.")
    if new_panel:
        print("The panel changed: log out and in once to get the new one.")


# Confirm


def mac_renewals(since):
    """Accounts renewed, refused and not recognized since, by their tags."""
    start = since.astimezone().strftime("%Y-%m-%d %H:%M:%S")
    text = run(
        "/usr/bin/log", "show", "--start", start, "--style", "compact", "--predicate",
        f'subsystem == "{installed_mac_id()}" AND category == "Auth"', timeout=300,
    ).stdout
    return (
        set(re.findall(r"Google renewed sign-in ([0-9a-f]{6}|new)\b", text)),
        set(re.findall(r"Google refused to renew sign-in ([0-9a-f]{6}|new)\b", text)),
        set(re.findall(r"kept sign-in ([0-9a-f]{6}|new)\b", text)),
    )


def ubuntu_renewals(since):
    """Accounts whose stored access changed since. Reads dates, never a secret."""
    items = bus("org.freedesktop.secrets", "/org/freedesktop/secrets",
                "org.freedesktop.Secret.Service.SearchItems", "{'service': '%s'}" % SIGN_IN_SERVICE)
    renewed, signed_in = set(), set()
    for path in re.findall(r"'(/org/freedesktop/secrets/[^']+)'", items):
        def value(name):
            return bus("org.freedesktop.secrets", path, "org.freedesktop.DBus.Properties.Get",
                       "org.freedesktop.Secret.Item", name)
        account = re.search(r"'account': '([^']+)'", value("Attributes"))
        if not account:
            continue
        kind, _, owner = account.group(1).partition(".")
        if kind == "refresh_token":
            signed_in.add(owner)
        modified = re.search(r"uint64 (\d+)", value("Modified"))
        if kind == "access_token" and modified and int(modified.group(1)) > since.timestamp():
            renewed.add(owner)
    return renewed, signed_in


def confirm(platform, accounts, seen=False, trash_old=False):
    """0 when proven, 3 when it is too early to tell."""
    if platform == "ios":
        if not seen:
            raise Stop("Nothing here can see an iPhone's sign-ins: have the person open the app, then pass --seen.")
        installed = load("ios-installed.json")
        save("ios.json", installed)
        print(f"Recorded {installed['commit']} as the last good version.")
        return 0
    installed = load(f"{platform}-installed.json")
    if not installed:
        raise Stop("No install by this script to confirm.")
    since = dt.datetime.fromisoformat(installed["at"])
    if platform == "mac":
        if facts_of("mac")["commit"] != installed["commit"]:
            raise Stop("Another version is installed by now.")
        renewed, refused, unknown = mac_renewals(since)
        if unknown:
            raise Stop("Google does not recognize this build. The sign-ins are kept; install the last good version.")
        if refused - renewed:
            raise Stop(f"Google refused to renew {len(refused - renewed)} sign-in(s). Keep the backup and tell the person.")
    else:
        renewed, signed_in = ubuntu_renewals(since)
        if len(signed_in) < accounts:
            raise Stop(f"Only {len(signed_in)} of {accounts} accounts are signed in.")
    print(f"Google renewed {len(renewed)} of {accounts} sign-ins since {local(since)}.")
    if len(renewed) < accounts:
        print("Not proven yet. Each is renewed about once an hour while the computer is awake.")
        return 3
    record(platform)
    if platform == "mac" and trash_old:
        for old in sorted(mac_backups().glob(f"{mac_app().stem} *.app")):
            if str(old) != installed["backup"]:
                old.rename(free_name(HOME / ".Trash", old.stem, ".app"))
                print(f"Moved {old.name} to the Trash.")
    return 0


def main(arguments=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)

    def command(name, platforms=("mac", "ios", "ubuntu")):
        added = commands.add_parser(name)
        added.add_argument("platform", choices=platforms)
        return added

    settings = command("settings", ("mac", "ios"))
    settings.add_argument("file")
    settings.add_argument("--allow", action="append", default=[], choices=["client", "team"],
                          help="a difference the person said yes to")
    building = command("build", ("mac", "ios"))
    building.add_argument("--commit", required=True)
    building.add_argument("--out", required=True)
    building.add_argument("--renewal", action="store_true", help="get new signing instead of the stored one")
    recording = command("record")
    recording.add_argument("path", nargs="?", help="default: the installed app")
    recording.add_argument("--installed", help="the version on the iPhone and iPad, when it is not the recorded one")
    checking = command("check")
    checking.add_argument("path", help="the built app, or the unpacked Ubuntu package")
    checking.add_argument("--commit", required=True, help="the version the person approves")
    checking.add_argument("--renewal", action="store_true", help="the signing has to gain time")
    checking.add_argument("--going-back", action="store_true", help="an older version on purpose")
    checking.add_argument("--allow", action="append", default=[], choices=[*WORDS, "devices"],
                          help="a difference the person said yes to")
    installing = command("install")
    installing.add_argument("path")
    installing.add_argument("--device", help="iPhone or iPad, as devicectl names it")
    installing.add_argument("--restart-widget", action="store_true", help="the person's yes covers the old Mac widget")
    confirming = command("confirm")
    confirming.add_argument("--accounts", type=int, default=3)
    confirming.add_argument("--seen", action="store_true", help="the person saw their accounts on the device")
    confirming.add_argument("--trash-old", action="store_true", help="then move older Mac backups to the Trash")
    given = parser.parse_args(arguments)

    try:
        if given.command == "settings":
            keep_settings(given.platform, given.file, given.allow)
        elif given.command == "build":
            build(given.platform, given.commit, given.out, given.renewal)
        elif given.command == "record":
            if given.platform == "ios" and not given.path:
                raise Stop("Name the build that is on the device: an iPhone can't be read.")
            on_device = full_commit(given.installed)[:7] if given.installed else None
            found = record(given.platform, given.path)
            if given.platform == "ios" and (on_device or not load("ios-installed.json")):
                save("ios-installed.json", {**found, "commit": on_device or found["commit"], "at": now().isoformat()})
        elif given.command == "check":
            check(given.platform, given.path, given.commit, given.renewal, given.going_back, given.allow)
        elif given.command == "install":
            if given.platform == "mac":
                install_mac(given.path, given.restart_widget)
            elif given.platform == "ios":
                if not given.device:
                    raise Stop("Name the device with --device.")
                install_ios(given.path, given.device)
            else:
                install_ubuntu(given.path)
        else:
            return confirm(given.platform, given.accounts, given.seen, given.trash_old)
    except Stop as reason:
        print(f"STOPPED  {reason}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
