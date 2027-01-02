# . env.sh <folder>: environment of the hidden desktop, for programs started in it
export DESK=$(realpath "$1"); unset DISPLAY XAUTHORITY
export HOME="$DESK/home" XDG_RUNTIME_DIR="$DESK/run" WAYLAND_DISPLAY=wayland-0 DBUS_SESSION_BUS_ADDRESS="$(cat "$DESK/bus")" LANG=en_US.UTF-8 XDG_CURRENT_DESKTOP=ubuntu:GNOME XDG_SESSION_TYPE=wayland \
 XDG_CONFIG_HOME="$DESK/home/.config" XDG_CACHE_HOME="$DESK/home/.cache" XDG_DATA_HOME="$DESK/home/.local/share" \
 XDG_DATA_DIRS="$DESK/pkg/usr/share:/usr/local/share:/usr/share"
