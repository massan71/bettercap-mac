#!/bin/bash
# Pubblica una release: ./Scripts/release.sh 1.0.1
# Compila l'app universale, crea la release GitHub con lo zip e aggiorna
# Casks/bettercap-mac.rb nel tap ($TAP_DIR, ../homebrew-tap o ~/homebrew-tap).
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:?uso: Scripts/release.sh VERSIONE}"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" Info.plist
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" Info.plist)
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $((BUILD + 1))" Info.plist

./build-app.sh --zip
ZIP="build/Bettercap-$VERSION.zip"
SHA=$(shasum -a 256 "$ZIP" | cut -d' ' -f1)

git add Info.plist
git commit -m "Versione $VERSION"
git push
gh release create "v$VERSION" "$ZIP" --title "Bettercap per macOS $VERSION" --generate-notes

TAP=""
for d in ${TAP_DIR:-} ../homebrew-tap ~/homebrew-tap; do [ -d "$d/Casks" ] && TAP="$d" && break; done
if [ -z "$TAP" ]; then
  echo "Tap non trovato: aggiorna a mano version \"$VERSION\" e sha256 \"$SHA\" in Casks/bettercap-mac.rb"
  exit 0
fi
git -C "$TAP" pull --rebase -q
CASK="$TAP/Casks/bettercap-mac.rb"
sed -i '' -e "s/^  version \".*\"/  version \"$VERSION\"/" -e "s/^  sha256 \".*\"/  sha256 \"$SHA\"/" "$CASK"
git -C "$TAP" add Casks/bettercap-mac.rb
git -C "$TAP" commit -m "bettercap-mac $VERSION"
git -C "$TAP" push
echo "Release $VERSION pubblicata e cask aggiornato."
