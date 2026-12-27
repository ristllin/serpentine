#!/bin/bash
# Builds dist/Serpentine.app for this Mac's processor. With --universal it also
# runs on the other kind (Apple silicon or Intel) and makes dist/Serpentine.zip.
set -euo pipefail
cd "$(dirname "$0")/.."
version="$(cat VERSION)"
archs=("$(uname -m)")
if [ "${1:-}" = "--universal" ]; then archs=(arm64 x86_64); fi
for arch in "${archs[@]}"; do
    ./scripts/swift.sh build -c release --arch "$arch" --scratch-path ".build/app-$arch"
done
app=dist/Serpentine.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
join() {   # join PRODUCT OUTPUT: one file with every processor's version
    local parts=()
    for arch in "${archs[@]}"; do parts+=(".build/app-$arch/release/$1"); done
    lipo -create "${parts[@]}" -output "$app/Contents/MacOS/$2"
}
join SerpentineApp Serpentine
join serpentine-cli serpentine-cli
strip -S "$app/Contents/MacOS/"*   # debug entries name folders on the Mac that built it
cp LICENSE third_party/UNSYNAPSED-LICENSE "$app/Contents/Resources/"
if [ ! -f .build/AppIcon.icns ] || [ scripts/make-icon.swift -nt .build/AppIcon.icns ]; then
    swiftc scripts/make-icon.swift -o .build/make-icon
    .build/make-icon .build/AppIcon.iconset
    iconutil -c icns .build/AppIcon.iconset -o .build/AppIcon.icns
fi
cp .build/AppIcon.icns "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Serpentine</string>
<key>CFBundleIdentifier</key><string>io.github.ristllin.serpentine</string>
<key>CFBundleName</key><string>Serpentine</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSMicrophoneUsageDescription</key><string>Serpentine shows how loud your microphone is while you test it. Nothing is recorded.</string>
</dict></plist>
PLIST
# Hardened, so other programs can't load code into it and use its microphone access.
codesign --force --options runtime --sign - "$app/Contents/MacOS/serpentine-cli"
codesign --force --options runtime --entitlements scripts/Serpentine.entitlements --sign - "$app"
codesign --verify --strict "$app"
echo "Built $app ($version, ${archs[*]})"
if [ "${#archs[@]}" -gt 1 ]; then
    rm -f dist/Serpentine.zip
    ditto -c -k --keepParent "$app" dist/Serpentine.zip
    echo "Made dist/Serpentine.zip"
    shasum -a 256 dist/Serpentine.zip
fi
