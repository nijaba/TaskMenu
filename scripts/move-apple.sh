#!/bin/bash
# Moves Apple/ to another commit of the Apple apps' repository. While that one
# still has a TaskMenuUbuntu folder, what changed there comes over too, as
# changes to look at before committing.
#
#   move-apple.sh <commit or branch>
set -euo pipefail
cd "$(dirname "$0")/.."
git -C Apple fetch -q origin "$1"
old=$(git rev-parse HEAD:Apple)
new=$(git -C Apple rev-parse FETCH_HEAD)
mkdir -p build
git -C Apple diff --binary "$old" "$new" -- TaskMenuUbuntu > build/linux-changes.patch
git -C Apple checkout -q "$new"
if [ -s build/linux-changes.patch ]; then git apply -p2 --reject build/linux-changes.patch; fi
echo "Apple/ went from ${old:0:7} to ${new:0:7}. Changed in its Package.swift, to carry over by hand:"
git -C Apple diff "$old" "$new" -- Package.swift
