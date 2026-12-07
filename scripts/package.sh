#!/bin/bash
# Build a distributable Perch: dist/Perch-<version>.dmg (drag to Applications) and .zip, with checksums.
#
#   scripts/package.sh                     # universal (Apple silicon + Intel), ad-hoc signed
#   CODESIGN_IDENTITY="Developer ID Application: Name (TEAMID)" NOTARY_PROFILE=perch-notary scripts/package.sh
#
# Without a Developer ID the app is ad-hoc signed: it runs fine, but a Mac that downloads it (browser, AirDrop, mail)
# quarantines it and Gatekeeper asks you to approve it once (see "How to open Perch.txt" inside the disk image).
# With a Developer ID and a notarytool keychain profile (`xcrun notarytool store-credentials perch-notary`), the app is
# signed with the hardened runtime, notarised and stapled, and opens with no prompt anywhere.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
APP="build/Perch.app"
DIST="dist"
NAME="Perch-$VERSION"

UNIVERSAL=1 scripts/build-app.sh

if [ -n "${CODESIGN_IDENTITY:-}" ] && [ -n "${NOTARY_PROFILE:-}" ]; then
  echo "Notarising (this takes a few minutes)..."
  ditto -c -k --keepParent "$APP" "build/notarise.zip"
  xcrun notarytool submit "build/notarise.zip" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
  rm -f "build/notarise.zip"
  NOTARISED=1
else
  NOTARISED=0
fi

rm -rf "$DIST"; mkdir -p "$DIST"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/Perch.app"
ln -s /Applications "$STAGE/Applications"

if [ "$NOTARISED" = "1" ]; then
cat > "$STAGE/About Perch.txt" <<TXT
Perch $VERSION

Drag Perch to Applications and open it. It lives in the menu bar.

Perch needs three permissions, which macOS asks for the first time they are needed
(System Settings > Privacy & Security): Accessibility, Input Monitoring, and Screen Recording (only for the magnifier).
The teleprompter's Voice mode also asks for the Microphone the first time it starts (Apple silicon only).
Your settings are kept in ~/Library/Application Support/TrackballRemapper.
TXT
else
cat > "$STAGE/How to open Perch.txt" <<TXT
Perch $VERSION

1. Drag Perch to Applications.
2. The first time, macOS says it cannot check Perch for malicious software, because it is not from the App Store and is not
   notarised. Approve it once:
     - Try to open Perch, then open System Settings > Privacy & Security, scroll down, and click "Open Anyway"; or
     - in Terminal:  xattr -dr com.apple.quarantine /Applications/Perch.app
   (Copying it over a network share, Google Drive or a USB stick does not add the warning; AirDrop and downloads do.)
3. Perch lives in the menu bar. Grant it Accessibility, Input Monitoring, and (for the magnifier) Screen Recording when it asks
   (System Settings > Privacy & Security). The teleprompter's Voice mode asks for the Microphone the first time it starts
   (Apple silicon only). These grants belong to this Mac, so every Mac needs them once.

Your settings are kept in ~/Library/Application Support/TrackballRemapper. To bring them from another Mac, use
Backup & Sync inside Perch.
TXT
fi

DMG="$DIST/$NAME.dmg"
hdiutil create -volname "Perch $VERSION" -srcfolder "$STAGE" -ov -format UDZO -fs HFS+ "$DMG" >/dev/null
if [ -n "${CODESIGN_IDENTITY:-}" ]; then codesign --force --sign "$CODESIGN_IDENTITY" "$DMG"; fi
ditto -c -k --keepParent "$APP" "$DIST/$NAME.zip"
( cd "$DIST" && shasum -a 256 "$NAME.dmg" "$NAME.zip" > "$NAME.sha256" )

echo
echo "Packaged:"
ls -lh "$DIST" | sed 's/^/  /'
echo
lipo -archs "$APP/Contents/MacOS/TrackballRemapper" | sed 's/^/  architectures: /'
[ "$NOTARISED" = "1" ] && echo "  notarised and stapled" || echo "  ad-hoc signed (not notarised)"
