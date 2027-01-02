#!/bin/bash
# Builds the .deb files. Needs what `Build-Depends` in debian/control names, or
# a Swift toolchain of your own instead of swiftlang and clang.
#
#   build-deb.sh <output folder> [Config.xcconfig]
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1"
out=$(cd "$1" && pwd)
config=${2:+$(realpath "$2")}
archive=$("$here/source-archive.sh" "$out")
work=$(mktemp -d)
tar -C "$work" -xzf "$archive"
cp "$archive" "$work/"
cd "$work"/taskmenu-*
cp -r packaging/debian debian
options=(-us -uc -b)
if ! dpkg-query -W swiftlang > /dev/null 2>&1; then options+=(-d); fi
CONFIG=$config dpkg-buildpackage "${options[@]}"
cp "$work"/*.deb "$out/"
ls "$out"/*.deb
