#!/bin/bash
# desk.sh <folder> <taskmenu .deb>: a hidden GNOME desktop with its own home, bus and runtime folder
d=$(realpath "$1"); umask 077; mkdir -p "$d/home/.config" "$d/home/.cache" "$d/home/.local/share" "$d/home/Videos" "$d/run"
[ -d "$d/pkg" ] || dpkg-deb -x "$2" "$d/pkg"   # for its icon and menu entry
chmod 700 "$d/run"; rm -rf "${d:?}/run/"*
exec env -u WAYLAND_DISPLAY -u DISPLAY -u XAUTHORITY -u DBUS_SESSION_BUS_ADDRESS -u XDG_SESSION_ID -u GNOME_SETUP_DISPLAY -u SSH_AUTH_SOCK \
 DESK="$d" HOME="$d/home" XDG_RUNTIME_DIR="$d/run" XDG_CONFIG_HOME="$d/home/.config" XDG_CACHE_HOME="$d/home/.cache" XDG_DATA_HOME="$d/home/.local/share" \
 PATH="$d/pkg/usr/bin:$PATH" XDG_DATA_DIRS="$d/pkg/usr/share:/usr/local/share:/usr/share" XDG_CURRENT_DESKTOP=ubuntu:GNOME XDG_SESSION_TYPE=wayland GNOME_SHELL_SESSION_MODE=ubuntu LANG=en_US.UTF-8 \
 dbus-run-session -- bash -c '
 echo "$DBUS_SESSION_BUS_ADDRESS" > "$DESK/bus"
 gsettings set org.gnome.shell welcome-dialog-last-shown-version 99
 gsettings set org.gnome.shell disabled-extensions "[\"ding@rastersoft.com\"]"
 gsettings set org.gnome.mutter auto-maximize false
 gsettings set org.gnome.desktop.screensaver lock-enabled false
 gsettings set org.gnome.desktop.session idle-delay 0
 gsettings set org.gnome.desktop.notifications show-banners false
 gsettings set org.gnome.desktop.background picture-uri file:///usr/share/backgrounds/$(ls /usr/share/backgrounds | grep -i light_3840 | head -1)
 gsettings set org.gnome.desktop.interface color-scheme prefer-light
 pipewire & sleep .5; wireplumber -p video-only & sleep 1
 gnome-shell --headless --wayland --unsafe-mode --virtual-monitor ${MON:-1600x900}' > "$d/desk.log" 2>&1
