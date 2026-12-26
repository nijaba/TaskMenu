#!/bin/bash
# Prints this checkout's version and commit, which Settings shows and the
# check for updates compares.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
sed -nE 's/^ *MARKETING_VERSION: "([0-9.]+)".*/VERSION = \1/p' "$root/project.yml" | head -1
if commit=$(git -C "$root" rev-parse --short HEAD 2> /dev/null); then echo "COMMIT = $commit"; fi
