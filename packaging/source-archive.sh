#!/bin/bash
# Makes the source archive that the packages are built from: this checkout with
# the shared files and swift-adwaita, as package builders have no network.
#
#   source-archive.sh <folder for taskmenu_<version>.orig.tar.gz>
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
out=$(cd "$1" && pwd)
version=$(cat "$root/VERSION")
adwaita=$(sed -nE 's/.*swift-adwaita\.git", exact: "([0-9.]+)".*/\1/p' "$root/Package.swift")
work=$(mktemp -d)
top=$work/taskmenu-$version
mkdir -p "$top/vendor/swift-adwaita"
git -C "$root" archive HEAD -- App Core GnomeExtension LICENSE Package.swift README.md Resources Shims Tests VERSION \
    packaging scripts test-config.txt | tar -x -C "$top"
git -C "$root/Apple" archive --prefix=Apple/ HEAD -- LICENSE TaskMenu TaskMenuiOS TaskMenuTests | tar -x -C "$top"
"$root/scripts/version.sh" > "$top/version"
git -c advice.detachedHead=false clone -q --depth 1 --branch "$adwaita" \
    https://github.com/makoni/swift-adwaita.git "$work/swift-adwaita"
git -C "$work/swift-adwaita" archive HEAD -- LICENSE.txt LICENSES REUSE.toml README.md Package.swift \
    Sources/Adwaita Sources/GObjectSupport Sources/CAdwaita Sources/CGtkSource | tar -x -C "$top/vendor/swift-adwaita"
# The parts left out above, and the documentation tool, would need the network.
python3 - "$top/vendor/swift-adwaita/Package.swift" <<'PY'
import re, sys
path = sys.argv[1]
text = open(path).read()
text = re.sub(r'\.package\(url: "[^"]*swift-docc-plugin[^)]*\)', '', text)
for name in ("DemoAppLibTests", "AdwaitaTests", "DragProbe", "MainLoopProbe", "DemoApp", "DemoAppLib", "AdwaitaWebKit", "CWebKit"):
    text = re.sub(r'\.(?:target|executableTarget|testTarget|systemLibrary)\(\n\s*name: "%s",.*?\n        \),?' % name, '', text, flags=re.S)
for name in ("DemoAppLib", "AdwaitaWebKit"):
    text = re.sub(r'\.library\(\s*name: "%s".*?\n        \),?' % name, '', text, flags=re.S)
open(path, "w").write(text)
PY
tar -C "$work" --sort=name --owner=0 --group=0 -czf "$out/taskmenu_$version.orig.tar.gz" "taskmenu-$version"
echo "$out/taskmenu_$version.orig.tar.gz"
