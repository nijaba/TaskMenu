#!/bin/bash
# Prints this checkout's version and commit, which Settings shows and the
# check for updates compares.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
echo "VERSION = $(cat "$root/VERSION")"
if commit=$(git -C "$root" rev-parse --short HEAD 2> /dev/null); then echo "COMMIT = $commit"; fi
