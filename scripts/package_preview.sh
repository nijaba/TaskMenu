#!/bin/bash
# Builds the demo-only previews into scratch/preview/: a Mac app that sits
# beside an installed TaskMenu, and an iPhone app for the Simulator.
#
# Both are signed ad hoc, so they need no Apple account, and have no widget,
# which needs a real signature. Refuses to run with Google sign-in values in
# Config.xcconfig: a preview must not carry them.
set -euo pipefail
cd "$(dirname "$0")/.."

id=dev.nijaba.TaskMenu.preview
name="TaskMenu Preview"
out=$PWD/scratch/preview
build=$PWD/build.noindex/preview

cmp -s Config.xcconfig Config.xcconfig.example || {
  echo "Config.xcconfig must be a copy of Config.xcconfig.example." >&2
  exit 1
}
rm -rf "$out"
mkdir -p "$out"
# The apps are signed outside this folder: iCloud, where it syncs Documents,
# adds attributes that codesign refuses.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
xcodegen generate --quiet

xcodebuild build -quiet -project TaskMenu.xcodeproj -scheme TaskMenu -configuration Release \
  -destination "generic/platform=macOS" -derivedDataPath "$build/mac" \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO
xcodebuild build -quiet -project TaskMenu.xcodeproj -scheme TaskMenuiOS -configuration Release \
  -destination "generic/platform=iOS Simulator" -derivedDataPath "$build/ios" \
  CODE_SIGNING_ALLOWED=NO

# set_plist <plist> <key> <value>
set_plist() {
  /usr/libexec/PlistBuddy -c "Set :$2 $3" "$1" 2> /dev/null || /usr/libexec/PlistBuddy -c "Add :$2 string $3" "$1"
}

# prepare <app> <Info.plist> <program>: its own name and ID, no widget, no
# links that would open it in place of the real app, no build paths.
prepare() {
  rm -rf "$1/Contents/PlugIns" "$1/PlugIns"
  set_plist "$2" CFBundleIdentifier "$id"
  set_plist "$2" CFBundleName "$name"
  set_plist "$2" CFBundleDisplayName "$name"
  /usr/libexec/PlistBuddy -c "Delete :CFBundleURLTypes" "$2" 2> /dev/null || true
  strip -Sx "$3"
}

mac="$work/$name.app"
ditto --norsrc --noextattr "$build/mac/Build/Products/Release/TaskMenu.app" "$mac"
prepare "$mac" "$mac/Contents/Info.plist" "$mac/Contents/MacOS/TaskMenu"
cat > "$build/preview.entitlements" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/></dict></plist>
PLIST
codesign --force --sign - --options runtime --entitlements "$build/preview.entitlements" "$mac"
codesign --verify --strict "$mac"

ios="$work/ios/$name.app"
mkdir -p "$work/ios"
products=("$build"/ios/Build/Products/Release-iphonesimulator/*.app)
[ ${#products[@]} = 1 ] || { echo "Expected one iPhone app." >&2; exit 1; }
ditto --norsrc --noextattr "${products[0]}" "$ios"
program=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$ios/Info.plist")
prepare "$ios" "$ios/Info.plist" "$ios/$program"
codesign --force --sign - "$ios"

# Nothing of the person who built it, nor of a Google client.
if grep -raolE "[0-9]{8,}-[a-z0-9]{20,}\.apps|/Users/|$(id -un)" "$mac" "$ios"; then
  echo "The files above hold a client ID or a path of this computer." >&2
  exit 1
fi

ditto -c -k --sequesterRsrc --keepParent "$mac" "$out/TaskMenu-Preview-mac.zip"
ditto -c -k --sequesterRsrc --keepParent "$ios" "$out/TaskMenu-Preview-ios-simulator.zip"
ls -lh "$out"/*.zip
