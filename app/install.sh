#!/bin/sh
# Builds the Mac app and puts it in /Applications, for this Mac only.   app/install.sh [PROJECT ...]
# The projects named fill its list. It runs the engine of this clone, so `git pull` updates the room; run this again when
# app/ itself changed. Needs Xcode's command line tools. Remove it: move /Applications/Ceteris.app to the Trash.
set -eu
engine=$(cd "$(dirname "$0")/.." && pwd)
app=/Applications/Ceteris.app id=local.ceteris
if pgrep -xq Ceteris; then echo "Ceteris is open: quit it first" >&2; exit 1; fi
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
c=$t/Ceteris.app/Contents; mkdir -p "$c/MacOS" "$c/Resources"
swiftc -O -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos15" -o "$c/MacOS/Ceteris" "$engine/app/Ceteris.swift" &
build=$!
swift "$engine/app/icon.swift" "$t/a.iconset"
iconutil -c icns -o "$c/Resources/AppIcon.icns" "$t/a.iconset"
wait $build
p=$c/Info.plist
set_() { plutil -insert "$1" "-$2" "$3" "$p"; }
plutil -create xml1 "$p"
set_ CFBundleIdentifier string $id
set_ CFBundleName string Ceteris
set_ CFBundleExecutable string Ceteris
set_ CFBundlePackageType string APPL
set_ CFBundleIconFile string AppIcon
set_ CFBundleShortVersionString string "$(git -C "$engine" log -1 --format=%cd --date=format:%Y.%m.%d)"
set_ LSMinimumSystemVersion string 15.0
set_ NSHighResolutionCapable bool true
set_ NSMicrophoneUsageDescription string "For calls with Claude about the plot on the screen. Speech is turned into text on this Mac."
set_ CeterisEngine string "$engine"
# signed with a developer identity when there is one: macOS then keeps the microphone permission when the app is rebuilt
sign=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
codesign --force --sign "${sign:--}" "$t/Ceteris.app"
rm -rf "$app"; ditto "$t/Ceteris.app" "$app"
if [ $# -gt 0 ]; then
  for d in "$@"; do shift; set -- "$@" "$(cd "$d" && pwd)"; done
  defaults write $id projects -array "$@"
fi
echo "installed $app"
