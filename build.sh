#!/bin/sh
# Builds ClaudeDictate.app (Apple silicon + Intel) into ./build and a zip into ./dist.
set -eu
cd "$(dirname "$0")"
app="build/ClaudeDictate.app"
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
rm -rf "$app" build/arm64 build/x86_64
mkdir -p "$app/Contents/MacOS" dist
cp Info.plist "$app/Contents/Info.plist"
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target "$arch-apple-macos13.0" main.swift \
    -framework AppKit -framework AVFoundation -framework Carbon -framework ServiceManagement \
    -o "build/$arch" 2>&1 | grep -v "libswiftCompatibilityPacks" || true
done
lipo -create build/arm64 build/x86_64 -output "$app/Contents/MacOS/ClaudeDictate"
rm build/arm64 build/x86_64
# Ad-hoc signature: macOS needs one to remember microphone and Accessibility grants.
codesign --force --sign - "$app"
rm -f "dist/ClaudeDictate-$version.zip"
ditto -c -k --keepParent "$app" "dist/ClaudeDictate-$version.zip"
echo "Built $(pwd)/$app and dist/ClaudeDictate-$version.zip"
