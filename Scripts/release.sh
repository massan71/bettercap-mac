#!/bin/bash
# Pubblica una release: ./Scripts/release.sh 1.1.0 [note.md]
# Compila l'app universale, crea la release GitHub con lo zip, aggiorna l'appcast
# di Sparkle (appcast.xml) e il cask nel tap ($TAP_DIR, ../homebrew-tap o ~/homebrew-tap).
# La chiave di firma Sparkle è nel Portachiavi, account "bettercap-mac".
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:?uso: Scripts/release.sh VERSIONE [note.md]}"
NOTES="${2:-}"
REPO="massan71/bettercap-mac"

/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" Info.plist
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" Info.plist)
BUILD=$((BUILD + 1))
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD" Info.plist

./build-app.sh --zip
ZIP="build/Bettercap-$VERSION.zip"
SHA=$(shasum -a 256 "$ZIP" | cut -d' ' -f1)
SIGNATURE=$(.build/artifacts/sparkle/Sparkle/bin/sign_update --account bettercap-mac "$ZIP")

git add Info.plist
git commit -m "Versione $VERSION"
git push

if [ -n "$NOTES" ]; then
  gh release create "v$VERSION" "$ZIP" --title "Bettercap per macOS $VERSION" --notes-file "$NOTES"
else
  gh release create "v$VERSION" "$ZIP" --title "Bettercap per macOS $VERSION" --generate-notes
fi

# Sparkle appcast: only the latest version is needed.
cat > appcast.xml <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Bettercap per macOS</title>
    <link>https://github.com/$REPO</link>
    <item>
      <title>$VERSION</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <sparkle:releaseNotesLink>https://github.com/$REPO/releases/tag/v$VERSION</sparkle:releaseNotesLink>
      <enclosure url="https://github.com/$REPO/releases/download/v$VERSION/Bettercap-$VERSION.zip" $SIGNATURE type="application/octet-stream"/>
    </item>
  </channel>
</rss>
EOF
git add appcast.xml
git commit -m "Appcast $VERSION"
git push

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
echo "Release $VERSION pubblicata, appcast e cask aggiornati."
