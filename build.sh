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
# Signing. With the maintainer's self-signed certificate, every build has the
# same designated requirement, so macOS keeps the microphone and Accessibility
# grants across updates. Without it (for example when you build from source),
# the build gets an ad-hoc signature and macOS asks again after each rebuild.
keychain="${SIGNING_KEYCHAIN:-$HOME/Library/Keychains/claude-dictate-signing.keychain-db}"
password_file="${SIGNING_PASSWORD_FILE:-$HOME/.config/claude-dictate/signing-keychain-password}"
identity="${SIGNING_IDENTITY:-ClaudeDictate Self-Signed}"
if [ -f "$keychain" ] && [ -f "$password_file" ]; then
  security unlock-keychain -p "$(cat "$password_file")" "$keychain"
  codesign --force --keychain "$keychain" --sign "$identity" "$app"
else
  echo "Signing certificate not found; using an ad-hoc signature."
  codesign --force --sign - "$app"
fi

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
