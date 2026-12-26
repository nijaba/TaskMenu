#!/bin/bash
# Builds build/taskmenu-ubuntu-<arch>.tar.gz: the program, its icons and
# install.sh, and the add-on for GNOME with its own, for a computer without Swift.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
swift build -c release --static-swift-stdlib --product taskmenu "$@"
bin=$(swift build -c release --static-swift-stdlib --show-bin-path "$@")
name=taskmenu-ubuntu-$(uname -m)
out=$root/build/$name
mkdir -p "$out/icons" "$out/panel"
install -m755 "$bin/taskmenu" "$out/taskmenu"
strip "$out/taskmenu"
TaskMenuUbuntu/scripts/version.sh > "$out/version"
install -m755 TaskMenuUbuntu/scripts/install{,-panel}.sh "$out/"
cp TaskMenuUbuntu/GnomeExtension/* "$out/panel/"
cp TaskMenu/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon_{16,32,64,128,256,512}.png "$out/icons/"
cp TaskMenuUbuntu/Resources/*-symbolic.svg "$out/icons/"
cp LICENSE "$out/LICENSE"
tar -C "$root/build" -czf "$root/build/$name.tar.gz" "$name"
echo "build/$name.tar.gz"
