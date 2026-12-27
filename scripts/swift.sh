#!/bin/bash
# Runs `swift` for this package. Some Command Line Tools installs keep stale
# 2024 "private" interface files that break every Package.swift. When those are
# present, use a clean copy of Apple's manifest library instead of editing it.
set -euo pipefail
cd "$(dirname "$0")/.."
api="$(xcode-select -p)/usr/lib/swift/pm"
if compgen -G "$api/ManifestAPI/PackageDescription.swiftmodule/*.private.swiftinterface" >/dev/null; then
    clean=".build/manifest-libs"
    if [ ! -d "$clean/ManifestAPI" ]; then
        mkdir -p "$clean"
        cp -R "$api/ManifestAPI" "$api/PluginAPI" "$clean/"
        find "$clean" -name '*.private.swiftinterface' -delete
    fi
    export SWIFTPM_CUSTOM_LIBS_DIR="$PWD/$clean"
fi
# Without Xcode, Swift Testing lives outside the default search paths.
flags=()
tools="$(xcode-select -p)"
if [ -d "$tools/Library/Developer/Frameworks/Testing.framework" ]; then
    flags=(-Xswiftc -F -Xswiftc "$tools/Library/Developer/Frameworks"
           -Xswiftc -plugin-path -Xswiftc "$tools/usr/lib/swift/host/plugins/testing"
           -Xlinker -F -Xlinker "$tools/Library/Developer/Frameworks"
           -Xlinker -rpath -Xlinker "$tools/Library/Developer/Frameworks"
           -Xlinker -rpath -Xlinker "$tools/Library/Developer/usr/lib")
fi
command="$1"
shift
exec swift "$command" ${flags[@]+"${flags[@]}"} "$@"
