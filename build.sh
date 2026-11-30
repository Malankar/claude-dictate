#!/bin/sh
# Builds ClaudeDictate.app (Apple silicon + Intel) into ./build and a
# drag-to-install disk image into ./dist.
set -eu
cd "$(dirname "$0")"
app="build/ClaudeDictate.app"
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
rm -rf "$app" build/arm64 build/x86_64 build/dmg
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" dist
cp Info.plist "$app/Contents/Info.plist"
cp icon/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target "$arch-apple-macos13.0" main.swift \
    -framework AppKit -framework AVFoundation -framework Carbon -framework CoreAudio -framework ServiceManagement \
    -o "build/$arch" 2>&1 | grep -v "libswiftCompatibilityPacks" || true
done
lipo -create build/arm64 build/x86_64 -output "$app/Contents/MacOS/ClaudeDictate"
rm build/arm64 build/x86_64
# Ad-hoc signature: macOS needs one to remember microphone and Accessibility grants.
codesign --force --sign - "$app"

# Disk image: the app next to a shortcut to /Applications, so users drag one
# onto the other. The file name has no version, so the README can link to
# https://github.com/Malankar/claude-dictate/releases/latest/download/ClaudeDictate.dmg
dmg="dist/ClaudeDictate.dmg"
mkdir -p build/dmg
ditto "$app" build/dmg/ClaudeDictate.app
ln -s /Applications build/dmg/Applications
rm -f "$dmg"
hdiutil create -quiet -volname "ClaudeDictate $version" -srcfolder build/dmg -fs HFS+ -format UDZO "$dmg"
rm -rf build/dmg
echo "Built $(pwd)/$app and $dmg"
