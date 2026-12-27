#!/bin/bash
# Builds Serpentine and puts it in Applications, replacing an older copy.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build-app.sh
target="${1:-/Applications}/Serpentine.app"
if pgrep -xq Serpentine; then
    echo "Quit Serpentine first, then run this again." >&2
    exit 1
fi
if [ -e "$target" ]; then
    id="$(defaults read "$target/Contents/Info" CFBundleIdentifier 2>/dev/null || true)"
    if [ "$id" != "io.github.ristllin.serpentine" ]; then
        echo "$target is a different app, so it was left alone." >&2
        exit 1
    fi
    rm -rf "$target"
fi
ditto dist/Serpentine.app "$target"
echo "Installed $target"
