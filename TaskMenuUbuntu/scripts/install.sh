#!/bin/bash
# Installs TaskMenu for the current user, under ~/.local.
#
#   install.sh [path to Config.xcconfig]
#
# Beside a built `taskmenu` program (see package.sh) it installs that one,
# else it builds the app from this checkout, which needs Swift 6.3.
set -euo pipefail

id=dev.nijaba.TaskMenu
here=$(cd "$(dirname "$0")" && pwd)
prefix=${PREFIX:-$HOME/.local}

if [ -x "$here/taskmenu" ]; then
    program=$here/taskmenu
    icons=$here/icons
    symbolic=$here/icons/$id-symbolic.svg
    config=${1:-$here/Config.xcconfig}
    version=$here/version
else
    root=$(cd "$here/../.." && pwd)
    cd "$root"
    swift build -c release --static-swift-stdlib --product taskmenu
    program=$(swift build -c release --static-swift-stdlib --show-bin-path)/taskmenu
    icons=$root/TaskMenu/Resources/Assets.xcassets/AppIcon.appiconset
    symbolic=$root/TaskMenuUbuntu/Resources/$id-symbolic.svg
    config=${1:-$root/Config.xcconfig}
    mkdir -p build
    version=$root/build/version
    "$here/version.sh" > "$version"
fi

packages="libadwaita-1-0 libgtksourceview-5-0 libsecret-1-0 libcurl4t64"
if ldd "$program" | grep "not found" >&2; then
    echo "Some libraries are missing. Run: sudo apt install $packages" >&2
    exit 1
fi

scheme=
if [ -f "$config" ]; then
    scheme=$(sed -nE 's/^GOOGLE_REDIRECT_SCHEME *= *([A-Za-z0-9.+-]+).*/\1/p' "$config" | head -1)
    # Only the two sign-in values: the file can hold signing values too.
    mkdir -p "$prefix/share/taskmenu"
    grep -E '^GOOGLE_(CLIENT_ID|CLIENT_SECRET|REDIRECT_SCHEME) *=' "$config" > "$prefix/share/taskmenu/Config.xcconfig"
else
    echo "No $config: only the demo will work, without Google sign-in." >&2
fi

install -Dm755 "$program" "$prefix/bin/taskmenu"
install -Dm644 "$version" "$prefix/share/taskmenu/version"
for size in 16 32 64 128 256 512; do
    install -Dm644 "$icons/AppIcon_$size.png" "$prefix/share/icons/hicolor/${size}x$size/apps/$id.png"
done

# The one in the top bar.
install -Dm644 "$symbolic" "$prefix/share/icons/hicolor/symbolic/apps/$id-symbolic.svg"

# Quoted only when it has to be: xdg-open does not understand quotes here.
exec=$prefix/bin/taskmenu
case $exec in *[!A-Za-z0-9/._+-]*) exec="\"$exec\"" ;; esac

mkdir -p "$prefix/share/applications"
cat > "$prefix/share/applications/$id.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=TaskMenu
Comment=Google Tasks in a small window
Exec=$exec %u
Icon=$id
Terminal=false
Categories=GNOME;GTK;Office;ProjectManagement;
StartupWMClass=$id
${scheme:+MimeType=x-scheme-handler/$scheme;}
EOF

# Starts TaskMenu for a click on a reminder that came while it was closed.
mkdir -p "$prefix/share/dbus-1/services"
cat > "$prefix/share/dbus-1/services/$id.service" <<EOF
[D-BUS Service]
Name=$id
Exec=$exec --background
EOF

# Lets the browser hand Google's answer back to TaskMenu.
if command -v update-desktop-database > /dev/null; then
    update-desktop-database "$prefix/share/applications"
fi
if [ -n "$scheme" ] && command -v xdg-mime > /dev/null; then
    mkdir -p "${XDG_CONFIG_HOME:-$HOME/.config}"
    xdg-mime default "$id.desktop" "x-scheme-handler/$scheme"
fi
if command -v gtk-update-icon-cache > /dev/null; then
    gtk-update-icon-cache -qtf "$prefix/share/icons/hicolor" || true
fi
if pgrep -xu "$(id -u)" taskmenu > /dev/null; then
    echo "TaskMenu is still running: choose Quit in its menu, then open it again for this version."
fi
echo "Installed. Open TaskMenu from the app list, or run $prefix/bin/taskmenu"
