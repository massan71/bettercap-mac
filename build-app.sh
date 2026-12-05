#!/bin/bash
# Compila BettercapMac e crea build/Bettercap.app
set -euo pipefail
cd "$(dirname "$0")"

ARCHS=(--arch arm64 --arch x86_64)   # binario universale
swift build -c release "${ARCHS[@]}"
BIN="$(swift build -c release "${ARCHS[@]}" --show-bin-path)"

APP="build/Bettercap.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/BettercapMac" "$APP/Contents/MacOS/BettercapMac"
cp "$BIN/BettercapHelper" "$APP/Contents/MacOS/BettercapHelper"
mkdir -p "$APP/Contents/Frameworks"
ditto "$BIN/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
cp Info.plist "$APP/Contents/Info.plist"
if [ -f Resources/AppIcon.icns ]; then
  cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true

if [ "${1:-}" = "--zip" ]; then
  VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
  (cd build && rm -f "Bettercap-$VERSION.zip" && ditto -c -k --keepParent Bettercap.app "Bettercap-$VERSION.zip")
  shasum -a 256 "build/Bettercap-$VERSION.zip"
fi

echo "App pronta: $(pwd)/$APP"
