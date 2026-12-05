#!/bin/bash
# Compila BettercapMac e crea build/Bettercap.app
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP="build/Bettercap.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/BettercapMac "$APP/Contents/MacOS/BettercapMac"
cp Info.plist "$APP/Contents/Info.plist"
if [ -f Resources/AppIcon.icns ]; then
  cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi
codesign --force --sign - "$APP" >/dev/null 2>&1 || true

echo "App pronta: $(pwd)/$APP"
