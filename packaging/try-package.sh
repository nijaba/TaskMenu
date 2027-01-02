#!/bin/bash
# Runs a TaskMenu package without installing it, apart from the installed one:
# its own home folder, desktop bus and password store, all in one new folder.
#
#   try-package.sh <new empty folder> <taskmenu .deb> <client JSON from Google>
set -euo pipefail
dir=$(realpath "$1"); deb=$(realpath "$2"); json=$(realpath "$3")
umask 077
mkdir "$dir/home" "$dir/run" "$dir/bin" "$dir/app"
dpkg-deb -x "$deb" "$dir/app"
# Prints nothing of the values.
python3 - "$json" "$dir/google.txt" <<'PY'
import json, sys
client = json.load(open(sys.argv[1]))["installed"]
with open(sys.argv[2], "w") as out:
    out.write(f"GOOGLE_CLIENT_ID = {client['client_id']}\nGOOGLE_CLIENT_SECRET = {client['client_secret']}\n")
PY
# Keeps the test away from the real reminders' timer.
printf '#!/bin/sh\nexit 1\n' > "$dir/bin/systemctl"
# Google's page opens in the usual browser.
cat > "$dir/bin/open-page" <<EOF
#!/bin/sh
echo page >> "$dir/opened"
exec env HOME="$HOME" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" DBUS_SESSION_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS" \
  XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}" XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}" \
  XDG_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}" PATH="$PATH" ${BROWSER_COMMAND:-xdg-open} "\$1"
EOF
chmod +x "$dir"/bin/*
mkdir -p "$dir/home/.config" "$dir/home/.local/share/applications"
printf '[Desktop Entry]\nType=Application\nName=Page\nExec=%s %%u\nMimeType=x-scheme-handler/https;x-scheme-handler/http;\n' \
  "$dir/bin/open-page" > "$dir/home/.local/share/applications/page.desktop"
printf '[Default Applications]\nx-scheme-handler/https=page.desktop\nx-scheme-handler/http=page.desktop\n' > "$dir/home/.config/mimeapps.list"
# Settings sync stays off, so that the test writes nothing to the account.
cat > "$dir/home/.config/taskmenu.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>settingsSyncDecided</key><true/><key>settingsSync</key><false/></dict></plist>
EOF
wayland=${WAYLAND_DISPLAY:-wayland-0}
case $wayland in /*) ;; *) wayland=$XDG_RUNTIME_DIR/$wayland ;; esac
exec env -u DBUS_SESSION_BUS_ADDRESS HOME="$dir/home" XDG_RUNTIME_DIR="$dir/run" WAYLAND_DISPLAY="$wayland" \
  XDG_CONFIG_HOME="$dir/home/.config" XDG_DATA_HOME="$dir/home/.local/share" XDG_CACHE_HOME="$dir/home/.cache" \
  PATH="$dir/bin:$PATH" TASKMENU_CONFIG="$dir/google.txt" TASKMENU_PROGRAM="$dir/app/usr/bin/taskmenu" \
  dbus-run-session -- bash -c '
    if command -v gnome-keyring-daemon > /dev/null; then
      printf test | gnome-keyring-daemon --unlock --components=secrets > /dev/null
    fi
    exec "$TASKMENU_PROGRAM"' > "$dir/log" 2>&1
