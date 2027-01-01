#!/bin/bash
# Installs TaskMenu's add-on for GNOME, which opens the tasks under the icon in
# the top bar, for the current user.
#
#   install-panel.sh            install it; it starts at the next login
#   install-panel.sh --remove   take it away; the icon with a menu is back
#
# If the desktop misbehaves: gnome-extensions disable taskmenu-panel@nijaba.dev
set -euo pipefail

id=taskmenu-panel@nijaba.dev
here=$(cd "$(dirname "$0")" && pwd)
target=${XDG_DATA_HOME:-$HOME/.local/share}/gnome-shell/extensions/$id

# Takes the add-on off one of GNOME's two lists. An add-on on both is off.
without() {
    local list
    list=$(gsettings get org.gnome.shell "$1" | sed "s/'$id', //; s/, '$id'//; s/'$id'//")
    gsettings set org.gnome.shell "$1" "$list"
}

if [ "${1:-}" = --remove ]; then
    without enabled-extensions
    without disabled-extensions
    rm -rf "$target"
    echo "Removed."
    exit
fi

if [ -d "$here/panel" ]; then
    source=$here/panel
    symbolic=$here/icons/dev.nijaba.TaskMenu-symbolic.svg
else
    source=$here/../GnomeExtension
    symbolic=$here/../Resources/dev.nijaba.TaskMenu-symbolic.svg
fi
mkdir -p "$target"
install -m644 "$source"/{metadata.json,extension.js,stylesheet.css} "$target/"
install -m644 "$symbolic" "$target/taskmenu-symbolic.svg"

# `gnome-extensions enable` knows only the add-ons there were at login.
without disabled-extensions
others=$(gsettings get org.gnome.shell enabled-extensions)
case $others in
    # Off and on again at once would leave the running one off.
    *"'$id'"*) ;;
    *"[]") gsettings set org.gnome.shell enabled-extensions "['$id']" ;;
    *) gsettings set org.gnome.shell enabled-extensions "${others%]}, '$id']" ;;
esac
echo "Installed. Log out and in again to see it."
