#!/bin/bash
# Puts a built TaskMenu in place for a package, under $DESTDIR$PREFIX.
# install.sh does the same for one user.
#
#   install-files.sh <program> <version file> [Config.xcconfig]
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
id=dev.nijaba.TaskMenu
prefix=${PREFIX:-/usr}
to=${DESTDIR:-}$prefix
program=$1
version=$2
config=${3:-}

install -Dm755 "$program" "$to/bin/taskmenu"
mkdir -p "$to/share/taskmenu"
install -m644 "$version" "$to/share/taskmenu/version"

scheme=
if [ -n "$config" ]; then
    grep -E '^GOOGLE_(CLIENT_ID|CLIENT_SECRET|REDIRECT_SCHEME) *=' "$config" > "$to/share/taskmenu/Config.xcconfig"
    scheme=$(sed -nE 's/^GOOGLE_REDIRECT_SCHEME *= *([A-Za-z0-9.+-]+).*/\1/p' "$config" | head -1)
fi

icons=$root/TaskMenu/Resources/Assets.xcassets/AppIcon.appiconset
for size in 16 32 64 128 256 512; do
    install -Dm644 "$icons/AppIcon_$size.png" "$to/share/icons/hicolor/${size}x$size/apps/$id.png"
done
install -Dm644 "$root/TaskMenuUbuntu/Resources/$id-symbolic.svg" \
    "$to/share/icons/hicolor/symbolic/apps/$id-symbolic.svg"

mkdir -p "$to/share/applications" "$to/share/dbus-1/services"
{
    cat <<EOF
[Desktop Entry]
Type=Application
Name=TaskMenu
Comment=Google Tasks in a small window
Exec=taskmenu %u
Icon=$id
Terminal=false
Categories=GNOME;GTK;Office;ProjectManagement;
Keywords=tasks;todo;google;reminders;
StartupWMClass=$id
EOF
    if [ -n "$scheme" ]; then echo "MimeType=x-scheme-handler/$scheme;"; fi
} > "$to/share/applications/$id.desktop"
cat > "$to/share/dbus-1/services/$id.service" <<EOF
[D-BUS Service]
Name=$id
Exec=$prefix/bin/taskmenu --background
EOF
install -Dm644 "$root/TaskMenuUbuntu/packaging/$id.metainfo.xml" "$to/share/metainfo/$id.metainfo.xml"
install -Dm644 "$root/TaskMenuUbuntu/packaging/taskmenu.1" "$to/share/man/man1/taskmenu.1"

# The add-on for GNOME, which each user turns on.
panel=$to/share/gnome-shell/extensions/taskmenu-panel@nijaba.dev
mkdir -p "$panel"
install -m644 "$root"/TaskMenuUbuntu/GnomeExtension/{metadata.json,extension.js,stylesheet.css} "$panel/"
install -m644 "$root/TaskMenuUbuntu/Resources/$id-symbolic.svg" "$panel/taskmenu-symbolic.svg"
